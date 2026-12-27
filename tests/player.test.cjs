const test = require('node:test')
const assert = require('node:assert/strict')
const { PlaybackApi } = require('../.cache/tests/Playback')
const { BookClock } = require('../.cache/tests/Timeline')
const { Journal, SyncEngine } = require('../.cache/tests/Sync')
const { Player, DecodeError } = require('../.cache/tests/Player')
const { session, timeline, response, fixture, MemoryStore, services, sha } = require('./fixtures.cjs')

const clock = new BookClock(timeline)
const book = { timeline, item_id: 'book', title: '小径', permissions: { play: true }, media_version_id: 'v1',
  availability: 'available', duration_ms: timeline.duration_ms }

class Output {
  ms = 0
  sources = []
  isPlaying = false
  isBuffered = false
  now() { return this.ms }
  formats() { return [{ container: 'mp3', codec: 'mp3' }] }
  async load(source, version, offset, speed, events) {
    this.events = events
    this.sources.push({ source, version, offset, speed })
    if (this.bad && source.kind === 'tracks') throw new DecodeError()
  }
  async play() { this.isPlaying = true }
  async pause() { this.isPlaying = false }
  async release() { this.isPlaying = false }
  async seek(offset) { this.local = offset }
  speed(rate) { this.rate = rate }
  buffered() { return this.isBuffered }
  tick(localMs, elapsed) { this.ms += elapsed; this.events.time(localMs) }
}

function target(pos, force = false, key = 'initial') {
  const track = clock.track(pos.book_ms)
  const kind = force ? 'manifests' : 'tracks'
  return { session, timeline, position: pos, target_id: key, state: 'ready', mode: force ? 'transcode' : 'direct',
    resources: [{ kind, track_id: pos.track_id, url: '/api/v1/media/v1/' + kind + '/' + pos.track_id,
      length_bytes: 100000, content_type: 'audio/mpeg', time_origin_ms: track.offset_ms }] }
}
function setup(options = {}) {
  const selected = []
  const submitted = []
  const { client, requests } = fixture((req, path) => {
    if (path === 'items/book') return response(book)
    if (path.endsWith('/skip-settings')) return response({}, 404)
    if (path === 'playback/sessions') {
      const pos = JSON.parse(req.body).start_position ?? clock.point(options.start ?? 0)
      return response({ ...target(pos), session: { ...session, start_position: pos } })
    }
    if (path.endsWith('/playback')) {
      const body = JSON.parse(req.body)
      selected.push(body)
      if (options.stale && body.if_target_id) return response({ code: 'PLAYBACK_TARGET_CHANGED' }, 409)
      return response(target(body.position, body.force_transcode, 'next'))
    }
    if (path.endsWith('/close')) return response({ ...session, state: 'closed' })
    if (path === 'sync/batches') {
      const { batch_id, branch_id, base_revision, events } = JSON.parse(req.body)
      submitted.push(...events)
      return response({ batch_id, branch_id, base_revision, durable: true, request_sha256: sha(req.body),
        outcome: 'applied', accepted_through_sequence: events.at(-1).sequence, next_base_revision: base_revision + 1,
        event_ids: events.map(e => e.event_id) })
    }
    throw new Error('unexpected ' + path)
  })
  const db = new MemoryStore()
  const journal = new Journal(client.owner, db, services)
  const sync = new SyncEngine(client, journal, 40)
  const api = new PlaybackApi(client, journal, db, services)
  const output = new Output()
  const player = new Player(api, sync, output, services, { name: '测试' })
  return { player, selected, output, requests, journal, sync, submitted }
}

test('native driver resumes at 75s, seeks across tracks and preserves pause', async () => {
  const { player, output, selected, sync, submitted } = setup({ start: 75000 })
  await player.open('book')
  assert.equal(player.snapshot.position, 75000)
  assert.equal(output.sources[0].offset, 15000)
  assert.ok(output.isPlaying)
  output.tick(17000, 2000)
  await player.pause()
  await player.seek(20000)
  assert.equal(selected[0].position.track_id, 'one')
  assert.equal(output.sources[1].offset, 20000)
  assert.equal(output.isPlaying, false)
  await player.play()
  player.setSpeed(2)
  output.tick(22000, 1000)
  await player.stop()
  await sync.flush()
  assert.equal(submitted.filter(e => e.action === 'listen').reduce((n, e) => n + e.listened_ms, 0), 3000)
  assert.equal(submitted.at(-1).action, 'stop')
})

