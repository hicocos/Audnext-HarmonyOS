const test = require('node:test')
const assert = require('node:assert/strict')
const { fixture, MemoryStore, services, timeline, response, point } = require('./fixtures.cjs')
const { Notes, dirty, asMark } = require('../.cache/tests/Notes')
const { NetworkError } = require('../.cache/tests/Site')
const book = { item_id: 'walk', title: '漫步', timeline, media_version_id: 'v1' }
const remote = { bookmark_id: 'remote', revision: 1, note: '河畔', position: point }

test('lost creation response, continued editing and a restart never create a second bookmark', async () => {
  const db = new MemoryStore()
  let original, posted = 0
  const { client } = fixture(async req => {
    if (req.method === 'GET') return response({ items: [remote] })
    if (req.method === 'POST') {
      if (!posted++) {
        original = req
        throw new NetworkError()
      }
      assert.equal(original.body, req.body)
      assert.equal(original.headers['Idempotency-Key'], req.headers['Idempotency-Key'])
      return response(remote)
    }
    assert.equal(req.method, 'PATCH')
    assert.deepEqual(JSON.parse(req.body), { note: '新笔记', expected_revision: 1 })
    return response({ ...remote, note: '新笔记', revision: 2 })
  })
  const first = new Notes(client,db,services)
  const key = first.edit(book, point, remote.note)
  await assert.rejects(first.flush(), NetworkError)
  assert.ok(first.get(key).operation)
  first.edit(book, point, '新笔记', asMark(first.get(key)))
  first.stop()
  const next = new Notes(client,db,services)
  await next.refresh(book)
  assert.equal(next.list().length, 1)
  assert.equal(next.get(key).desired, '新笔记')
  await Promise.all([next.flush(),next.flush()])
  assert.equal(next.get(key).remote.revision, 2)
  assert.ok(!dirty(next.get(key)))
  assert.equal(posted, 2)
})

test('an unsubmitted note can be discarded, and a deletion during POST uses its acknowledgement', async () => {
  let started, allow
  const sending = new Promise(resolve => { started = resolve })
  const gate = new Promise(resolve => { allow = resolve })
  const { client,requests } = fixture(async (req, path) => {
    if (req.method === 'POST') {
      started()
      await gate
      return response(remote)
    }
    assert.equal(path,'items/walk/bookmarks/remote?expected_revision=1')
    return response(new Uint8Array(0),204)
  })
  const notes = new Notes(client,new MemoryStore(),services)
  let key = notes.edit(book,point,'')
  assert.equal(notes.get(key).desired,'小径 · 00:00')
  notes.edit(book,point,null,asMark(notes.get(key)))
  await notes.flush()
  assert.equal(notes.list().length,0)
  assert.equal(requests.length,0)
  key = notes.edit(book,point,remote.note)
  const done = notes.flush()
  await sending
  notes.edit(book,point,null,asMark(notes.get(key)))
  assert.equal(notes.marks(book.item_id).length,0)
  allow()
  await done
  assert.equal(notes.list().length,0)
  assert.deepEqual(requests.map(r=>r.method),['POST','DELETE'])
})

test('bookmark conflict resolution checks both revisions and supports keeping both notes', async () => {
  let value = remote
  const {client}=fixture(async req=>{
    if(req.method==='GET') return response({items:[value]})
    if(req.method==='PATCH') return response({code:'REVISION_MISMATCH'},409)
    return response({ ...remote, bookmark_id:'second', note:'本机修改' })
  })
  const db = new MemoryStore()
  const notes = new Notes(client,db,services)
  const [original] = await notes.refresh(book)
  const key = notes.edit(book,point,'本机修改',original)
  assert.throws(()=>notes.edit(book,point,'过期编辑',original))
  value={...remote,revision:2,note:'站点修改'}
  await notes.flush()
  assert.ok(notes.get(key).issue)
  const first = await notes.compare(key)
  value={...value,revision:3,note:'再修改'}
  await assert.rejects(notes.resolve(first,'server'),/刚修改/)
  await notes.resolve(await notes.compare(key),'both')
  await notes.flush()
  assert.deepEqual(notes.list().map(n=>n.desired).sort(),['本机修改','再修改'].sort())
  assert.ok(notes.list().every(n=>!dirty(n)))
  const other=fixture(()=>{throw Error('unexpected')},'other')
  assert.equal(new Notes(other.client,db,services).list().length,0)
})

test('a new bookmark added during an in-flight flush is drained in the same pass', async()=>{
  let release, start
  const sending=new Promise(resolve=>{start=resolve})
  const gate=new Promise(resolve=>{release=resolve})
  const {client,requests}=fixture(async req=>{
    const change=JSON.parse(req.body)
    if(change.note==='第一条'){ start();await gate }
    return response({...remote,bookmark_id:change.note==='第一条'?'note1':'note2', note:change.note})
  })
  const notes=new Notes(client,new MemoryStore(),services)
  notes.edit(book,point,'第一条')
  const first=notes.flush()
  await sending
  notes.edit(book,point,'第二条')
  const second=notes.flush()
  release()
  await Promise.all([first,second])
  assert.equal(requests.length,2)
  assert.deepEqual(notes.pending(),[])
  assert.equal(notes.list('walk').length,2)
})
