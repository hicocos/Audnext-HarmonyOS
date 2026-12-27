const test = require('node:test')
const assert = require('node:assert/strict')
const { createHash } = require('node:crypto')
const { canDownload } = require('../.cache/tests/Library')
const { PlaybackApi } = require('../.cache/tests/Playback')
const { Journal, SyncEngine } = require('../.cache/tests/Sync')
const { allowedTime, checkManifest, compatible, Downloads, fetchAudio, fileKey, validCopy } = require('../.cache/tests/Downloads')
const { response, fixture, MemoryStore, services, timeline } = require('./fixtures.cjs')

const digest = data => createHash('sha256').update(data).digest('hex')
const bytes = Buffer.alloc(610000,0x43)
const data = [bytes,Buffer.alloc(17210,0x51)]
const site = { name:'Test', web_download:true, web_playback:true }
const book = { item_id:'item', media_version_id:'v1',title:'两轨',permissions:{play:true,download:true}, availability:'available',timeline }
const files = data.map((b,i)=>({
  resource_id:'audio'+i,track_ids:[timeline.tracks[i].track_id],content_type:'audio/mpeg',url:'/api/v1/media/v1/downloads/audio'+i,
  length_bytes:b.length,etag:'"media-'+i+'"',sha256:digest(b)
}))
const manifest = {item_id:'item',media_version_id:'v1',offline_valid_until:new Date(Date.now()+3600000).toISOString(),files,timeline}

class Disk {
  files = new Map()
  async bytes(k){return this.files.get(k)?.length??0}
  async append(k,position,chunk){
    if(position)assert.equal(position,this.files.get(k).length)
    this.files.set(k,Buffer.concat([position?this.files.get(k):Buffer.alloc(0),Buffer.from(chunk)]))
  }
  async remove(k){this.files.delete(k)}
  async digest(k){return digest(this.files.get(k))}
  async free(){return 1024*1024*4}
}

function ranged(req,index) {
  const file=files[index]
  assert.equal(req.headers['If-Match'],file.etag)
  const [a,b]=req.headers.Range.slice(6).split('-').map(Number)
  return response(data[index].subarray(a,b+1),206,[],{
    'content-length':String(b-a+1),
    'content-range':'bytes '+a+'-'+b+'/'+data[index].length,etag:file.etag
  })
}

test('a fresh book grant is required, including when a legacy site omits web_download',()=>{
  assert.ok(canDownload(site,book))
  assert.ok(canDownload({name:'legacy'},book))
  for(const patch of [{maintenance:true},{web_download:false}])assert.ok(!canDownload({...site,...patch},book))
  for(const change of [{availability:'processing'},{permissions:{play:true}},{timeline:undefined},
    {media_version_id:'revised'},{card:{has_audio:false}},{permissions:{download:false}}]){
    assert.equal(canDownload(site,{...book,...change}),false)
  }
})

test('manifests pin every track, file, strong validator and exact API route',()=>{
  assert.equal(checkManifest(manifest,'item','v1'),data[0].length+data[1].length)
  for (const change of [{url:'https://other.example/'+files[0].url},{url:'/api/v1/media/v2/downloads/audio0'},
    {resource_id:'../escape'},{url:files[1].url},{track_ids:['two']},{track_ids:['one','two']},{etag:'W/"x"'},
    {etag:'""'},{etag:'"x\n"'},{sha256:'00'},{length_bytes:-1},{length_bytes:3.1}]){
    assert.throws(()=>checkManifest({...manifest,files:[{...files[0],...change},files[1]]},'item','v1'))
  }
  assert.throws(()=>checkManifest({...manifest,offline_valid_until:'invalid'},'item','v1'))
  assert.ok(compatible(manifest,{ ...manifest, files:files.map(f=>({...f,etag:'"rotated"'})).reverse(),
    timeline:Object.fromEntries(Object.entries(timeline).reverse()) }))
  assert.ok(!compatible(manifest,{...manifest,files:[{...files[0],sha256:'0'.repeat(64)},files[1]]}))
  assert.notEqual(fileKey(services,'one','v1',files[0]),fileKey(services,'two','v1',files[0]))
  assert.equal(allowedTime({...manifest,offline_valid_until:new Date(100*86400000).toISOString()},1),30*86400000+1)
})

