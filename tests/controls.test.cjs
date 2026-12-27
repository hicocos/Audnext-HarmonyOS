const test = require('node:test')
const assert = require('node:assert/strict')
const arkts = require('./arkts.cjs')
const {emptyPlayer} = require('../.cache/tests/Player')

function setup(version = 18, background = true) {
  const states = [], metadata = [], actions = [], tasks = [], listeners = new Map()
  const session = {
    on(name, callback) { listeners.set(name, callback) },
    off(name, callback) { if (listeners.get(name) === callback) listeners.delete(name) },
    async setLaunchAbility(launcher) { assert.equal(launcher.wants[0].parameters.player, true) },
    async activate() { actions.push('active') },
    async setAVMetadata(info) { metadata.push(info) },
    async setAVPlaybackState(state) { states.push(state) },
    async deactivate() { actions.push('off') },
    async destroy() { actions.push('destroy') }
  }
  const manager = {
    async startBackgroundRunning(_context, modes) {
      assert.deepEqual(modes, ['audioPlayback'])
      tasks.push('start')
      return {continuousTaskId: 45}
    },
    async stopBackgroundRunning() { tasks.push('stop') },
    on(type, listener) { assert.ok(version >= 15); this.listener = listener },
    off(type, listener) { if (listener === this.listener) this.listener = undefined }
  }
  const modules = {
    '@kit.AbilityKit': {wantAgent:{getWantAgent:async options=>options,OperationType:{},WantAgentFlags:{}}},
    '@kit.AVSessionKit': {avSession:{createAVSession:async()=>session,PlaybackState:{
      PLAYBACK_STATE_BUFFERING:1, PLAYBACK_STATE_PLAY:2, PLAYBACK_STATE_PAUSE:3
    }}},
    '@kit.BasicServicesKit': {deviceInfo:{sdkApiVersion:version}},
    '@kit.BackgroundTasksKit': {backgroundTaskManager:manager}
  }
  const mod = arkts('platform/SystemControls', modules, () => background)
  const state = {...emptyPlayer(), book:{item_id:'book',media_version_id:'v',title:'山谷'},
    chapter:{chapter_id:'c1',title:'潮汐',start_ms:0,end_ms:60000}, duration:150000,
    playing:true, position:3000, index:0, speed:1.25}
  const player = {snapshot: state, onMessage:message=>actions.push('warning')}
  for (const name of ['play','pause','stop','chapter','jump','seek']) {
    player[name] = arg => actions.push(arg === undefined ? name : [name,arg])
  }
  const art = {load:async()=>undefined}
  const controls = new mod.SystemControls({abilityInfo:{}}, player, art)
  controls.changeSpeed = n => actions.push(['rate',n])
  async function update(changes = {}, favorite) {
    player.snapshot = {...player.snapshot,...changes}
    controls.update(player.snapshot,favorite)
    await controls.serial
  }
  return {states, metadata, actions, tasks, art, controls, session, listeners, update, manager, state}
}

test('system transport uses one session across buffering and keeps background work tied to playback',async()=>{
  const {actions,tasks,listeners,update,controls,states} = setup()
  await update({playing:false})
  assert.deepEqual(actions, [])
  await update({playing:true})
  await update({loading:true, playing:false})
  await update({loading:false, playing:true})
  assert.deepEqual(tasks,['start'])
  for (const cmd of ['play','pause','playNext','playPrevious','fastForward','rewind','stop']) listeners.get(cmd)()
  listeners.get('seek')(77777)
  listeners.get('setSpeed')(1.3)
  listeners.get('setSpeed')(7)
  assert.deepEqual(actions, ['active','play','pause',['chapter',true],['chapter',false],
    ['jump',true],['jump',false],'stop',['seek',77777],['rate',1.3]])
  await update({playing:false})
  assert.equal(states.at(-1).state,3)
  await update({playing:true})
  await controls.close()
  listeners.get('play')()
  assert.deepEqual(tasks,['start','stop','start','stop'])
  assert.deepEqual(actions.slice(-2), ['off','destroy'])
})

test('system favorites follow track changes while the chapter stays the same and reject stale card actions', async () => {
  const {metadata,states,controls,update,listeners} = setup()
  const writes=[]
  controls.toggleFavorite = id=>writes.push(id)
  const first='book/v/one', second='book/v/two'
  await update()
  assert.ok(!listeners.has('toggleFavorite'))
  await update({}, {assetId:first})
  assert.equal(metadata.at(-1).assetId,first)
  const toggle = listeners.get('toggleFavorite')
  toggle(first)
  await update({}, {assetId:first,saved:true})
  assert.equal(states.at(-1).isFavorite,true)
  await update({position:22000}, {assetId:second,saved:false})
  assert.equal(metadata.at(-1).assetId,second)
  assert.equal(states.at(-1).isFavorite,false)
  toggle(first)
  toggle(second)
  await update()
  assert.ok(!listeners.has('toggleFavorite'))
  toggle(second)
  await controls.close()
  toggle(first)
  assert.deepEqual(writes,[first,second])
})

test('devices without the optional favorite command retain normal controls and audio background work', async () => {
  const {states,controls,session,update,listeners,tasks} = setup()
  const on=session.on
  session.on=(name,callback)=>{
    if(name==='toggleFavorite') throw Error('command unavailable')
    on(name,callback)
  }
  await update({}, {assetId:'book/v/one',saved:true})
  assert.equal(states.at(-1).isFavorite,true)
  assert.deepEqual(tasks,['start'])
  assert.ok(listeners.has('pause'))
  await controls.close()
  assert.deepEqual(tasks,['start','stop'])
})