for (const stale of [false, true]) test('auto-advance after fully buffered prefetch, stale=' + stale, async () => {
  const { player, output, selected, journal } = setup({ stale })
  await player.open('book')
  output.tick(50000, 50000)
  assert.equal(selected.length, 0)
  output.isBuffered = true
  output.tick(55000, 5000)
  assert.equal(selected[0].if_target_id, 'initial')
  assert.equal(selected[0].position.book_ms, 60000)
  assert.equal(player.snapshot.position, 55000)
  assert.equal(journal.recent('book').position.book_ms, 50000)
  const old = output.events
  output.ms += 5000
  old.completed()
  await player.settled()
  assert.equal(output.sources[1].source.track_id, 'two')
  assert.equal(selected.length, stale ? 2 : 1)
  old.completed()
  old.time(0)
  assert.equal(player.snapshot.position, 60000)
  assert.equal(player.snapshot.index, 0)
  assert.ok(player.snapshot.playing)
  output.tick(18000, 18000)
  assert.equal(player.snapshot.index, 1)
})

test('focus loss, unplug, manual pause, repeat interval and chapter timer', async () => {
  const { player, output } = setup({ start: 75000 })
  await player.open('book')
  output.events.interrupt('pause')
  await player.settled()
  assert.ok(!output.isPlaying)
  output.events.interrupt('resume')
  await player.settled()
  assert.ok(output.isPlaying)
  output.events.interrupt('pause')
  await player.pause()
  output.events.interrupt('resume')
  await player.settled()
  assert.ok(!output.isPlaying)
  await player.play()
  output.events.interrupt('disconnect')
  await player.settled()
  output.events.interrupt('resume')
  await player.settled()
  assert.ok(!output.isPlaying)
  await player.play()
  player.repeat(75000, 76000)
  output.tick(16000, 1000)
  await player.settled()
  assert.equal(output.local, 15000)
  player.repeat()
  player.sleep(0, 1)
  output.tick(17000, 2000)
  await player.settled()
  assert.equal(player.snapshot.timerEnd, 0)
  assert.ok(!output.isPlaying)
})

test('decode error retries the same point with force_transcode on capable sites', async () => {
  const { player, output, selected } = setup()
  output.bad = true
  await player.open('book')
  assert.equal(selected.length, 1)
  assert.equal(selected[0].force_transcode, true)
  assert.equal(player.snapshot.mode, 'transcode')
  assert.ok(output.isPlaying)
})

test('sentence practice plays three passes then continues; sleep takes priority', async () => {
  const {player,output}=setup()
  await player.open('book')
  await player.seek(5000)
  player.repeat(5000,7000,3)
  for(let i=1;i<=3;i++){
    assert.equal(player.snapshot.repeatPass,i)
    output.tick(7000,2000)
    await player.settled()
    assert.equal(player.snapshot.position,i<3?5000:7000)
  }
  assert.equal(player.snapshot.repeatB,-1)
  assert.ok(player.snapshot.playing)
  player.repeat(72000,77000,3)
  await player.seek(72000)
  player.sleep(0,1)
  output.tick(17000,5000)
  await player.settled()
  assert.ok(!player.snapshot.playing)
  assert.equal(player.snapshot.position,77000)
})

test('a second open preempts a stalled book read and cannot leak the old response', {timeout: 2000}, async () => {
  const { player, output } = setup()
  let entered, finish
  const started = new Promise(r => { entered = r })
  const stall = new Promise(r => { finish = r })
  const send = player.api.client.transport.send.bind(player.api.client.transport)
  player.api.client.transport.send = req => {
    if (req.url.endsWith('/items/slow')) { entered(); return stall }
    return send(req)
  }
  const first = player.open('slow')
  await started
  await player.open('book', 75000)
  finish(response({...book, item_id:'slow'}))
  await first
  assert.equal(player.snapshot.book.item_id, 'book')
  assert.equal(player.snapshot.position, 75000)
  assert.equal(output.sources.length, 1)
})

