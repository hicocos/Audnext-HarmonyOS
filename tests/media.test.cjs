const test = require('node:test')
const assert = require('node:assert/strict')
const { PlaybackApi, mediaWindow, canPrefetch, selection } = require('../.cache/tests/Playback')
const { BookClock } = require('../.cache/tests/Timeline')
const { Journal } = require('../.cache/tests/Sync')
const { NetworkError } = require('../.cache/tests/Site')
const { rewriteManifest, readRequest, byteRange, validateChunk, MediaStream } = require('../.cache/tests/Media')
const { session, timeline, point, response, fixture, MemoryStore, services } = require('./fixtures.cjs')
const clock = new BookClock(timeline)
const source = { kind: 'tracks', track_id: 'one', resource_id: 'one', url: '/api/v1/media/v1/tracks/one',
  length_bytes: 640000, etag: '"audio-v1"', content_type: 'audio/mpeg', time_origin_ms: 0 }
const target = { session, timeline, position: point, target_id: 'original', state: 'ready', mode: 'direct', resources: [source] }
const book = { timeline, item_id: 'book', title: '小径', permissions: { play: true }, media_version_id: 'v1', availability: 'available' }
function api(send) {
  const { client, requests } = fixture(send)
  const db = new MemoryStore()
  const journal = new Journal(client.owner, db, services)
  return { player: new PlaybackApi(client, journal, db, services), requests, db, client, journal }
}
test('session retries preserve key and body, default resume omits start_position', async () => {
  const { player, requests, journal } = api(() => {
    if (requests.length === 1) throw new NetworkError()
    return response(target)
  })
  await player.create(book, {}, [{ container: 'mp3', codec: 'mp3' }])
  assert.deepEqual(requests[0], requests[1])
  assert.ok(requests[0].headers['Idempotency-Key'])
  assert.equal(JSON.parse(requests[0].body).start_position, undefined)
  assert.equal(journal.branches().length, 1)
  await player.close(session)
  assert.equal(journal.branches()[0].closed, true)
})
test('preparing targets poll by original id, a suspended session renews without changing selection key', async () => {
  const { player, requests } = api((req, path) => {
    if (requests.length === 1) return response({ code: 'SESSION_SUSPENDED' }, 409)
    if (path.endsWith('/renew')) return response(session)
    if (req.method === 'POST') return response({ ...target, state: 'preparing', retry_after_seconds: 1 })
    assert.equal(path, 'playback/sessions/session1/playback?target_id=original')
    return response(target)
  })
  const first = await player.select(session, point)
  const loaded = await player.ready(first, () => true, () => {})
  assert.deepEqual(requests[0], requests[2])
  assert.notEqual(requests[0].headers['Idempotency-Key'], requests[1].headers['Idempotency-Key'])
  assert.equal(loaded.state, 'ready')
})
test('stale or mismatched targets and shifted windows cannot be played', async () => {
  const { player } = api(() => response({ ...target, target_id: 'different' }))
  await assert.rejects(player.ready({ ...target, state: 'preparing' }, () => true, () => {}), /变化/)
  assert.throws(() => mediaWindow({ ...target, resources: [{ ...source, window_end_ms: 64000 }] }, point))
  assert.throws(() => mediaWindow({ ...target, resources: [{ ...source, url: '//other.example/' }] }, point))
  assert.throws(() => mediaWindow(target, clock.point(1000), true))
  assert.equal(mediaWindow(target, clock.point(7000)).offset, 7000)
})
test('prefetch requires a complete buffer and capability, older servers get position alone', () => {
  const window = mediaWindow(target, point)
  assert.ok(canPrefetch(session, window, 51000, 1, 160000, true))
  assert.ok(!canPrefetch(session, window, 51000, 1, 160000, false))
  assert.ok(!canPrefetch(session, window, 1000, 1, 160000, true))
  const old = { ...session, track_selection: undefined }
  assert.ok(!canPrefetch(old, window, 51000, 1, 160000, true))
  assert.deepEqual(JSON.parse(selection(old, point, 'current', true)), { position: point })
  assert.deepEqual(JSON.parse(selection(session, point, 'current', true)), {
    position: point, if_target_id: 'current', force_transcode: true })
})

