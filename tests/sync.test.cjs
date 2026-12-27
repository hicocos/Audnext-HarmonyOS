const test = require('node:test')
const assert = require('node:assert/strict')
const { BookClock } = require('../.cache/tests/Timeline')
const { Journal, Recorder, SyncEngine, verifyReceipt } = require('../.cache/tests/Sync')
const { NetworkError } = require('../.cache/tests/Site')
const { session, timeline, response, fixture, sha, MemoryStore, services } = require('./fixtures.cjs')

const book = { item_id: session.item_id, title: '潮汐', media_version_id: 'v1' }
const time = new BookClock(timeline)
function setup(send, limit = 40) {
  const { client, requests } = fixture(send)
  const db = new MemoryStore()
  const journal = new Journal(client.owner, db, services)
  journal.open(session)
  const recorder = new Recorder(journal, book, time, session)
  return { db, journal, recorder, client, requests, engine: new SyncEngine(client, journal, limit) }
}
function receipt(raw, extra = {}) {
  const { events, base_revision, batch_id, branch_id } = JSON.parse(raw)
  return { batch_id, branch_id, base_revision, request_sha256: sha(raw), durable: true,
    accepted_through_sequence: events.at(-1).sequence, event_ids: events.map(e => e.event_id),
    outcome: 'applied', next_base_revision: base_revision + 1, ...extra }
}
function canonical(value) {
  if (Array.isArray(value)) return value.map(canonical)
  if (!value || typeof value !== 'object') return value
  return Object.fromEntries(Object.keys(value).sort().map(k => [k, canonical(value[k])]))
}

test('a seek and pauses earn zero listening time, long intervals are split proportionally', () => {
  const { journal, recorder } = setup()
  recorder.start(0, 0)
  recorder.cut(20000, 10000)
  recorder.seek(75000, 10000)
  recorder.cut(81000, 13000, 'pause')
  recorder.tick(81000, 50000)
  recorder.start(81000, 70000)
  recorder.cut(150000, 210000, 'stop')
  const raw = journal.prepare('branch1', 40)
  const { events } = JSON.parse(raw)
  assert.equal(JSON.stringify(canonical(JSON.parse(raw))), raw)
  assert.deepEqual(events.map(e => e.sequence), events.map((_, i) => i + 1))
  assert.deepEqual(events.filter(e => e.action === 'listen').map(e => e.listened_ms), [10000, 3000, 70000, 70000])
  assert.equal(events[3].interval_start.track_ms, 15000)
  assert.equal(events[2].interval_start, undefined)
  assert.equal(journal.recent('book').position.book_ms, 150000)
})

test('a receipt cannot remove a concurrent append, base revision advances in order', async () => {
  const { journal, recorder, engine, requests } = setup(req => {
    if (requests.length === 1) recorder.cut(1000, 1000, 'pause')
    return response(receipt(req.body))
  }, 2)
  recorder.start(0, 0)
  await Promise.all([engine.flush(), engine.flush()])
  assert.deepEqual(requests.map(req => JSON.parse(req.body).base_revision), [7, 8])
  assert.deepEqual(requests.flatMap(req => JSON.parse(req.body).events.map(e => e.sequence)), [1, 2, 3])
  assert.equal(journal.pending(), 0)
  assert.equal(journal.recent('book').pending, false)
})

test('rejects every mismatched receipt field without losing the pending batch', () => {
  const { journal, recorder } = setup()
  recorder.start(0, 0)
  const raw = journal.prepare('branch1', 40)
  for (const extra of [{ durable: false }, { batch_id: 'wrong' }, { branch_id: 'wrong' }, { base_revision: 6 },
    { request_sha256: 'bad' }, { event_ids: [] }, { accepted_through_sequence: 2 }, { outcome: 'conflict_pending' },
    { next_base_revision: null }, { outcome: 'lost' }]) {
    assert.throws(() => journal.accept(raw, receipt(raw, extra)), /校验失败/)
    assert.equal(journal.prepare('branch1', 1), raw)
  }
  verifyReceipt(JSON.parse(raw), sha(raw), receipt(raw))
})

