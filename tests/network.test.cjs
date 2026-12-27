const test = require('node:test')
const assert = require('node:assert/strict')
const bindings = require('./network.cjs')
const { Cancellation } = require('../.cache/tests/Cancel')
const { PublicSite, NetworkError } = require('../.cache/tests/Site')
const { origin, response, cookies, loginBody } = require('./fixtures.cjs')

test('HarmonyOS transport isolates each RCP session and replaces stored cookies together on refresh', async () => {
  const { network, requests, secrets } = bindings({
    async send({url}) {
      if (url.endsWith('/auth/login')) return response(loginBody(),200,cookies('a'))
      if (url.endsWith('/auth/refresh')) return response(loginBody(),200,cookies('b'))
      return response({username:'reader',user_id:'reader'})
    }
  })
  const vault = new network.SystemVault()
  const api = new PublicSite(origin, new network.HarmonyTransport(), vault)
  const reader = await api.login('reader','dummy')
  const profile = await reader.profile({name:'test'})
  const initial = await vault.read(reader.owner)
  assert.equal(initial.access,'access-a')
  assert.equal(secrets.size,1)
  const [alias, fields] = [...secrets.entries()][0]
  assert.match(alias,/^audnext\.[a-f0-9]{64}$/)
  assert.equal(fields.get(4),0)
  assert.equal(fields.get(3),1)
  reader.tokens.accessUntil = 0
  await Promise.all([reader.profile(profile.site), reader.profile(profile.site)])
  const fresh = await vault.read(reader.owner)
  assert.deepEqual([fresh.access,fresh.refresh], ['access-b','refresh-b'])
  await reader.disconnect(false)
  const restored = await api.restore(profile)
  assert.equal((await restored.profile(profile.site)).userId,'reader')
  await restored.disconnect(true)
  assert.equal(await vault.read(reader.owner),undefined)
  assert.equal(secrets.size,0)
  assert.equal(new Set(requests.map(x=>x.session)).size,requests.length)
  assert.ok(requests.every(x=>x.session.closed && !x.request.configuration.transfer.autoRedirect &&
    x.request.configuration.security.remoteValidation==='system'))
  const attempts=requests.filter(x=>x.request.url.endsWith('/auth/refresh'))
  assert.equal(attempts.length,1)
  assert.ok(attempts[0].request.headers.Cookie.includes('refresh-a'))
})

test('RCP chunks preserve binary and multibyte data, cancel on overrun and always release the session', async () => {
  const book = {title:'星海'.repeat(13579)}
  const {network,requests} = bindings({send:async()=>response(book,200,[],{'Content-Type':'application/json'})})
  const wire = new network.HarmonyTransport()
  const spec={url:origin+'/api/v1/items',headers:{},method:'GET',maxBytes:128000}
  const result=await wire.send(spec)
  assert.deepEqual(JSON.parse(wire.decode(result.data)),book)
  assert.equal(result.headers['content-type'],'application/json')
  await assert.rejects(wire.send({...spec,maxBytes:6000}),/数据过大/)
  assert.equal(requests[1].request.cancelled,true)
  assert.ok(requests.every(x=>x.session.closed))
})

test('RCP interruption, certificate error and timeout are distinguished', async () => {
  let fail
  const {network,requests}=bindings({send:()=>new Promise((_,reject)=>{fail=reject})})
  const wire = new network.HarmonyTransport()
  const spec = {url:origin,headers:{},method:'GET',maxBytes:100}
  const signal = new Cancellation()
  const pending = wire.send({...spec,signal})
  signal.cancel()
  fail(new Error('cancelled'))
  await assert.rejects(pending,/已取消/)
  assert.ok(requests[0].request.cancelled)
  const tls=wire.send(spec)
  fail({code:1007900060})
  await assert.rejects(tls,e=>!(e instanceof NetworkError) && e.message.includes('证书'))
  const timeout=wire.send(spec)
  fail({code:1007900028})
  await assert.rejects(timeout,e=>e instanceof NetworkError && e.message.includes('超时'))
  assert.ok(requests.every(x=>x.session.closed))
})

test('a reader-selected CA is scoped to one HTTPS API and cannot reach a different port or release host', async () => {
  const {network, requests} = bindings({send:async()=>response({name:'私有站点'})})
  const ca = 'test-public-ca'
  const site = new network.HarmonyTransport(origin,ca)
  const spec = {url: origin+'/api/v1/site',method:'GET',headers:{},maxBytes:8192}
  await site.send(spec)
  assert.deepEqual(requests[0].request.configuration.security.remoteValidation,{content:ca})
  for (const url of [origin+'.invalid/api/v1/site',origin+':9443/api/v1/site','https://api.github.com/repos/x',
    'http://192.168.0.1/api/v1/site']) await assert.rejects(site.send({...spec,url}),/跨站点/)
  assert.equal(requests.length,1)
  assert.throws(()=>new network.HarmonyTransport('http://192.168.0.1',ca),/HTTPS/)
})

test('an encrypted thumbnail row can only be reused after its signed-in site confirms the same entity', async () => {
  const { CoverCache } = require('../.cache/tests/CoverCache')
  const { MemoryStore,fixture } = require('./fixtures.cjs')
  const url = '/api/v1/media/v1/covers/cover1'
  const tag='"image-1"'
  const {client,requests} = fixture(()=>response(new Uint8Array(),304,[],{etag:tag}))
  const db = new MemoryStore()
  const cache = new CoverCache(db,client.owner)
  const key = url+'/240'
  cache.put(key,tag,3,'YXVk')
  const next = new CoverCache(db,client.owner)
  assert.equal(new CoverCache(db,'other').tag(key),undefined)
  assert.equal((await client.artwork(url,false,next.tag(key))).status,304)
  assert.equal(requests[0].headers['If-None-Match'],tag)
  assert.equal(next.read(key,tag),'YXVk')
  await assert.rejects(client.artwork(url,false,'"another"'))
  next.clear()
  assert.equal(new CoverCache(db,client.owner).size,0)
})