const playlist = [
  '#EXTM3U', '#EXT-X-VERSION:7', '#EXT-X-TARGETDURATION:5', '#EXT-X-MEDIA-SEQUENCE:0',
  '#EXT-X-PLAYLIST-TYPE:EVENT', '#EXT-X-START:TIME-OFFSET=0,PRECISE=YES',
  '#EXT-X-MAP:URI="/api/v1/media/v1/segments/init"', '#EXTINF:4.998000,',
  '/api/v1/media/v1/segments/data', '#EXT-X-ENDLIST'
].join('\n')
test('HLS allows only matching fMP4 segment URLs including MAP and refuses new URI tags', () => {
  const p = rewriteManifest(playlist, 'v1', 'http://127.0.0.1:40000/nonce/')
  assert.equal(p.urls.length, 2)
  assert.ok(p.final)
  assert.ok(p.text.includes('/nonce/0.mp4'))
  assert.ok(p.text.includes('/nonce/1.m4s'))
  assert.ok(!p.text.includes('/api/v1/'))
  for (const bad of [playlist.replace('"/api/', '"https://other.example/api/'),
    playlist.replace('/segments/data', '/tracks/one'), playlist.replace('\n/api/', '\n//other.example/api/'),
    playlist.replace('#EXT-X-VERSION:7', '#EXT-X-KEY:METHOD=AES-128,URI="https://other.example/"'),
    playlist.replace('segments/data', 'segments/..%2fdata'), playlist.replace('/v1/segments/init', '/v2/segments/init')]) {
    assert.throws(() => rewriteManifest(bad, 'v1', 'http://127.0.0.1:40000/nonce/'))
  }
})
test('loopback serves only an exact host, single ranges and full size checks', () => {
  const host = '127.0.0.1:49555'
  const head = 'GET /abc/audio.mp3 HTTP/1.1\r\nHost: ' + host + '\r\nRange: bytes=5-'
  assert.equal(readRequest(head, host).range, 'bytes=5-')
  assert.throws(() => readRequest(head, 'other.example'))
  assert.throws(() => readRequest(head + '\r\nRange: bytes=7-', host))
  assert.deepEqual(byteRange(10, 'bytes=-2'), { start: 8, end: 9 })
  assert.deepEqual(byteRange(10, 'bytes=2-99'), { start: 2, end: 9 })
  assert.equal(byteRange(10, 'bytes=10-'), undefined)
  const partial = response(new Uint8Array(2), 206, [], { 'content-range': 'bytes 8-9/10', etag: '"ok"' })
  const range = { start: 8, end: 9 }
  assert.equal(validateChunk(partial, range, 10, '"ok"').byteLength, 2)
  assert.throws(() => validateChunk(partial, range, 10, '"old"'))
  assert.throws(() => validateChunk(partial, range, 11))
  assert.throws(() => validateChunk({ ...partial, status: 200 }, range, 10))
})

const host = '127.0.0.1:45678'
const encode = text => new TextEncoder().encode(text).buffer
function sink() {
  const meta = []
  const bytes = []
  return { meta, bytes, active: () => true, async headers(...args) { meta.push(args) },
    async write(data) { bytes.push(Buffer.from(data)) } }
}
test('reading the protected HLS playlist, initialization and final audio marks it fully buffered', async () => {
  const { client, requests } = fixture((req, path) => {
    assert.equal(req.headers.Cookie, '__Secure-audiobook-access=access-a')
    assert.ok(path.startsWith('media/v1/'))
    return response(path.endsWith('list') ? new TextEncoder().encode(playlist) : new Uint8Array([7, 5, 6]))
  })
  const stream = new MediaStream({ kind: 'manifests', url: '/api/v1/media/v1/manifests/list' }, 'v1', client,
    host, 'opaque', encode)
  const result = sink()
  await stream.serve({ method: 'GET', path: stream.path }, result)
  assert.ok(result.bytes[0].toString().includes('http://' + host + '/opaque/0.mp4'))
  assert.equal(result.bytes[0].toString().includes('access-a'), false)
  await stream.serve({ method: 'GET', path: '/opaque/0.mp4' }, result)
  assert.equal(stream.complete(), false)
  await stream.serve({ method: 'GET', path: '/opaque/1.m4s' }, result)
  assert.equal(stream.complete(), true)
  stream.stop()
  await assert.rejects(stream.serve({ method: 'GET', path: '/opaque/1.m4s' }, result))
  assert.equal(requests.length, 3)
})
test('direct stream bounds memory, validates ETag and only marks continuous coverage complete', async () => {
  const { client, requests } = fixture(req => {
    const { start, end } = byteRange(source.length_bytes, req.headers.Range)
    return response(new Uint8Array(end - start + 1), 206, [],
      { 'content-range': 'bytes ' + start + '-' + end + '/' + source.length_bytes, etag: source.etag })
  })
  const stream = new MediaStream(source, 'v1', client, host, 'opaque', encode)
  const result = sink()
  await stream.serve({ method: 'HEAD', path: stream.path }, result)
  assert.equal(requests.length, 0)
  await stream.serve({ method: 'GET', path: stream.path, range: 'bytes=600000-' }, result)
  assert.equal(stream.complete(), false)
  await stream.serve({ method: 'GET', path: stream.path }, result)
  assert.equal(stream.complete(), true)
  assert.deepEqual(result.bytes.map(chunk => chunk.length), [40000, 524288, 115712])
  await assert.rejects(stream.serve({ method: 'GET', path: '/unknown/audio.mp3' }, result))
})

test('preloading validates the prefix and fMP4 setup without delivering or refetching them', async () => {
  const {client,requests} = fixture((req,path) => {
    if (path.endsWith('/one')) {
      assert.equal(req.headers.Range,'bytes=0-262143')
      return response(new Uint8Array(262144).fill(7),206,[],{'content-range':'bytes 0-262143/640000',etag:source.etag})
    }
    return response(path.endsWith('/list') ? new TextEncoder().encode(playlist) : new Uint8Array([4,5,6]))
  })
  const direct = new MediaStream(source,'v1',client,host,'start',encode)
  await direct.warm()
  direct.activate()
  const out = sink()
  await direct.serve({method:'GET',path:direct.path,range:'bytes=50-60'},out)
  assert.equal(out.bytes[0].length,11)
  assert.equal(out.bytes[0][0],7)
  assert.equal(direct.complete(),false)
  direct.stop()
  const stream = new MediaStream({kind:'manifests',url:'/api/v1/media/v1/manifests/list'},'v1',client,host,'next',encode)
  await stream.warm()
  stream.activate()
  assert.equal(stream.complete(),false)
  assert.equal(requests.length,4)
  for (const path of [stream.path,'/next/0.mp4','/next/1.m4s']) await stream.serve({method:'GET',path},sink())
  assert.equal(requests.length,4)
  assert.equal(stream.complete(),true)
  stream.stop()
})