test('lost response and restart recover a durable receipt with no duplicate POST', async () => {
  let saved
  const { recorder, engine, client, db, journal, requests } = setup((req, path) => {
    if (req.method === 'POST') {
      saved = receipt(req.body)
      throw new NetworkError()
    }
    assert.equal(path, 'sync/batches/' + saved.batch_id)
    return response(saved)
  })
  recorder.start(0, 0)
  await engine.flush()
  assert.equal(journal.pending(), 1)
  const next = new SyncEngine(client, new Journal(client.owner, db, services), 40)
  await next.flush()
  assert.equal(journal.pending(), 0)
  assert.deepEqual(requests.map(r => r.method), ['POST', 'GET'])
})

test('404 requires a visible book before a byte-for-byte replay', async () => {
  let allowed = false
  const { recorder, journal, engine, requests } = setup((req, path) => {
    if (requests.length === 1) throw new NetworkError()
    if (path === 'items/book') return response(book, allowed ? 200 : 403)
    if (req.method === 'GET') return response({}, 404)
    assert.equal(req.body, requests[0].body)
    return response(receipt(req.body))
  })
  recorder.start(0, 0)
  await engine.flush()
  await engine.flush()
  assert.equal(requests.filter(r => r.method === 'POST').length, 1)
  assert.equal(journal.pending(), 1)
  allowed = true
  await engine.flush()
  assert.equal(requests.filter(r => r.method === 'POST').length, 2)
  assert.equal(journal.pending(), 0)
})

test('conflicts isolate one branch and the reader can keep the remote position', async () => {
  const conflict = { conflict_id: 'clash', branch_id: 'branch1', item_id: 'book', state: 'pending',
    branch_position: time.point(1000), current_media_version_id: 'v1',
    current: { position: time.point(75000), revision: 15 } }
  const { recorder, journal, engine } = setup((req, path) => {
    if (path === 'sync/conflicts/clash/resolve') {
      assert.equal(JSON.parse(req.body).choice, 'current')
      assert.ok(req.headers['Idempotency-Key'])
      return response({ choice: 'current', progress: conflict.current, next_base_revision: 15, branch_mode: 'history_only' })
    }
    if (path === 'sync/conflicts/clash') return response(conflict)
    const first = JSON.parse(req.body).branch_id === 'branch1'
    return response(receipt(req.body, first ? { outcome: 'conflict_pending', next_base_revision: null, conflict_id: 'clash' } : {}))
  })
  recorder.start(0, 0)
  recorder.cut(1000, 1000, 'pause')
  journal.open({ ...session, item_id: 'other', branch_id: 'branch2', session_id: 's2' })
  journal.record({ ...book, item_id: 'other' }, 'branch2', [{ action: 'play', position: time.point(0) }])
  await engine.flush()
  assert.equal(journal.branches()[0].conflict, 'clash')
  assert.equal(journal.recent('other').pending, false)
  await engine.resolve(conflict, 'current')
  assert.equal(journal.recent('book').position.book_ms, 75000)
  assert.equal(journal.branches()[0].mode, 'history_only')
  recorder.start(1000, 2000)
  assert.equal(journal.recent('book').position.book_ms, 75000)
})

test('owner isolation and rollback across local history and events', () => {
  const { recorder, db, journal, client } = setup()
  recorder.start(0, 0)
  assert.equal(new Journal('different', db, services).pending(), 0)
  assert.throws(() => new SyncEngine(client, new Journal('different', db, services), 10))
  const original = db.write.bind(db)
  db.write = (...args) => { if (args[1] === 'recent') throw new Error('disk full'); original(...args) }
  assert.throws(() => recorder.cut(2000, 2000, 'pause'), /disk full/)
  assert.equal(journal.pending(), 1)
  assert.equal(journal.recent('book').position.book_ms, 0)
  assert.equal(JSON.parse(journal.prepare('branch1', 20)).events.length, 1)
})

