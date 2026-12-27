const assert = require('node:assert/strict')
const net = require('node:net')
const {randomUUID,randomBytes} = require('node:crypto')
const {setTimeout: wait} = require('node:timers/promises')
const {PublicSite} = require('../../.cache/tests/Site')
const {MemoryStore,services} = require('../fixtures.cjs')
const {Notes}=require('../../.cache/tests/Notes')
const {BookClock}=require('../../.cache/tests/Timeline')
const {Journal} = require('../../.cache/tests/Sync')
const {PlaybackApi,mediaWindow} = require('../../.cache/tests/Playback')
const {streamAudio} = require('./audio.cjs')
const {network,requests} = require('../network.cjs')({send(){ throw Error('unexpected RCP request') }})
const arkts = require('../arkts.cjs')

const origin=process.env.TEST_LAN_ORIGIN
assert.match(origin,/^http:\/\/192\.168\.50\.8:\d+$/)
const port=Number(new URL(origin).port)
const db=new MemoryStore()
const events=new Map()
let count=0
let netId=121

// Simulate the public NetHandle API. The only real TCP destination is this
// run's loopback-bound container. Request and response bytes are unmodified.
class Channel {
  handlers=new Map()
  bound=false
  on(type,listener) {this.handlers.set(type,listener)}
  async bind({port,address}) {assert.equal(address,'0.0.0.0');assert.equal(port,0)}
  async connect(opts) {
    assert.ok(this.bound)
    assert.equal(opts.address.address,'192.168.50.8')
    assert.equal(opts.address.port,port)
    count++
    await new Promise((resolve,reject)=>{
      const tcp=this.tcp=net.connect({host:'127.0.0.1',port},resolve)
      tcp.on('close',()=>this.handlers.get('close')())
      tcp.on('error',reject)
      tcp.on('data',data=>{
        for(let i=0;i<data.length;i+=513) {
          const part=data.subarray(i,i+513)
          this.handlers.get('message')({message:part.buffer.slice(part.byteOffset,part.byteOffset+part.length)})
        }
      })
    })
  }
  async getRemoteAddress() {return {address:'192.168.50.8',port}}
  async send({data}) {this.tcp.write(Buffer.from(data))}
  async close() {this.tcp?.destroy()}
}
const connection={
  NetBearType:{BEARER_CELLULAR:0,BEARER_WIFI:1,BEARER_ETHERNET:3,BEARER_VPN:4},
  getDefaultNetSync:()=>({netId,async bindSocket(c){c.bound=true}}),
  getNetCapabilitiesSync:()=>({bearerTypes:[1]}),
  createNetConnection:()=>({on:(type,handler)=>events.set(type,handler),register(){},unregister(){events.clear()}})
}
const {LocalNetwork}=arkts('platform/LocalNetwork',{
  '@kit.BasicServicesKit':{settings:{general:{BOOT_COUNTING:'boot'},getValueSync:()=> '2'}},
  '@kit.NetworkKit':{connection,socket:{constructTCPSocketInstance:()=>new Channel()}},'./Network':network
})

async function scenario(){
  const wire = new network.HarmonyTransport()
  const api = new PublicSite(origin,wire,new network.SystemVault())
  let route = new LocalNetwork({},db)
  wire.local = spec=>route.send(spec)
  await assert.rejects(api.site(),/暂停/)
  assert.equal(count,0)
  route.access.approve(origin,route.access.token)
  const before=await api.site().catch(e=>e)
  assert.match(before.message,/尚未初始化/)
  const username='readerlab', password=randomBytes(24).toString('base64url')
  await api.submit('auth/setup', JSON.stringify({site_name:'本机书库',username,password}))
  const site=await api.site()
  const client=await api.login(username,password)
  try {
    client.tokens.accessUntil=0
    const profile = await client.profile(site)
    assert.equal(profile.account.username,username)
    assert.equal(requests.length,0)
    const root=await client.get('admin/scan-directories?path=')
    await client.json('POST','admin/scan-roots',JSON.stringify({
      name:'听书',path:root.path,pin:root.pin,default_group_access:true
    }),randomUUID())
    const libs=await client.get('libraries?limit=10')
    const job=await client.json('POST','jobs',JSON.stringify({type:'scan',mode:'full',library_id:libs.items[0].library_id}),randomUUID())
    for(let i=0;i<80;i++) {
      const scan=await client.get('jobs/'+job.job_id)
      if(scan.state==='succeeded') break
      assert.ok(!['failed','cancelled'].includes(scan.state))
      await wait(500)
    }
    const listing=await client.get('items?cards=true&limit=24')
    assert.equal(listing.items.length,1)
    const book=await client.get('items/'+listing.items[0].item_id)
    const cover=await client.artwork(book.cover.url,false)
    assert.ok(cover.headers.etag && cover.data.byteLength > 0)
    assert.equal((await client.artwork(book.cover.url,false,cover.headers.etag)).status,304)
    const notes = new Notes(client, db, services)
    const point = new BookClock(book.timeline).point(1000)
    const key = notes.edit(book,point,'本机书签')
    await notes.flush()
    let mark = (await notes.refresh(book)).find(m=>m.bookmark_id===key)
    notes.edit(book,point,'听到这里',mark)
    await notes.flush()
    mark = (await notes.refresh(book)).find(m=>m.bookmark_id===key)
    assert.equal(mark.note,'听到这里')
    assert.equal(mark.revision,2)
    notes.edit(book,point,null,mark)
    await notes.flush()
    assert.equal(notes.get(key),undefined)
    console.log('PASS HTTP conditional cover and bookmark create, patch, reconcile and remove')
    const playback=new PlaybackApi(client,new Journal(client.owner,db,services),db,services)
    const direct=await playback.create(book,site,[{container:'mp3',codec:'mp3'}],'auto',0)
    await streamAudio(mediaWindow(direct,direct.position).source,book.media_version_id,client)
    await playback.close(direct.session)
    route.close()
    route = new LocalNetwork({},db)
    await client.profile(site)
    const used=count
    netId++
    events.get('netLost')({netId:netId-1})
    await assert.rejects(client.profile(site),/暂停/)
    assert.equal(count,used)
    route.access.approve(origin,route.access.token)
    await client.profile(site)
    route.access.revoke(origin)
    await assert.rejects(client.profile(site),/暂停/)
    route.access.approve(origin,route.access.token)
    await client.disconnect(true)
    console.log('PASS HTTP consent, same Wi-Fi restore, login, rotated cookies, direct playback, network loss, pause and logout')
  } finally {
    route.close()
  }
}
scenario().catch(e=>{console.error(e.message,e.stack?.split('\n').slice(1,5));process.exitCode=1})
