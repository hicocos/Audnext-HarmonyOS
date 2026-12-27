const arkts = require('./arkts.cjs')

// The production HarmonyOutput installs all event handlers and controls the
// source, rate and focus. The test AVPlayer supplies events on a virtual clock.
module.exports = function renderer(prepare = async () => {}, mixer) {
  let elapsed = 0
  const players = []
  class AVPlayer {
    state = 'idle'
    events = new Map()
    on(type, callback) { this.events.set(type, callback) }
    off(type) { this.events.delete(type) }
    emit(type, ...args) { this.events.get(type)?.(...args) }
    enter(state) { this.state=state; this.emit('stateChange',state) }
    set url(value) { this.source=value; setImmediate(()=>this.enter('initialized')) }
    set fdSrc(value) { this.source=value; setImmediate(()=>this.enter('initialized')) }
    async prepare() { await prepare(this.source); this.enter('prepared') }
    async play() { this.enter('playing') }
    async pause() { this.enter('paused') }
    async release() { this.enter('released') }
    setVolume(volume) { this.volume=volume }
    setSpeed(speed) { this.speed=speed }
    seek(offset) { this.offset=offset; setImmediate(()=>this.emit('seekDone',offset)) }
    tick(at, span) { elapsed+=span; this.emit('timeUpdate',at) }
  }
  const media = {
    async createAVPlayer() { const av=new AVPlayer(); players.push(av); return av },
    PlaybackSpeed: {SPEED_FORWARD_1_00_X:1,SPEED_FORWARD_1_25_X:1.25,SPEED_FORWARD_1_50_X:1.5},
    BufferingInfoType:{BUFFERING_START:1,BUFFERING_END:2},SeekMode:{SEEK_CLOSEST:0}
  }
  const audio = {
    getAudioManager: () => ({ getSessionManager: () => mixer }),
    AudioConcurrencyMode: {CONCURRENCY_MIX_WITH_OTHERS:1},
    StreamUsage:{STREAM_USAGE_AUDIOBOOK:7}, InterruptMode:{INDEPENDENT_MODE:1},
    AudioEffectMode:{EFFECT_DEFAULT:1,EFFECT_NONE:0},
    InterruptHint:{INTERRUPT_HINT_PAUSE:2, INTERRUPT_HINT_STOP:3, INTERRUPT_HINT_RESUME:1,
      INTERRUPT_HINT_DUCK:4, INTERRUPT_HINT_UNDUCK:5},
    AudioStreamDeviceChangeReason:{REASON_OLD_DEVICE_UNAVAILABLE:2}
  }
  const {HarmonyOutput}=arkts('platform/HarmonyOutput',{
    './NativeAudio': { NativeAudio:class { async start() { throw Error('unsupported') } close() {} } },
    '@kit.MediaKit':{media}, '@kit.AudioKit':{audio},
    '@kit.BasicServicesKit':{deviceInfo:{sdkApiVersion:18}, systemDateTime:{getUptime:()=>elapsed,TimeType:{STARTUP:0}}}
  })
  return {HarmonyOutput, players}
}
