const test = require('node:test')
const assert = require('node:assert/strict')
const renderer = require('./renderer.cjs')

function setup(prepare, mixer) {
  const { HarmonyOutput,players }=renderer(prepare, mixer)
  const loop={open:async()=> 'http://127.0.0.1/device',stop(){}}
  const output=new HarmonyOutput({},loop,{})
  const received=[]
  const observer={
    interrupt: value=>received.push(['focus',value]), buffering:value=>received.push(['buffer',value]),
    time: ms=>received.push(['time',ms]), completed:()=>received.push(['end']), error:e=>received.push(['error',e])
  }
  const load=(rate=1)=>output.load({kind:'tracks'},'v',12000,rate,observer)
  return {output,players,received,load}
}

test('system playback starts at the requested offset and ignores callbacks from a replaced decoder',async()=>{
  const {output,players,received,load}=setup()
  await load(1.25)
  const first=players[0]
  assert.equal(first.offset,12000)
  assert.equal(first.speed,1.25)
  await output.play()
  first.tick(13250,1000)
  first.emit('bufferingUpdate',1,0)
  first.emit('bufferingUpdate',2,0)
  await load()
  first.tick(13500,1000)
  first.emit('audioInterrupt',{hintType:2})
  first.emit('error',new Error('old'))
  first.enter('completed')
  assert.deepEqual(received,[['time',13250],['buffer',true],['buffer',false]])
  assert.equal(first.state,'completed')
  await output.release()
  assert.equal(players[1].state,'released')
})

test('loss of the output device mutes immediately, and explicit play restores the chosen volume',async()=>{
  const {output,players,received,load}=setup()
  output.sound(80,false,'original',false)
  await load()
  const av=players[0]
  await output.play()
  output.gain(0.5)
  assert.equal(av.volume,0.4)
  av.emit('audioInterrupt',{hintType:4})
  assert.ok(Math.abs(av.volume-.08)<1e-6)
  av.emit('audioOutputDeviceChangeWithInfo',{changeReason:2})
  assert.deepEqual(received.at(-1),['focus','disconnect'])
  assert.equal(av.volume,0)
  av.emit('audioInterrupt',{hintType:5})
  assert.equal(av.volume,0)
  await output.pause()
  await output.play()
  assert.equal(av.volume,0.4)
  await output.release()
})

test('an unavailable native processing path falls back to a usable system speed and reports the change',async()=>{
  const {output,players,load}=setup()
  output.sound(100,false,'clear',true)
  await load(1.35)
  assert.equal(output.actualRate,1.25)
  assert.match(output.soundIssue,/原声 1.25/)
  assert.equal(players[0].offset,12000)
  await output.play()
  assert.equal(players[0].state,'playing')
  await output.release()
})

test('mixing is opt-in, keeps focus callbacks enabled and never outlives pause or release', async () => {
  let enabled = false
  const requests = []
  const mixer = {
    isAudioSessionActivated:()=>enabled,
    async activateAudioSession(strategy) {requests.push(strategy.concurrencyMode);enabled=true},
    async deactivateAudioSession() {requests.push(0);enabled=false}
  }
  const {output,players,received,load}=setup(undefined,mixer)
  await load()
  await output.play()
  assert.deepEqual(requests,[])
  output.mixAudio(true)
  await output.policy
  assert.deepEqual(requests,[1])
  players[0].emit('audioInterrupt',{hintType:2})
  assert.deepEqual(received.at(-1), ['focus','pause'])
  await output.pause()
  assert.ok(!enabled)
  await output.play()
  await output.release()
  assert.deepEqual(requests,[1,0,1,0])
})

test('refused audio mixing warns and leaves standard playback available', async () => {
  const mixer={async activateAudioSession(){throw Error('unavailable')}}
  const {output,players,load}=setup(undefined,mixer)
  const warnings=[]
  output.onNotice=s=>warnings.push(s)
  output.mixAudio(true)
  await load()
  await output.play()
  assert.equal(players[0].state,'playing')
  assert.match(warnings[0], /默认方式播放/)
  await output.release()
})