test('pause then resume requests the exact missing suffix and verifies the assembled SHA-256',async()=>{
  const disk=new Disk()
  let active=true
  const {client,requests}=fixture(req=>ranged(req,0))
  await assert.rejects(fetchAudio(client,files[0],disk,'k',()=>active,n=>{if(n>0)active=false}),/暂停/)
  assert.equal(await disk.bytes('k'),524288)
  active=true
  await fetchAudio(client,files[0],disk,'k',()=>active,()=>{})
  assert.equal(requests[1].headers.Range,'bytes=524288-609999')
  assert.deepEqual(disk.files.get('k'),bytes)
  disk.files.get('k')[1]=0
  await assert.rejects(fetchAudio(client,files[0],disk,'k',()=>true,()=>{}),/校验失败/)
  assert.equal(await disk.bytes('k'),0)
})

test('an ignored range replaces the entire file. A stale or truncated response cannot be appended',async()=>{
  const disk=new Disk()
  const {client}=fixture(()=>response(bytes,200,[],{'content-length':String(bytes.length),etag:files[0].etag}))
  disk.files.set('k',Buffer.alloc(123,5))
  await fetchAudio(client,files[0],disk,'k',()=>true,()=>{})
  assert.deepEqual(disk.files.get('k'),bytes)
  for(const fields of [{'content-length':'10'},{etag:'"wrong"'},{'content-range':'bytes 2-3/4'}]){
    const {client}=fixture(req=>{const res=ranged(req,0);Object.assign(res.headers,fields);return res})
    await assert.rejects(fetchAudio(client,files[0],disk,'other',()=>true,()=>{}))
    assert.equal(await disk.bytes('other'),0)
  }
})

function stack(handler) {
  const disk = new Disk(), db = new MemoryStore()
  const {client,requests} = fixture((req,path)=>{
    const reply=handler?.(req,path)
    if(reply!==undefined)return reply
    if(path==='site')return response(site)
    if(path==='items/item')return response(book)
    if(path.endsWith('/download'))return response(manifest)
    if(path.startsWith('media/'))return ranged(req,Number(path.at(-1)))
    if(path==='playback/sessions')return response({code:'LIMIT_REACHED'},429)
    if(path==='me/downloads/v1')return response(new Uint8Array(),204)
    throw Error('unexpected '+path)
  })
  const journal=new Journal(client.owner,db,services)
  const sync=new SyncEngine(client,journal,40)
  const api=new PlaybackApi(client,journal,db,services)
  const manager=new Downloads(client,db,services,disk,api,sync)
  return {client,manager,disk,journal,db,requests}
}

test('metered downloads wait. A verified copy plays without a sync grant but a positive denial disables it',async()=>{
  let revoked=false
  const {manager,disk,requests}=stack((_,path)=>{if(revoked && path==='items/item')return response({},403)})
  manager.network=()=> 'metered'
  manager.enqueue(site,book)
  await manager.run()
  assert.equal(manager.find('item').status,'queued')
  assert.equal(requests.length,0)
  manager.network=()=> 'wifi'
  await manager.run()
  assert.ok(validCopy(manager.find('item')))
  const row=manager.find('item')
  assert.ok(!validCopy(row,row.expires))
  assert.ok(!validCopy(row,row.checked-3600000))
  manager.network=()=> 'offline'
  const copy=await manager.open('item',site)
  assert.equal(copy.localOnly,true)
  assert.equal((await manager.window(copy,75000)).offset,15000)
  manager.network=()=> 'wifi'
  revoked=true
  await assert.rejects(manager.review('item'))
  assert.equal(manager.find('item').status,'denied')
  await assert.rejects(manager.window(copy,0))
  manager.network=()=> 'offline'
  await assert.rejects(manager.open('item',site))
  await manager.remove('item')
  assert.equal(manager.list().length,0)
  assert.equal(disk.files.size,0)
})

