const test = require('node:test')
const assert = require('node:assert/strict')
const { fixture, response, timeline } = require('./fixtures.cjs')
const { TrackFavorites } = require('../.cache/tests/TrackFavorites')
const { BookClock } = require('../.cache/tests/Timeline')

const clock = new BookClock(timeline)
const book = {item_id:'book',media_version_id:'v1'}
const start = {book, chapter:timeline.chapters[0], position:1000}
const next = {...start, position:61000} // Same chapter, second track
const marks = (...ids) => response({media_version_id:'v1', track_ids:ids})
const wait = () => new Promise(resolve => setImmediate(resolve))
function setup(send) {
  const {client, requests} = fixture(send)
  const favorites = new TrackFavorites(client)
  favorites.follow(start, clock, true)
  return {favorites, requests}
}

test('one per-album read serves both tracks inside a chapter and queued tracks keep their own final position', async () => {
  const {favorites,requests} = setup(() => marks('two'))
  await wait()
  assert.deepEqual(favorites.current,{assetId:'book/v1/one',saved:false})
  favorites.follow(next, clock, true)
  assert.deepEqual(favorites.current,{assetId:'book/v1/two',saved:true})
  favorites.follow({...next,singleTrack:true,chapter:{chapter_id:'one'}},clock,true)
  assert.deepEqual(favorites.current,{assetId:'book/v1/one',saved:false})
  assert.equal(requests.length,1)
})

test('a heart pressed during the initial read waits for actual state and folds simultaneous commands', async () => {
  let resolve
  const pending = new Promise(done => {resolve = done})
  const {favorites,requests} = setup(req => req.method === 'GET' ? pending : response({},204))
  const id = favorites.current.assetId
  const first = favorites.toggle(id)
  const second = favorites.toggle(id)
  assert.equal(favorites.current.saved,undefined)
  resolve(marks('one'))
  assert.deepEqual(await Promise.all([first,second]),[false,undefined])
  assert.deepEqual(requests.map(req=>req.method),['GET','DELETE'])
  assert.match(requests[1].url,/me\/track-favorites\/book\/one$/)
  assert.equal(favorites.current.saved,false)
  assert.equal(await favorites.toggle(id),true)
  assert.equal(requests[2].method,'PUT')
  assert.equal(favorites.current.saved,true)
})

test('changing tracks, versions, accounts or connectivity abandons an undecided favorite command', async () => {
  for (const move of [
    f=>f.follow(next,clock,true), f=>f.follow({...start,book:{...book,media_version_id:'new'}},clock,true),
    f=>f.close(), f=>f.follow(start,clock,false)
  ]) {
    let resolve
    const pending = new Promise(done=>{resolve=done})
    const {favorites,requests} = setup(()=>pending)
    const id = favorites.current.assetId
    const work = favorites.toggle(id)
    move(favorites)
    resolve(marks('one'))
    assert.equal(await work,undefined)
    assert.equal(await favorites.toggle(id),undefined)
    assert.equal(requests.length,1)
    assert.notEqual(favorites.current?.assetId,id)
  }
})

test('a stale media version never becomes an empty favorite list or permits an accidental write', async () => {
  const {favorites,requests} = setup(()=>response({media_version_id:'other',track_ids:[]}))
  await assert.rejects(favorites.toggle(favorites.current.assetId),/专辑音频已变更/)
  assert.ok(requests.every(req=>req.method==='GET'))
  assert.equal(favorites.current.saved,undefined)
  assert.equal(favorites.current.stale,true)
  assert.match(favorites.current.issue,/专辑音频已变更/)
})

test('a favorite write completed after a track switch updates only its own track and the shelf', async () => {
  let resolve
  const pending = new Promise(done=>{resolve=done})
  const {favorites} = setup(req=>req.method==='GET'?marks():pending)
  const changes=[]
  favorites.onChange=written=>changes.push(written)
  await wait()
  const work=favorites.toggle(favorites.current.assetId)
  favorites.follow(next,clock,true)
  resolve(response({},204))
  assert.equal(await work,undefined)
  assert.equal(favorites.current.saved,false)
  favorites.follow(start,clock,true)
  assert.equal(favorites.current.saved,true)
  assert.deepEqual(changes,[false,true])
})

test('lost write responses reload the station before the next toggle decides between PUT and DELETE', async () => {
  let saved=false
  const {favorites,requests}=setup(req=>{
    if(req.method==='GET')return saved?marks('one'):marks()
    if(req.method==='PUT'){ saved=true;throw Error('response lost') }
    saved=false
    return response({},204)
  })
  await wait()
  const id=favorites.current.assetId
  assert.equal(await favorites.toggle(id),true)
  assert.equal(favorites.current.saved,true)
  assert.equal(await favorites.toggle(id),false)
  assert.deepEqual(requests.map(r=>r.method),['GET','PUT','GET','DELETE'])
  assert.equal(saved,false)
})

test('a rejected write still reports failure when the refreshed station shows no change', async () => {
  const {favorites,requests}=setup(req=>req.method==='GET'?marks():response({code:'FORBIDDEN'},403))
  await wait()
  await assert.rejects(favorites.toggle(favorites.current.assetId))
  assert.equal(favorites.current.saved,false)
  assert.deepEqual(requests.map(r=>r.method),['GET','PUT','GET'])
})

test('a slow write on the previous track does not swallow a click on the current one',async()=>{
  let release
  const delayed=new Promise(done=>{release=done})
  const {favorites}=setup(req=>req.method==='GET'?marks():req.url.endsWith('/one')?delayed:response({},204))
  await wait()
  const first=favorites.toggle(favorites.current.assetId)
  favorites.follow(next,clock,true)
  assert.equal(await favorites.toggle(favorites.current.assetId),true)
  release(response({},204))
  assert.equal(await first,undefined)
  assert.ok(favorites.current.saved)
  favorites.follow(start,clock,true)
  assert.ok(favorites.current.saved)
})