test('opening the same album waits for the previous durable receipt, unrelated books are never blocked', async()=>{
  let start, allow
  const busy=new Promise(resolve=>{start=resolve})
  const gate=new Promise(resolve=>{allow=resolve})
  const {recorder,engine,journal}=setup(async req=>{
    start()
    await gate
    return response(receipt(req.body))
  })
  recorder.start(0,0)
  recorder.cut(5000,5000,'pause')
  const sending=engine.flush()
  await busy
  assert.equal(await engine.beforeOpen('different'),undefined)
  let done=false
  const pending=engine.beforeOpen(book.item_id).then(result=>{done=true;return result})
  await new Promise(resolve=>setImmediate(resolve))
  assert.equal(done,false)
  allow()
  const saved=await pending
  await sending
  assert.equal(saved.pending,false)
  assert.equal(saved.position.book_ms,5000)
  assert.equal(journal.pending(),0)
})

test('cancelling playback does not cancel a durable sync already in flight',{timeout:2000},async()=>{
  const {Cancellation,Cancelled}=require('../.cache/tests/Cancel')
  let allow
  const gate=new Promise(resolve=>{allow=resolve})
  const {recorder,engine,journal}=setup(async req=>{
    await gate
    return response(receipt(req.body))
  })
  recorder.start(0,0)
  const signal = new Cancellation()
  const pending=engine.beforeOpen(book.item_id,signal)
  signal.cancel()
  await assert.rejects(pending,Cancelled)
  assert.ok(journal.pending()>0)
  allow()
  await engine.flush()
  assert.equal(journal.pending(),0)
})

test('offline whole-book completion waits for confirmed progress and keeps revision and command ID through restart', async () => {
  const end = time.point(timeline.duration_ms)
  const { journal, recorder, db, client, engine, requests } = setup((spec, path) => {
    if (path === 'sync/batches') return response(receipt(spec.body))
    if (path === 'items/book/progress') return response({ item_id: 'book', position: end, revision: 8 })
    assert.equal(path, 'items/book/completion')
    if (spec.method === 'GET') return response({ item_id: 'book', completed: false, revision: 3 })
    return response({ item_id: 'book', completed: true, revision: 4 })
  })
  engine.online = () => false
  recorder.start(159000, 0)
  recorder.cut(160000, 1000, 'pause')
  journal.finished(book, 'branch1', end)
  const key = journal.finish('book').key
  await engine.flush()
  assert.equal(requests.length, 0)
  await new SyncEngine(client, new Journal(client.owner, db, services), 40).flush()
  assert.deepEqual(requests.map(r => r.method), ['POST','GET','GET','PUT'])
  assert.deepEqual(JSON.parse(requests.at(-1).body), {completed:true,expected_revision:3})
  assert.equal(requests.at(-1).headers['Idempotency-Key'], key)
  assert.equal(journal.finishes().length, 0)
})

test('a changed remote completion or a new local listen wins over a delayed automatic finish', async () => {
  const end = time.point(160000)
  const { journal, recorder, engine, requests } = setup((spec, path) => {
    if (path === 'sync/batches') return response(receipt(spec.body))
    if (path.endsWith('/progress')) return response({ position: end })
    return response({ item_id: 'book', completed: false, revision: 8 })
  })
  recorder.seek(160000, 0)
  journal.finished({...book, card:{completion_revision:6}}, 'branch1', end)
  await engine.flush()
  assert.match(journal.finish('book').issue, /已更改/)
  await engine.complete('book',false,'manual')
  assert.equal(journal.finishes().length, 0)
  recorder.seek(160000, 0)
  journal.finished(book, 'branch1', end)
  recorder.seek(0, 1)
  assert.equal(journal.finishes().length, 0)
  assert.equal(requests.some(r=>r.method==='PUT'),false)
})