test('stop never waits out a full preparing interval and closes the original session', {timeout: 2000}, async () => {
  const {player, output, journal}=setup()
  const create = player.api.create.bind(player.api)
  player.api.create = async (...args) => ({...await create(...args),state:'preparing',retry_after_seconds:120})
  let entered
  const waiting = new Promise(r=>{entered=r})
  player.api.system = {...services, wait:() => { entered(); return new Promise(()=>{}) }}
  const opening=player.open('book')
  await waiting
  await player.stop()
  await opening
  assert.equal(player.snapshot.book, undefined)
  assert.equal(output.sources.length, 0)
  assert.equal(journal.branches()[0].closed,true)
})

test('a paused buffering stream stays silent when the buffer fills',async()=>{
  const {player,output}=setup()
  await player.open('book')
  output.tick(1000,1000)
  output.events.buffering(true)
  await player.pause()
  output.tick(6000,2000)
  output.events.buffering(false)
  await player.settled()
  assert.equal(player.snapshot.position,1000)
  assert.equal(output.isPlaying,false)
  assert.equal(player.snapshot.loading,false)
})

test('a wall timer expiring exactly at EOF does not automatically start the next queue item',async()=>{
  const {player,output}=setup({start:150000})
  await player.playQueue([{itemId:'book'},{itemId:'book'}])
  player.sleep(1)
  const original=Date.now
  try {
    const until=player.snapshot.timerAt
    Date.now=()=>until
    output.events.completed()
    await player.settled()
  } finally { Date.now=original }
  assert.equal(output.sources.length,1)
  assert.equal(player.snapshot.playing,false)
  assert.equal(player.snapshot.timerAt,0)
  assert.equal(player.snapshot.message,'已听完')
})

function skipping(ctx, intro = 4, outro = 5) {
  const rule = { item_id: 'book', intro_seconds: intro, outro_seconds: outro, revision: 3 }
  const client = ctx.player.api.client
  const get = client.get.bind(client)
  client.get = (path, signal) => path.endsWith('/skip-settings') ? Promise.resolve(rule) : get(path, signal)
  return ctx
}

test('coalesces rapid seeks across tracks, including relative jumps, without resuming a paused book', async () => {
  const {player, output} = setup()
  await player.open('book', 0, false)
  let ready, unblock
  const entered = new Promise(resolve => { ready = resolve })
  output.seek = () => new Promise(resolve => { unblock = resolve; ready() })
  const first = player.seek(25000)
  await entered
  const pending = [player.seek(38000), player.seek(50000), player.jump(true), player.jump(true)]
  unblock()
  await Promise.all([...pending, first])
  assert.equal(output.sources.length, 2)
  assert.equal(output.sources[1].offset, 20000)
  assert.equal(player.snapshot.position, 80000)
  assert.equal(player.snapshot.playing, false)
})

test('pause cancels a long prepare, saves the exact point and allows retry', {timeout: 2000}, async () => {
  const { player, output, sync } = setup({start: 93000})
  const create = player.api.create.bind(player.api)
  player.api.create = async (...args) => ({...await create(...args), state:'preparing', retry_after_seconds:120})
  let ready
  const entered = new Promise(resolve => { ready = resolve })
  player.api.system = {...services, wait: () => { ready(); return new Promise(()=>{}) }}
  const opening = player.open('book')
  await entered
  await player.pause()
  await opening
  await sync.flush()
  assert.equal(output.sources.length, 0)
  assert.equal(player.snapshot.loading, false)
  assert.equal(player.snapshot.position, 93000)
  player.api.create = create
  await player.play()
  assert.equal(player.snapshot.position, 93000)
  assert.equal(output.isPlaying, true)
})

