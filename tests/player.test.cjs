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