test('lock-screen times and seeks are relative to a queued track, even inside one chapter',async()=>{
  const {actions,states,metadata,update,listeners} = setup()
  await update({singleTrack:true})
  await update({singleTrack:true,chapter:{chapter_id:'t2',start_ms:60000,end_ms:150000,title:'下篇'},position:76912})
  assert.equal(metadata.at(-1).title, '下篇')
  assert.equal(metadata.at(-1).duration,90000)
  assert.equal(states.at(-1).position.elapsedTime,16912)
  listeners.get('seek')(40)
  listeners.get('seek')(90000)
  assert.deepEqual(actions.slice(-2),[['seek',60040],['seek',149999]])
})

test('only cancelling the active continuous task pauses audio, and the listener is detached',async()=>{
  const {actions,update,manager,controls} = setup()
  await update()
  manager.listener({id:22,reason:1})
  assert.deepEqual(actions,['active'])
  manager.listener({id:45,reason:1})
  assert.ok(actions.includes('pause'))
  await controls.close()
  assert.equal(manager.listener, undefined)
})

test('older devices keep playback controls without task cancellation support',async()=>{
  for (const background of [false,true]) {
    const {update,manager,controls,tasks,states} = setup(12,background)
    await update()
    assert.equal(manager.listener,undefined)
    assert.equal(states.at(-1).state,2)
    await controls.close()
    assert.deepEqual(tasks,background?['start','stop']:[])
  }
})

test('cover art which arrives after a book switch cannot replace active lock-screen metadata', async () => {
  const {art, state, update, metadata, controls} = setup()
  const jobs = []
  art.load = async url => new Promise(resolve => jobs.push(resolve))
  await update({book:{...state.book, cover:{url:'/old'}}})
  await update({book:{...state.book, item_id:'new', title:'山谷 下',cover:{url:'/new'}}})
  jobs[1]({pixels:'new cover'})
  await new Promise(resolve => setImmediate(resolve))
  jobs[0]({pixels:'old cover'})
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(metadata.at(-1).assetId,'new')
  assert.equal(metadata.at(-1).mediaImage,'new cover')
  await controls.close()
})

test('a failed state write does not leave a continuous task running while paused', async () => {
  const {session, update, controls, tasks, actions} = setup()
  await update()
  session.setAVPlaybackState = async () => { throw new Error('media service disconnected') }
  await update({playing:false})
  await update({position:4000, playing:false})
  await controls.close()
  assert.deepEqual(tasks, ['start', 'stop'])
  assert.equal(actions.filter(v=>v==='warning').length,1)
})

test('desktop controls drop stale tickets, hidden book metadata and duplicate play commands', () => {
  const {cardView,acceptsCard} = require('../.cache/tests/Cards')
  const audio = {...emptyPlayer(),book:{title:'潮汐',item_id:'id'}, position:5000, duration:10000, requested:true}
  const card = cardView(audio,true,undefined,true,false,'#00695C')
  assert.equal(card.title,'Audnext')
  assert.equal(card.detail,'正在收听')
  assert.equal(card.progress,0)
  card.ticket = 'current'
  const command = {formId:'2',ticket:'current',command:'mark'}
  assert.equal(acceptsCard(command,['2'],card),true)
  assert.equal(acceptsCard({...command,ticket:'previous'},['2'],card),false)
  assert.equal(acceptsCard({...command,command:'play'},['2'],card),false)
  assert.equal(acceptsCard(command,['3'],card),false)
  assert.equal(cardView(audio,true,undefined,false,true,'#83DCC6').progress,50)
  assert.equal(cardView(audio,false,undefined,false,true,'#83DCC6').active,false)
})

test('system pages follow chapters and the current track order, rejecting stale taps after reordering', () => {
  const { MediaList } = require('../.cache/tests/MediaList')
  const list = new MediaList()
  const state = {...emptyPlayer(),book:{title:'山谷',item_id:'b',media_version_id:'v'},index:0}
  const picks = []
  const player = {orderVersion:1, snapshot:state, clock:{data:{media_version_id:'v'},
    sections:Array.from({length:1000},(_,i)=>({title:String(i),start_ms:i*1000}))},
    seekChapter:at=>picks.push(at),play:()=>picks.push('play'),selectQueue:(index,exact)=>picks.push([index,exact]),
    queuedItem:i=>({title:'单集 '+i,album:'潮汐'})}
  const first = list.current(player,state)
  assert.equal(first.rows.length,50)
  list.select(player,first.rows[2].id)
  assert.deepEqual(picks,[2000,'play'])
  state.index = 26
  const next = list.current(player,state)
  assert.equal(next.active, first.rows[26].id)
  state.singleTrack = true
  state.queueSize = 3
  state.queueIndex = 1
  player.orderVersion++
  list.select(player,first.rows[1].id)
  const tracks = list.current(player,state)
  assert.deepEqual(tracks.rows.map(r=>r.title), ['单集 0','单集 1','单集 2'])
  list.select(player,tracks.rows[2].id)
  player.orderVersion++
  list.select(player,tracks.rows[0].id)
  assert.deepEqual(picks,[2000,'play',[2,true]])
})