test('rewind at resume applies on cold open and after thirty seconds, never after manual seeking', async () => {
  const {player, output} = setup({start: 100000})
  player.rewindSeconds = 5
  await player.open('book')
  assert.equal(player.snapshot.position, 95000)
  await player.pause()
  output.ms += 29999
  await player.play()
  assert.equal(player.snapshot.position, 95000)
  await player.pause()
  output.ms += 30000
  await player.play()
  assert.equal(player.snapshot.position, 90000)
  await player.pause()
  output.ms += 40000
  await player.seek(120000)
  await player.play()
  assert.equal(player.snapshot.position, 120000)
  await player.open('book', 37000)
  assert.equal(player.snapshot.position, 37000)
})

test('auto intro is limited to chapter starts and never overrides a bookmark or mid-intro resume', async () => {
  const {player, output} = skipping(setup())
  await player.open('book')
  assert.equal(player.snapshot.position, 4000)
  assert.equal(output.sources[0].offset, 4000)
  await player.open('book', 0)
  assert.equal(player.snapshot.position, 0)
  await player.open('book', 77000)
  assert.equal(player.snapshot.position, 77000)
  const mid = skipping(setup({start: 2300}))
  await mid.player.open('book')
  assert.equal(mid.player.snapshot.position, 2300)
})

test('skips outro and following intro, manual seek inside an outro is respected', async () => {
  const {player, output} = skipping(setup({start: 71500}))
  await player.open('book')
  output.tick(12200, 700)
  await player.settled()
  assert.equal(player.snapshot.position, 81000)
  await player.seek(74000)
  output.tick(14500, 500)
  await player.settled()
  assert.equal(player.snapshot.position, 74500)
  output.tick(17100, 2600)
  await player.settled()
  assert.equal(player.snapshot.position, 81000)
})

test('an outro crossing a track boundary respects chapter timer and records only decoded listening time', async () => {
  const {player, output, sync, submitted} = skipping(setup({start: 49000}), 4, 27)
  await player.open('book')
  player.sleep(0, 1)
  output.tick(50200, 1200)
  await player.settled()
  await sync.flush()
  assert.equal(output.isPlaying, false)
  assert.equal(player.snapshot.position, 77000)
  assert.equal(player.snapshot.timerEnd, 0)
  assert.equal(output.sources.length, 1)
  assert.ok(submitted.some(e => e.action === 'seek' && e.position.book_ms === 77000))
  assert.deepEqual(submitted.filter(e => e.action === 'listen').map(e => e.listened_ms), [1200])
})

test('skipping the last outro finishes the book once, late EOF events are ignored', async () => {
  const {player, output, sync, submitted} = skipping(setup({start: 153000}))
  let finished = 0
  player.onFinished = () => finished++
  await player.open('book')
  output.tick(95100, 2100)
  output.events.completed()
  await player.settled()
  await sync.flush()
  assert.equal(player.snapshot.position, timeline.duration_ms)
  assert.equal(output.isPlaying, false)
  assert.equal(finished, 1)
  assert.deepEqual(submitted.filter(e => e.action === 'listen').map(e => e.listened_ms), [2100])
})

test('sleep fade follows playback speed and wall-clock extension adds exact minutes', async () => {
  const {player, output} = setup({start: 63000})
  output.gain = gain => { output.scale = gain }
  await player.open('book')
  player.fadeSeconds = 10
  player.setSpeed(2)
  player.sleep(0, 1)
  assert.equal(output.scale, 0.7)
  output.tick(7000, 2000)
  assert.equal(output.scale, 0.5)
  player.extendTimer(0)
  assert.equal(player.snapshot.timerEnd, timeline.duration_ms)
  assert.equal(output.scale, 1)
  player.sleep(5)
  const until = player.snapshot.timerAt
  player.extendTimer(10)
  assert.equal(player.snapshot.timerAt, until + 600000)
  const original = Date.now
  try {
    Date.now = () => until + 596000
    player.pulse()
    assert.equal(output.scale, 0.4)
    Date.now = () => until + 600001
    player.pulse()
    await player.settled()
    assert.equal(output.scale, 1)
    assert.equal(output.isPlaying, false)
  } finally { Date.now = original }
})