test('removing a stalled download does not wait for unrelated queued books', {timeout:2000},async()=>{
  let startFirst, startNext, releaseNext
  const first = new Promise(resolve=>{startFirst=resolve})
  const next = new Promise(resolve=>{startNext=resolve})
  const gate = new Promise(resolve=>{releaseNext=resolve})
  const {manager}=stack((req,path)=>{
    if(path==='items/item') {startFirst();return new Promise(()=>{})}
    if(path==='items/next') {startNext();return gate}
  })
  manager.enqueue(site,book)
  await first
  manager.enqueue(site,{...book,item_id:'next',media_version_id:'v2',timeline:{...timeline,media_version_id:'v2'}})
  const removal=manager.remove('item')
  await next
  await removal
  assert.equal(manager.find('item'),undefined)
  assert.equal(manager.find('next').status,'running')
  releaseNext(response({},403))
  await manager.run()
  assert.equal(manager.find('next').status,'denied')
})

test('a stale license result never resurrects a copy removed while verification is pending', async()=>{
  let verify=false,release,enter
  const pending=new Promise(resolve=>{release=resolve})
  const started=new Promise(resolve=>{enter=resolve})
  const {manager,disk}=stack((req,path)=>{
    if(verify && path.endsWith('/download')) {enter();return pending}
  })
  manager.enqueue(site,book)
  await manager.run()
  verify=true
  const checking=manager.review('item')
  await started
  await manager.remove('item')
  release(response(manifest))
  await assert.rejects(checking)
  assert.equal(manager.list().length,0)
  assert.equal(disk.files.size,0)
})

const { albumIds, downloadChoices } = require('../.cache/tests/Downloads')
const { Cancellation } = require('../.cache/tests/Cancel')
const { ApiError } = require('../.cache/tests/Site')

test('batch selection keeps album order and excludes episodes, existing files, duplicates and denials', async () => {
  const entries = ['a', 'b', 'c', 'a', 'd', 'e', 'f', 'g'].map(item_id => ({item_id}))
  entries.push({item_id: 'track', track: {track_id: 'one'}}, {item_id: 'legacy', source_track_id: 'two'},
    {item_id: 'paper', preview: {has_audio: false}})
  const ids = albumIds(entries, [{item: {item_id: 'b'}}])
  assert.deepEqual(ids, ['a', 'c', 'd', 'e', 'f', 'g'])
  let active = 0, high = 0
  const read = []
  const choices = await downloadChoices(ids, site, new Cancellation(), async id => {
    high = Math.max(high, ++active)
    await new Promise(resolve => setImmediate(resolve))
    active--
    if (id === 'd') throw new ApiError(403, 'FORBIDDEN')
    if (id === 'g') return {...book, item_id: id, permissions: {download: false}}
    return {...book, item_id: id}
  }, n => read.push(n))
  assert.equal(high, 3)
  assert.deepEqual(read, [3, 6])
  assert.deepEqual(choices.map(x => x.item_id), ['a', 'c', 'e', 'f'])
  assert.ok(choices.every(row => !row.timeline && !row.permissions))
})

