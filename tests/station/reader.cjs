const assert = require('node:assert/strict')
const {setTimeout:wait} = require('node:timers/promises')
const arkts = require('../arkts.cjs')
const networkBindings = require('../network.cjs')
const renderer = require('../renderer.cjs')
const {MemoryStore} = require('../fixtures.cjs')
const {decode, Disk} = require('./audio.cjs')
const bridge = require('./loopback.cjs')

// Cross the model/platform boundary on a real local station. Test adapters
// provide the OS, while login, device selection, AVPlayer event handling,
// file-independent playback and shutdown use the same code as the HAP.
async function readerSession(ctx, wire, user, password) {
  const {network, secrets, requests} = networkBindings(wire)
  const {HarmonyOutput, players} = renderer(url => decode(url))
  const channels = []
  const db = new MemoryStore()
  db.write('@device','settings','appearance',{updates:false})
  const native = arkts('platform/Database', {'./Network':network})
  const sdk = {
    '@kit.AbilityKit': {ConfigurationConstant:{ColorMode:{COLOR_MODE_DARK:2}}},
    '@kit.ArkUI': {window:{AvoidAreaType:{TYPE_SYSTEM:1,TYPE_NAVIGATION_INDICATOR:2}},
      display:{getDefaultDisplaySync:()=>({densityPixels:2})}},
    '@kit.BasicServicesKit': {deviceInfo:{sdkApiVersion:18}},
    '@kit.LocalizationKit': {i18n:{getTimeZone:()=>({getID:()=> 'Asia/Shanghai'})}},
    '../platform/Database': {NativeServices:native.NativeServices, Database:{open:async()=>db}},
    '../platform/Network': network,
    '../platform/LocalNetwork': {},
    '../platform/Storage': {AudioFiles:Disk,networkLabel:()=>'当前使用 Wi-Fi',unmetered:()=>false,networkType:()=>wire.online?'wifi':'offline'},
    '../platform/Loopback': {Loopback:class {constructor(){const channel=bridge();channels.push(channel);return channel.loop}}},
    '../platform/HarmonyOutput': {HarmonyOutput},
    '../platform/Desktop': {}, '../platform/SystemControls': {SystemControls:class {update(){} async close(){}}},
    '../platform/Artwork': {Artworks:class {async load(){} close(){}}},
    '../ui/Theme': {Palette:class {}, Preferences:class {
      speed=1; volume=100; fade=0; playback='auto'; back=15; forward=15; automatic=true
      effect='original'; skipSilence=false; systemEffects=false; preferLocal=true; wifiOnly=true
    }}
  }
  const model = arkts('model/Books', sdk)
  const {Reader} = arkts('model/Reader', {...sdk, './Books':model})
  const win = {
    async setWindowLayoutFullScreen(){}, on(){}, async setWindowSystemBarProperties(){},
    getWindowAvoidArea:()=>({topRect:{height:48},bottomRect:{height:32}})
  }
  const context = {config:{colorMode:1},filesDir:'.'}
  const origin = ctx.profile.origin
  const book = ctx.book
  const reader = new Reader()
  db.write('@device','devices',reader.deviceKey(origin,user),ctx.profile.deviceId)
  try {
    await reader.boot(context,win)
    assert.ok(!reader.profile && !reader.client)
    const site=await reader.publicSite(origin).site()
    await reader.login(site,origin,user,password)
    assert.equal(reader.profile.deviceId,ctx.profile.deviceId)
    await reader.books.refreshHome()
    assert.equal(reader.books.home.counts.readable_items,1)
    assert.equal(reader.books.recent[0].item_id,book.item_id)
    const detail=await reader.detail(book.item_id)
    assert.equal(reader.allowed(detail),false)
    assert.equal(secrets.size,1)
    reader.play(detail,71000)
    await reader.player.settled()
    assert.ok(reader.audio.playing,reader.audio.error)
    const start=book.timeline.tracks[1].offset_ms
    assert.equal(players[0].offset,71000-start)
    assert.equal(reader.audio.position,71000)
    assert.equal(players[0].audioRendererInfo.usage,7)
    const assetId = [book.item_id, book.media_version_id, book.timeline.tracks[1].track_id].join('/')
    assert.equal(reader.trackFavorite?.assetId,assetId)
    await reader.toggleTrack(assetId)
    assert.equal(reader.trackFavorite?.saved,true)
    assert.equal(reader.books.trackSignal,1)
    const marks = () => reader.client.get('me/track-favorites/' + book.item_id)
    assert.deepEqual((await marks()).track_ids,[book.timeline.tracks[1].track_id])
    reader.changeSpeed(1.25)
    assert.equal(players[0].speed,1.25)
    players[0].tick(73500-start,2000)
    players[0].emit('audioOutputDeviceChangeWithInfo',{changeReason:2})
    assert.equal(players[0].volume,0)
    await reader.player.settled()
    assert.equal(reader.audio.playing,false)
    await reader.sync.flush()
    assert.equal(reader.sync.message,'')
    assert.equal(reader.journal.pending(),0)
    assert.equal((await reader.client.get('items/'+book.item_id+'/progress')).position.book_ms,73500)
    await reader.shutdown()
    assert.equal(reader.profile,undefined)
    assert.equal(secrets.size,1)
    await reader.boot(context,win)
    assert.ok(reader.profile,reader.loginError)
    assert.equal(reader.profile.deviceId,ctx.profile.deviceId)
    await reader.books.refreshHome()
    assert.equal(reader.books.recent[0].card.progress_ms,73500)
    reader.expand(true)
    await reader.player.settled()
    assert.ok(reader.audio.playing,reader.audio.error)
    assert.equal(reader.audio.position,73500)
    assert.equal(reader.audio.speed,1.25)
    for (let i=0;i<80 && reader.trackFavorite?.saved === undefined;i++) await wait(25)
    assert.deepEqual(reader.trackFavorite,{assetId,saved:true})
    await reader.toggleTrack()
    assert.equal(reader.trackFavorite?.saved,false)
    assert.deepEqual((await marks()).track_ids,[])
    console.log('PASS favorite current track, read after restart and remove from the same album')
    const send = wire.send
    let lost = 0
    try {
      wire.send = async function(request) {
        const result = await send.call(this,request)
        if (request.method === 'PUT' && request.url.includes('/me/track-favorites/') && result.status === 204) {
          lost++
          throw Error('lost successful favorite response')
        }
        return result
      }
      await reader.toggleTrack(assetId)
      assert.equal(reader.trackFavorite?.saved,true)
      assert.equal(reader.toast,'已收藏本集')
      assert.equal(lost,1)
      await reader.toggleTrack(assetId)
      assert.deepEqual((await marks()).track_ids,[])
      console.log('PASS reload confirmed favorite after lost response, no duplicate submission')
    } finally {
      wire.send = send
    }
    await reader.leave(true)
    assert.equal(secrets.size,0)
    assert.equal(db.read('@device','settings','active'),undefined)
    assert.ok(requests.every(v=>v.request.configuration.security.remoteValidation==='system'))
    for (let i=0;i<50 && requests.some(v=>!v.session.closed);i++) await wait(25)
    assert.ok(requests.every(v=>v.session.closed))
    console.log('PASS ArkTS reader sign-in, playback, disconnect, restart at 73500 ms and sign-out')
  } finally {
    await reader.shutdown()
    for(const channel of channels) channel.close()
  }
}

module.exports = readerSession