test('finish-current-chapter timer spans a track boundary and prevents further playback', async () => {
  const {player, output} = setup({start: 52000})
  await player.open('book')
  player.finishTimerChapter = true
  player.sleep(1)
  const until = player.snapshot.timerAt
  const original = Date.now
  try {
    Date.now = () => until
    output.events.completed()
    await player.settled()
    assert.equal(player.snapshot.timerAt, 0)
    assert.equal(player.snapshot.timerEnd, 77000)
    assert.equal(output.isPlaying, true)
    output.tick(17400, 17400)
    await player.settled()
    assert.equal(output.isPlaying, false)
    assert.equal(player.snapshot.position, 77000)
  } finally { Date.now = original }
})

test('manual seek does not wait on a preparing speculative track', {timeout: 2000}, async()=>{
  const {player, output, selected} = setup()
  const select = player.api.select.bind(player.api)
  player.api.select = async (...args) => {
    const result = await select(...args)
    return args[2] ? {...result,state:'preparing',retry_after_seconds:120} : result
  }
  let entered
  const waiting = new Promise(resolve=>{ entered = resolve })
  player.api.system = {...services,wait:()=>{entered();return new Promise(()=>{})}}
  await player.open('book')
  output.isBuffered = true
  output.tick(54000,54000)
  await waiting
  await player.seek(153000)
  assert.equal(player.snapshot.position,153000)
  assert.equal(output.sources[1].offset,93000)
  assert.equal(selected.at(-1).if_target_id,undefined)
})

test('processing on/off and native seek preserve the same media resource, session and requested speed', async()=>{
  const {player, output, selected, requests} = setup({start:87000})
  let enhanced = false
  output.needsReload = rate => rate === 1.15 && !enhanced
  output.nativeSeek = () => !enhanced
  const load = output.load.bind(output)
  output.load = async (...args) => { await load(...args); enhanced = args[3] === 1.15; output.actualRate = args[3] }
  await player.open('book')
  player.setSpeed(1.15)
  await player.settled()
  assert.ok(enhanced)
  assert.equal(player.snapshot.speed,1.15)
  assert.equal(player.snapshot.position,87000)
  assert.equal(output.sources.at(-1).offset,27000)
  await player.seek(111000)
  assert.equal(output.sources.at(-1).offset,51000)
  assert.equal(output.isPlaying,true)
  assert.equal(requests.filter(r=>r.url.endsWith('/playback/sessions')).length,1)
  assert.equal(selected.length,0)
})

test('a custom audio startup failure switches to basic playback at the original offset', async()=>{
  const {ProcessingError} = require('../.cache/tests/Player')
  const {player, output, selected} = setup({start:76000})
  let enhanced = false, tried = false
  const load = output.load.bind(output)
  output.needsReload = rate => rate === 1.15 && !enhanced && !tried
  output.load = async (...args) => {
    await load(...args)
    enhanced = args[3] === 1.15 && !tried
    output.actualRate = tried ? 1.25 : args[3]
    output.soundIssue = tried ? '原声' : ''
  }
  output.play = async () => {
    if (enhanced) { tried = true; throw new ProcessingError() }
    output.isPlaying = true
  }
  await player.open('book')
  player.setSpeed(1.15)
  await player.settled()
  assert.equal(output.isPlaying,true)
  assert.equal(output.sources.length,3)
  assert.equal(player.snapshot.speed,1.25)
  assert.equal(player.snapshot.soundIssue,'原声')
  assert.equal(player.snapshot.position,76000)
  assert.equal(selected.length,0)
})

test('per-title speed loads before playback, and unsupported custom intervals are ignored',async()=>{
  const {player,output} = setup()
  player.speedFor = item => item==='book' ? 1.35 : 0.8
  await player.open('book')
  assert.equal(output.sources[0].speed,1.35)
  for(const value of [1.137,1.001,NaN,-1,5]) player.setSpeed(value)
  assert.equal(player.snapshot.speed,1.35)
  for(let n=10;n<=60;++n){
    player.setSpeed(n/20)
    assert.equal(output.rate,n/20)
  }
})

