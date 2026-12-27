const assert = require('node:assert/strict')
const { start, finish, readerFlow, services, wire } = require('./site.cjs')
const { streamAudio, decode, Disk } = require('./audio.cjs')
const { MemoryStore } = require('../fixtures.cjs')
const { Journal, SyncEngine, Recorder } = require('../../.cache/tests/Sync')
const { BookClock } = require('../../.cache/tests/Timeline')
const { Player } = require('../../.cache/tests/Player')
const { PlaybackApi, mediaWindow } = require('../../.cache/tests/Playback')
const { Downloads } = require('../../.cache/tests/Downloads')
const { Notes, dirty } = require('../../.cache/tests/Notes')
const { collectionBody, collectionPath, favorites, canDownload } = require('../../.cache/tests/Library')
const { validateExport, feedbackBody } = require('../../.cache/tests/Account')

const formats = [{ container: 'mp3', codec: 'mp3' }]
function stack({ client, book, profile }, db = new MemoryStore()) {
  const journal = new Journal(client.owner, db, services)
  const sync = new SyncEngine(client, journal, profile.account.limits.sync_batch)
  sync.online = () => wire.online
  const api = new PlaybackApi(client, journal, db, services)
  const time = new BookClock(book.timeline)
  return { api, db, journal, sync, time }
}

async function streaming(ctx) {
  const { client, site, book } = ctx
  const { api, journal, sync, time } = stack(ctx)
  const direct = await api.create(book, site, formats, 'auto', 0)
  const session = direct.session
  const recorder = new Recorder(journal, book, time, session)
  const first = mediaWindow(direct, direct.position)
  assert.equal(first.source.kind, 'tracks')
  await streamAudio(first.source, session.media_version_id, client)
  recorder.start(0, 0)
  recorder.cut(1200, 1200)
  const to = time.point(time.data.tracks[1].offset_ms + 15000)
  const second = mediaWindow(await api.select(session, to), to)
  assert.equal(second.offset, 15000)
  await streamAudio(second.source, session.media_version_id, client)
  recorder.seek(to.book_ms, 1200)
  recorder.cut(to.book_ms + 2000, 3200, 'pause')
  await sync.flush()
  assert.equal(sync.message, '')
  assert.equal(journal.pending(), 0)
  const progress = await client.get('items/' + book.item_id + '/progress')
  assert.equal(progress.position.book_ms, to.book_ms + 2000)
  await api.renew(session)
  await api.close(session)
  const hls = await api.create(book, site, [], 'hls')
  assert.deepEqual(hls.position, progress.position)
  const ready = await api.ready(hls, () => true, () => {})
  const window = mediaWindow(ready, ready.position)
  assert.equal(window.source.kind, 'manifests')
  await streamAudio(window.source, hls.session.media_version_id, client)
  await api.close(hls.session)
  console.log('PASS direct, cross-track seek, resume at', hls.position.book_ms, 'ms and HLS')
}

async function checkpoint(ctx, pos) {
  const { site, book } = ctx
  const base = stack(ctx)
  const { api, journal, time } = base
  const { session } = await api.create(book, site, formats, 'auto', 0)
  const recorder = new Recorder(journal, book, time, session)
  recorder.start(0, 0)
  recorder.seek(pos - 1000, 0)
  recorder.cut(pos, 1000, 'stop')
  await api.close(session)
  return { ...base, session }
}

async function queuePlayback(ctx) {
  const {client, book, site} = ctx
  const {api, journal, sync, time} = stack(ctx)
  let events, now = 0, count = 0
  const output = {
    now: () => now, formats: () => formats, buffered: () => true, speed() {},
    async release() {}, async play() {}, async pause() {}, async seek() {},
    async load(source, version, offset, speed, observer) {
      await streamAudio(source,version,client)
      events = observer
      ++count
    }
  }
  const player = new Player(api,sync,output,services,site)
  const entries = time.data.tracks.map(track=>({
    itemId: book.item_id, version: book.media_version_id, track: track.track_id, duration: track.duration_ms
  }))
  const path = 'items/' + book.item_id
  const send = wire.send
  try {
    // Introduce a real overlapping close and sync. A new branch on this same album must wait
    // for its own pending checkpoint before it reads the server's base revision.
    wire.send = async function(spec) {
      if (spec.method==='POST' && spec.url.endsWith('/sync/batches')) await services.wait(350)
      return send.call(this,spec)
    }
    await player.playQueue(entries, 0, 'Queue')
    assert.ok(player.snapshot.playing, player.snapshot.error)
    await player.seek(entries[0].duration-1000)
    now += 1000
    events.time(entries[0].duration)
    events.completed()
    await player.settled()
    assert.equal(player.snapshot.error, '')
    assert.equal(player.snapshot.queueIndex, 1)
    assert.equal(player.snapshot.position, entries[0].duration)
    assert.equal(count, 2)
    now += 4000
    events.time(4000)
    await player.pause()
    await player.stop()
    await sync.flush()
    assert.equal(sync.message, '')
    assert.equal(journal.pending(), 0, 'same-book queue created a progress conflict')
    assert.equal((await client.get(path + '/progress')).position.book_ms, entries[0].duration+4000)
    console.log('PASS online queue, delayed first sync, consecutive tracks without conflict')
  } finally {
    wire.send = send
    await player.stop()
    await sync.flush()
  }
}

