const test=require('node:test')
const assert=require('node:assert/strict')
const {MemoryStore,fixture,services,response}=require('./fixtures.cjs')
const {SkipStore}=require('../.cache/tests/SkipStore')
const {NetworkError}=require('../.cache/tests/Site')
const rule={item_id:'a',intro_seconds:35,outro_seconds:20,revision:0}

test('an offline edit survives restart and a lost write acknowledgement reuses the exact body and key',async()=>{
  const db=new MemoryStore()
  let count=0
  const {client,requests}=fixture(()=>{
    if(++count===1)throw new NetworkError()
    return response({...rule,revision:1})
  })
  const one=new SkipStore(client,db,services)
  one.online=()=>false
  assert.equal(await one.save(rule),'pending')
  assert.equal(requests.length,0)
  const two=new SkipStore(client,db,services)
  assert.deepEqual(await two.refresh('a'),rule)
  await two.flush()
  assert.equal(two.count(),1)
  const three=new SkipStore(client,db,services)
  await three.flush()
  assert.equal(three.count(),0)
  assert.equal(three.value('a').revision,1)
  assert.ok(requests[0].headers['Idempotency-Key'])
  assert.equal(requests[0].headers['Idempotency-Key'],requests[1].headers['Idempotency-Key'])
  assert.equal(requests[0].body,requests[1].body)
})

test('a newer server rule wins, late reads do not replace offline edits and old servers keep a local choice',async()=>{
  const db=new MemoryStore()
  const updated={...rule,revision:3,intro_seconds:20}
  let resolve
  const wait=new Promise(done=>{resolve=done})
  let first=true
  const {client}=fixture(req=>{
    if(first){first=false;return wait}
    return req.method==='PUT'?response({code:'REVISION_MISMATCH'},409):response(updated)
  })
  const store=new SkipStore(client,db,services)
  const slow=store.refresh('a')
  store.online=()=>false
  await store.save(rule)
  resolve(response({...rule,intro_seconds:5}))
  assert.deepEqual(await slow,rule)
  store.online=()=>true
  assert.equal(await store.save(rule),'conflict')
  assert.deepEqual(store.value('a'),updated)
  const old=new SkipStore(fixture(()=>response({},404),'old').client,db,services)
  assert.equal(await old.save(rule),'local')
  assert.deepEqual(old.value('a'),rule)
  assert.equal(old.count(),0)
})