test('a link or bookmark cannot resume against a different media version', async()=>{
  const {player, output, requests} = setup()
  await player.open('book', 78000, true, undefined, 'outdated')
  assert.match(player.snapshot.error, /音频版本/)
  assert.equal(output.sources.length,0)
  assert.ok(!requests.some(req => req.url.endsWith('/playback/sessions')))
})

const lineup = [
  {itemId:'book',track:'one',version:'v1',title:'上篇',album:'小径'},
  {itemId:'book',track:'two',version:'v1',title:'下篇',album:'小径'},
  {itemId:'book',version:'v1',title:'小径'}
]

test('selected audio follows the original queue, even when chapters cross track boundaries', async()=>{
  const {player,output}=setup()
  await player.playQueue(lineup,1,'夜读')
  assert.equal(player.snapshot.position,60000)
  assert.equal(player.snapshot.chapter.title,'下篇')
  assert.equal(player.snapshot.chapter.start_ms,60000)
  assert.equal(player.snapshot.queueTitle,'夜读')
  assert.equal(player.snapshot.queueIndex,1)
  await player.jump(false)
  assert.equal(player.snapshot.position,60000)
  output.tick(19000,19000)
  assert.equal(player.snapshot.chapter.title,'下篇')
  await player.chapter(false)
  assert.equal(player.snapshot.queueIndex,0)
  await player.chapter(true)
  assert.equal(player.snapshot.queueIndex,1)
  await player.pause()
  await player.switchSource('online')
  assert.equal(player.snapshot.queueSize,3)
  assert.equal(player.snapshot.playing,false)
  assert.equal(player.snapshot.position,60000)
  await player.play()
  await player.chapter(true)
  assert.equal(player.snapshot.queueIndex,2)
  assert.equal(player.snapshot.singleTrack,false)
})

test('queue timer counts entries, extends by a single track and stops before opening the third', async()=>{
  const {player,output}=setup()
  await player.playQueue(lineup)
  player.sleep(0,1)
  assert.equal(player.snapshot.timerEnd,60000)
  player.extendTimer(0)
  assert.equal(player.snapshot.timerEnd,0)
  assert.equal(player.snapshot.timerItems,2)
  output.events.completed()
  await player.settled()
  assert.equal(player.snapshot.queueIndex,1)
  assert.equal(player.snapshot.timerItems,1)
  assert.equal(player.snapshot.timerEnd,timeline.duration_ms)
  output.events.completed()
  await player.settled()
  assert.equal(output.sources.length,2)
  assert.equal(player.snapshot.timerItems,0)
  assert.equal(player.snapshot.playing,false)
  await player.play()
  assert.equal(player.snapshot.queueIndex,2)
  assert.equal(player.snapshot.playing,true)
})

test('a selected track uses its own intro/outro, without marking a partially heard book complete', async()=>{
  const {player,output}=skipping(setup())
  let done=0
  player.onFinished=()=>done++
  await player.playQueue(lineup)
  assert.equal(player.snapshot.position,4000)
  output.tick(55010,51010)
  await player.settled()
  assert.equal(player.snapshot.queueIndex,1)
  assert.equal(player.snapshot.position,64000)
  assert.equal(output.sources.at(-1).offset,4000)
  assert.equal(done,0)
  player.automatic=false
  output.events.completed()
  await player.settled()
  assert.equal(output.isPlaying,false)
  assert.equal(done,0)
})