async function syncCases(ctx) {
  const { client, book } = ctx
  const path = 'items/' + book.item_id
  const saved = await checkpoint(ctx, 47000)
  const before = wire.submissions
  wire.loseBatch = true
  await saved.sync.flush()
  assert.ok(saved.journal.pending() > 0)
  const retry = stack(ctx, saved.db)
  await retry.sync.flush()
  assert.equal(retry.journal.pending(), 0)
  assert.equal(wire.submissions, before + 1)
  const history = await client.get(path + '/history?limit=80')
  assert.equal(history.items.filter(v => v.session_id === saved.session.session_id).length, 1)
  for (const [choice, expected] of [['current', 83000], ['branch', 25000], ['position', 45000]]) {
    const earlier = await checkpoint(ctx, 25000)
    const later = await checkpoint(ctx, 83000)
    await later.sync.flush()
    await earlier.sync.flush()
    const conflicts = await client.get('sync/conflicts?state=pending&limit=100')
    const clash = conflicts.items.find(c => c.branch_id === earlier.session.branch_id)
    assert.ok(clash)
    assert.equal(clash.branch_position.book_ms, 25000)
    assert.equal(clash.current.position.book_ms, 83000)
    await earlier.sync.resolve(clash, choice, choice === 'position' ? earlier.time.point(expected) : undefined)
    assert.equal((await client.get(path + '/progress')).position.book_ms, expected)
    const resume = earlier.journal.recent(book.item_id)
    assert.equal(resume.position.book_ms, expected)
    assert.ok(!resume.pending)
  }
  console.log('PASS lost response, restart and three conflict resolutions')
}

async function library(ctx) {
  const { client, book } = ctx
  const id = book.item_id
  await client.json('PUT', 'me/shelf/' + id)
  assert.ok((await favorites(client)).some(v => v.item_id === id))
  const notes = new Notes(client, new MemoryStore(), services)
  const point = new BookClock(book.timeline).point(70000)
  const key = notes.edit(book, point, '')
  await notes.flush()
  assert.ok(!dirty(notes.get(key)))
  let mark = (await notes.refresh(book)).find(m => m.bookmark_id === key)
  assert.match(mark.note, /01:10/)
  notes.edit(book, point, 'Second note', mark)
  await notes.flush()
  mark = (await notes.refresh(book)).find(m => m.bookmark_id === key)
  assert.equal(mark.revision, 2)
  notes.edit(book, point, null, mark)
  await notes.flush()
  await notes.refresh(book)
  assert.equal(notes.get(key), undefined)

  let list = { collection_id: services.id(), name: 'Test', revision: 0 }
  const path = 'me/collections/' + list.collection_id
  const save = async (items, title = 'Test') => {
    const result = await client.json('PUT', path, collectionBody(list, title, items, true), services.id())
    list = (await client.get(collectionPath(list.collection_id))).items[0]
    assert.equal(list.revision, result.revision)
    assert.equal(list.name, title)
  }
  const all = [{ item_id: id }, ...book.timeline.tracks.map(track => ({ item_id: id, track }))]
  await save([])
  await save(all.slice(0, 1))
  await save(all)
  assert.equal(list.items.length, 3)
  await save([list.items[1], list.items[2], list.items[0]])
  await save(list.items, 'Changed')
  await save([list.items[0], list.items[2]])
  assert.equal(list.items.length, 2)
  await client.json('DELETE', path + '?expected_revision=' + list.revision + '&include_tracks=true')
  await client.json('DELETE', 'me/shelf/' + id)
  console.log('PASS shelf, notes and mixed collections')
}