test('batch queue checks current grants and commits once or rolls back the entire selection', async () => {
  const {manager, db, requests} = stack()
  manager.network = () => 'metered'
  const choices = ['a', 'b', 'c', 'd', 'a'].map(item_id => ({...book, item_id}))
  const grants = new Map(['a', 'c', 'd'].map(id => [id, {library: '', version: id === 'c' ? 'old' : 'v1'}]))
  let updates = 0
  manager.onChange = () => { updates++ }
  const write = db.write.bind(db)
  db.write = (owner, box, id, ...args) => {
    if (id === 'd') throw new Error('full')
    write(owner, box, id, ...args)
  }
  assert.throws(() => manager.enqueueList(site, choices, grants), /full/)
  assert.equal(updates, 0)
  assert.equal(manager.list().length, 0)
  db.write = write
  assert.equal(manager.enqueueList(site, choices, grants), 2)
  assert.equal(manager.enqueueList(site, choices, grants), 0)
  assert.deepEqual(manager.list().reverse().map(x => x.item.item_id), ['a', 'd'])
  assert.equal(updates, 1)
  assert.equal(requests.length, 0)
  assert.throws(() => manager.enqueueList({...site, web_download: false}, choices, grants))
  manager.network = () => 'offline'
  assert.throws(() => manager.enqueueList(site, choices, grants))
})

test('dismissing the download chooser stops subsequent album fetches', async () => {
  const signal = new Cancellation()
  let checked = 0
  await assert.rejects(downloadChoices(['a', 'b', 'c', 'd'], site, signal, async id => {
    checked++
    return {...book, item_id: id}
  }, () => signal.cancel()), /已取消/)
  assert.equal(checked, 3)
})

const { CopyBatch, candidates, due } = require('../.cache/tests/CopyBatch')
function row(name, status='ready', size=100) {
  return {item:{item_id:name,title:name}, version:'v1', updated:1, status, bytes:size, total:size, done:1, count:1,
    expires:Date.now()+86400000,checked:Date.now()}
}

test('storage cleanup excludes playing and running titles, then rechecks each row before deletion', async () => {
  const rows = [row('one'),row('two','failed',300),row('three'),row('four','running'),row('five','queued')]
  assert.deepEqual(candidates(rows, false, 'one').map(x=>x.item.item_id), ['two','three'])
  assert.deepEqual(candidates(rows, true, 'one').map(x=>x.item.item_id), ['one','three'])
  assert.ok(due(rows[0], Date.now()))
  const removed = []
  const files = { find:id=>id==='three'?{...rows[2],updated:2}:rows.find(b=>b.item.item_id===id),
    remove:async id=>removed.push(id) }
  const task = new CopyBatch(files, () => 'one')
  let state
  task.onChange = b => {state=b}
  await task.run(false, rows)
  assert.deepEqual(removed,['two'])
  assert.equal(state.done,5)
  assert.equal(state.issues.length,4)
  assert.match(state.result, /已移除 1 本，约 300 B/)
  task.reset()
  assert.equal(state, undefined)
})

test('batch review bounds a stalled request, reports remaining books and can be stopped between rows', async () => {
  const rows = [row('one'), row('two'), row('three')]
  const called = []
  const files = {
    network: () => 'wifi',
    find: id => rows.find(b => b.item.item_id===id),
    review(id, signal) {
      called.push(id)
      if (id==='one') return new Promise(()=>{})
      return Promise.resolve(rows[1])
    }
  }
  const task = new CopyBatch(files, () => undefined, 15)
  let state
  task.onChange = next => {
    state = next
    if (next.done === 2 && !next.stopping) task.stop()
  }
  await task.run(true,rows)
  assert.deepEqual(called, ['one','two'])
  assert.equal(state.done,2)
  assert.equal(state.total,3)
  assert.match(state.issues[0], /复核超时/)
  assert.match(state.result, /1 本许可可用，1 本未处理，1 本需处理/)
})

test('account switch cancels active checks and publishes no results to the new account', async () => {
  const rows = [row('one'),row('two')]
  let cancelled = 0, reports = 0
  const files = {
    network: () => 'wifi', find: id => rows.find(b => b.item.item_id===id),
    review: (_id, signal) => new Promise(()=>{signal.listen(()=>cancelled++)})
  }
  const task = new CopyBatch(files, () => undefined)
  task.onChange = () => reports++
  const run = task.run(true,rows)
  task.close()
  await run
  assert.equal(reports,1)
  assert.equal(cancelled,1)
})