test('five-minute idle retirement releases the decoder and refreshes confirmed progress without writing a stale stop', async()=>{
  const {player,output,sync,submitted} = setup()
  const get = player.api.client.get.bind(player.api.client)
  let attempts=0
  player.api.client.get=(path,signal)=>{
    if(path==='items/book/progress') { ++attempts; return Promise.resolve({position:clock.point(93000),revision:22}) }
    return get(path,signal)
  }
  await player.open('book')
  output.tick(12000,12000)
  await player.pause()
  await sync.flush()
  const before = submitted.length
  output.ms+=299999
  player.pulse()
  assert.ok(player.active)
  output.ms++
  player.pulse()
  await player.settled()
  await sync.flush()
  await new Promise(resolve=>setImmediate(resolve))
  assert.equal(player.active,undefined)
  assert.equal(attempts,1)
  assert.equal(player.snapshot.playing,false)
  assert.equal(player.snapshot.position,93000)
  assert.equal(player.clock.chapter(93000).title,'潮汐')
  assert.equal(submitted.length,before)
})

test('explicit paused seeking remains pinned when the stream expires', async()=>{
  const {player,output,sync,requests}=setup()
  await player.open('book')
  await player.pause()
  await player.seek(8000)
  output.ms+=300000
  player.pulse()
  await player.settled()
  await sync.flush()
  assert.equal(player.active,undefined)
  assert.ok(!requests.some(req=>req.url.endsWith('/progress')))
  await player.play()
  assert.equal(player.snapshot.position,8000)
  assert.equal(output.isPlaying,true)
})

test('opening a paused player without listening or seeking submits no progress', async()=>{
  const {player,sync,submitted}=setup()
  await player.open('book',undefined,false)
  await player.stop()
  await sync.flush()
  assert.equal(submitted.length,0)
})

test('only a completed timer remembers its start and exact stop, and opting out clears a pending start', async()=>{
  const {player,output}=setup()
  const ends=[]
  player.onBedtime=record=>ends.push(record)
  await player.open('book',73000)
  player.sleep(0,1)
  player.sleep(0)
  assert.deepEqual(ends,[])
  player.sleep(0,1)
  output.tick(17500,4500)
  await player.settled()
  assert.equal(ends.length,1)
  assert.equal(ends[0].item,'book')
  assert.equal(ends[0].from,73000)
  assert.equal(ends[0].until,77000)
  await player.open('book',73000)
  player.sleep(0,1)
  player.rememberBedtime(false)
  output.tick(17500,4500)
  await player.settled()
  assert.equal(ends.length,1)
})

test('starting a loop clears a chapter timer, a manual seek beyond it also cancels the timer',async()=>{
  const {player}=setup()
  await player.open('book',5000)
  player.sleep(0,1)
  player.repeat(5000,8000,2)
  assert.equal(player.snapshot.timerEnd,0)
  player.sleep(0,1)
  assert.equal(player.snapshot.repeatA,-1)
  await player.seek(88000)
  assert.equal(player.snapshot.timerEnd,0)
  assert.ok(player.snapshot.playing)
})

test('idle retirement and retry preserve an active loop, including completed passes', async () => {
  const { player, output } = setup()
  await player.open('book', 5000)
  player.repeat(5000, 8000, 3)
  output.tick(8000, 3000)
  await player.settled()
  assert.equal(player.snapshot.repeatPass, 2)
  output.tick(6100, 1100)
  await player.pause()
  output.ms += 300000
  player.pulse()
  await player.settled()
  assert.equal(player.active, undefined)
  await player.play()
  assert.equal(player.snapshot.position, 6100)
  assert.equal(player.snapshot.repeatA, 5000)
  assert.equal(player.snapshot.repeatB, 8000)
  assert.equal(player.snapshot.repeatPass, 2)
  assert.equal(player.snapshot.repeatCount, 3)
  output.tick(8050, 1950)
  await player.settled()
  assert.equal(player.snapshot.position, 5000)
  assert.equal(player.snapshot.repeatPass, 3)
  await player.open('book', 99000)
  assert.equal(player.snapshot.repeatA, -1)
})