async function offline(ctx) {
  const { client, site, book } = ctx
  const id = book.item_id
  const grant = 'admin/users/' + client.userId + '/download-groups/' + book.library_id
  const read = () => client.get('items/' + id)
  assert.ok(!canDownload(site, book))
  await client.json('PUT', grant, JSON.stringify({ enabled: true }))
  const allowed = await read()
  assert.ok(canDownload(site, allowed))
  const { api, journal, sync, db, time } = stack(ctx)
  const disk = new Disk()
  const manager = new Downloads(client, db, services, disk, api, sync)
  manager.enqueue(site, allowed)
  await manager.run()
  const row = manager.find(id)
  assert.equal(row.status, 'ready', row.message)
  assert.ok(row.branch)
  manager.network = () => wire.online ? 'wifi' : 'offline'
  wire.online = false
  try {
    let events, now = 0, tracks = 0
    // Decode the verified bytes with FFmpeg. Feed deterministic media-clock events to the same
    // Player that normally receives them from HarmonyOS. No network requests while disconnected.
    const output = {
      now: () => now, formats: () => [], buffered: () => false, speed() {},
      async release() {}, async play() {}, async pause() {}, async seek() {},
      async load(source, version, at, speed, callbacks) {
        assert.equal(source.kind, 'offline')
        await decode('pipe:0', disk.files.get(source.url))
        events = callbacks
        ++tracks
      }
    }
    const player = new Player(api, sync, output, services, site)
    player.downloads = manager
    await player.open(id, 0, true, 'offline')
    assert.ok(player.snapshot.playing, player.snapshot.error)
    const first = time.data.tracks[0].duration_ms
    await player.seek(first - 1000)
    now += 1000
    events.time(first)
    events.completed()
    await player.settled()
    assert.equal(tracks, 2)
    assert.equal(player.snapshot.position, first)
    now += 81000 - first
    events.time(81000 - first)
    await player.pause()
    assert.equal(player.snapshot.position, 81000)
    assert.ok(journal.pending() > 0)
    await player.stop()
  } finally {
    wire.online = true
  }
  await sync.flush()
  assert.equal(journal.pending(), 0)
  assert.equal((await client.get('items/' + id + '/progress')).position.book_ms, 81000)
  await client.json('PUT', grant, JSON.stringify({ enabled: false }))
  assert.ok(!canDownload(site, await read()))
  await assert.rejects(manager.review(id))
  assert.equal(manager.find(id).status, 'denied')
  await manager.remove(id)
  assert.equal(disk.files.size, 0)
  console.log('PASS grant, verified files, offline transition, deferred sync, revocation and cleanup')
}

async function account(ctx) {
  const { client, book } = ctx
  const data = require('node:fs').readFileSync('avatar.jpg')
  const id = await client.saveAvatar(data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength))
  assert.equal((await client.get('me')).avatar_id, id)
  const picture = await client.artwork('/api/v1/me/avatar/' + id, false)
  assert.ok(picture.data.byteLength > 0)
  await client.json('DELETE', 'me/avatar')
  assert.ok(!(await client.get('me')).avatar_id)
  console.log('PASS avatar authorize, upload, fetch and reset')
  const sent = await client.json('POST', 'me/feedback', feedbackBody('Local station test', 1, book))
  const path = 'me/feedback/' + sent.feedback_id
  const loaded = await client.get(path)
  assert.equal(loaded.item_id, book.item_id)
  await client.json('DELETE', path + '?revision=' + loaded.revision)
  for (const days of [1, 7, 30]) {
    const report = await client.get('me/listening?days=' + days + '&time_zone=Asia%2FShanghai')
    assert.equal(report.days, days)
    assert.ok(report.series.length > 0)
  }
  const job = await client.json('POST', 'me/export')
  for (let i = 0; i < 60; ++i) {
    const result = await client.get('me/export')
    if (result.state === 'ready') {
      assert.equal(result.export_id, job.export_id)
      const file = await client.records(job.export_id)
      validateExport(file, result, client.userId)
      assert.ok(JSON.parse(file).history.length)
      console.log('PASS feedback, statistics and account export')
      return
    }
    await services.wait(500)
  }
  throw Error('export timed out')
}

async function run() {
  const ctx = await start()
  try {
    await library(ctx)
    await streaming(ctx)
    await queuePlayback(ctx)
    await syncCases(ctx)
    await offline(ctx)
    await account(ctx)
  } finally {
    await finish(ctx.api, ctx.client, ctx.profile)
  }
  console.log('PASS logout and device reuse')
  await readerFlow(ctx)
}

run().catch(err => {
  console.error(err.name, err.code ?? '', err.message, err.stack?.split('\n')[1])
  process.exitCode = 1
})