test('a reconnected session still stops at the chosen chapter and keeps the bedtime start', async () => {
  const { player, output } = setup()
  const saved = []
  player.onBedtime = point => saved.push(point)
  await player.open('book', 68000)
  player.sleep(0, 1)
  output.tick(12800, 4800)
  await player.switchSource('online')
  assert.equal(player.snapshot.timerEnd, 77000)
  assert.equal(player.snapshot.position, 72800)
  await player.pause()
  output.ms += 300000
  player.pulse()
  await player.settled()
  await player.play()
  assert.equal(player.snapshot.timerEnd, 77000)
  output.tick(17300, 4500)
  await player.settled()
  assert.equal(output.isPlaying, false)
  assert.equal(saved.length, 1)
  assert.equal(saved[0].from, 68000)
  assert.equal(saved[0].until, 77000)
})

test('chapter taps and transport controls apply the intro, while a bookmark remains exact', async () => {
  const {player}=skipping(setup())
  await player.open('book', 0, true, undefined, 'v1', true)
  assert.equal(player.snapshot.position,4000)
  await player.chapter(true)
  assert.equal(player.snapshot.position,81000)
  await player.seek(77000)
  assert.equal(player.snapshot.position,77000)
  await player.seekChapter(0)
  assert.equal(player.snapshot.position,4000)
})

test('favorite transitions recheck membership, respect exact picks and never play past a removed timer target', async () => {
  const {player,output} = setup()
  const entries = lineup.slice(0,2).map(row => ({...row, favorite:true}))
  const get = player.api.client.get.bind(player.api.client)
  let saved = ['two'], calls = 0
  player.api.client.get = async (path,signal) => {
    if (path !== 'me/track-favorites/book') return get(path,signal)
    calls++
    return {media_version_id:'v1', track_ids:saved}
  }
  await player.playQueue(entries,0,'连播',true)
  assert.match(player.snapshot.error,/已移除/)
  assert.equal(output.sources.length,0)
  await player.playQueue(entries)
  assert.equal(player.snapshot.queueIndex,1)
  assert.equal(calls,2)
  await player.selectQueue(0,true)
  assert.match(player.snapshot.error,/已移除/)
  assert.equal(player.snapshot.book,undefined)
  assert.equal(player.clock,undefined)
  assert.equal(output.sources.length,1)
  saved = ['one','two']
  await player.playQueue(entries)
  player.sleep(0,2)
  saved = ['one']
  output.events.completed()
  await player.settled()
  assert.equal(player.snapshot.message,'已听完')
  assert.equal(player.snapshot.timerItems,0)
  assert.equal(output.sources.length,2)
  assert.equal(calls,5)
})

test('selected collection follows edits at the original end without falling through to an entire album', async () => {
  const {collectionOrder} = require('../.cache/tests/PlayOrder')
  const {player,output} = setup()
  const get = player.api.client.get.bind(player.api.client)
  const items = timeline.tracks.map(track => ({item_id:'book', title:'小径', media_version_id:'v1', track}))
  const list = {collection_id:'list', name:'晚风', revision:1, items:items.slice(0,1)}
  player.api.client.get = async (path,signal) => path.startsWith('me/collections?') ? {items:[list]} : get(path,signal)
  await player.playQueue(collectionOrder(list.items, 'list', false))
  assert.equal(player.snapshot.queueSize,1)
  list.items = items
  output.events.completed()
  await player.settled()
  assert.equal(player.snapshot.queueIndex,1)
  assert.equal(player.snapshot.chapter.chapter_id,'two')
  assert.equal(player.snapshot.singleTrack,true)
  output.events.completed()
  await player.settled()
  assert.equal(player.snapshot.message,'已听完')
  assert.equal(output.sources.length,2)
})

test('retrying with a different source preserves a picked point before the first session opens', async () => {
  const { player, output } = setup()
  const create = player.api.create.bind(player.api)
  player.api.create = async () => { throw new Error('原音暂不可用') }
  await player.open('book', 73000, true, 'online', 'v1')
  assert.match(player.snapshot.error, /原音/)
  assert.equal(player.requestedItem, 'book')
  assert.equal(player.snapshot.chapter, undefined)
  player.api.create = create
  player.preference = 'hls'
  await player.switchSource('online')
  assert.equal(player.snapshot.position, 73000)
  assert.equal(output.sources[0].offset, 13000)
  await player.stop()
  assert.equal(player.requestedItem, '')
})
