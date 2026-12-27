const test = require('node:test')
const assert = require('node:assert/strict')
const { bindingCode, originOf, mediaPath, credentials } = require('../.cache/tests/Site')
const { BookClock, clock, percent } = require('../.cache/tests/Timeline')
const { ensurePlayable } = require('../.cache/tests/Models')
const { origin, timeline, cookies, response, fixture, loginBody } = require('./fixtures.cjs')

test('a 75 s seek lands 15 s into track 2, still in chapter 1', () => {
  const t = new BookClock(timeline)
  assert.deepEqual(t.point(75000), { track_id: 'two', track_ms: 15000, book_ms: 75000, media_version_id: 'v1' })
  assert.equal(t.chapter(75000).chapter_id, '1')
  assert.equal(t.point(60000).track_ms, 0)
  assert.equal(t.point(-4).book_ms, 0)
  assert.equal(t.point(160001).track_ms, 100000)
  assert.equal(t.index(160000), 1)
  assert.equal(t.seekWithin(0, 1), 76999)
  assert.equal(t.next(100), 77000)
  assert.equal(t.previous(80000), 0)
  assert.equal(t.endAfter(70000, 2), 160000)
  assert.equal(clock(360005000), '100:00:05')
  assert.equal(percent(159999, 160000), '>99.99%')
  assert.equal(percent(1, 160000), '<0.01%')
})

test('chapter overlaps, gaps, no chapters and broken offsets', () => {
  const t = new BookClock({ ...timeline, chapters: [
    { start_ms: 100, end_ms: 90000 }, { start_ms: 500, end_ms: 50000 }, { start_ms: 92000, end_ms: 160000 }
  ] })
  assert.equal(t.index(0), -1)
  assert.equal(t.index(501), 0)
  assert.equal(t.index(89999), 0)
  assert.equal(t.index(90000), -1)
  assert.equal(t.endAfter(90000, 1), 160000)
  assert.equal(new BookClock({ ...timeline, chapters: [] }).chapter(70000).chapter_id, 'two')
  for (const field of [{ duration_ms: 1 }, { tracks: [] }, { tracks: [...timeline.tracks].reverse() },
    { chapters: [{ start_ms: 5, end_ms: 4 }] }]) assert.throws(() => new BookClock({ ...timeline, ...field }))
})

test('a library card or an absent permission cannot authorize playback', () => {
  const book = { title: '小径', item_id: 'book', media_version_id: 'v1', availability: 'available', timeline }
  assert.throws(() => ensurePlayable(book, {}), /权限/)
  book.permissions = { play: true }
  assert.throws(() => ensurePlayable(book, { web_playback: false }), /未开放/)
  assert.throws(() => ensurePlayable({ ...book, availability: 'processing' }, {}), /处理中/)
  assert.throws(() => ensurePlayable({ ...book, media_version_id: 'v2' }, {}), /版本/)
  assert.equal(ensurePlayable(book, { web_playback: true }), timeline)
})

test('HTTPS origin normalization, QR restrictions and same-origin media', () => {
  assert.equal(originOf('  Books.Example:443/  '), origin)
  assert.equal(originOf('https://[fd12::20]:8443'), 'https://[fd12::20]:8443')
  for (const value of ['http://books.example', '//host', 'https://user@host', 'host#fragment',
    'host/api', 'host?x', 'host\\x', 'host:65536', '127.1', '0x7f.0.0.1', 'a..b', '[::::]']) {
    assert.throws(() => originOf(value), value)
  }
  assert.throws(() => originOf('books.example', true))
  assert.equal(originOf(origin + '/', true), origin)
  assert.equal(mediaPath('/api/v1/media/v1/tracks/t1', 'v1', 'tracks'), 'media/v1/tracks/t1')
  for (const path of ['//other.example/a', 'https://other.example/', '/api/v1/../secret',
    '/api/v1/media/v1/tracks/a%2F..', '/api/v1/media/v1/tracks/1?host=evil', '/api/v1/auth/refresh',
    '/api/v1/media/v2/tracks/t1', '/api/v1/media/v1/segments/t1']) {
    assert.throws(() => mediaPath(path, 'v1', 'tracks'))
  }
})

test('only exact host-only secure cookies and web transport are accepted', () => {
  const body = loginBody()
  assert.equal(credentials(origin, body, [cookies().join(', ')]).refresh, 'refresh-a')
  assert.throws(() => credentials(origin, { ...body, transport: 'app' }, cookies()))
  assert.throws(() => credentials(origin, body, [...cookies(), cookies()[0]]))
  for (const change of [v => v.replace('HttpOnly', ''), v => v.replace('Secure;', ''),
    v => v + '; Domain=books.example', v => v.replace('Max-Age=1800', 'Max-Age=0'),
    v => v.replace('Path=/api/v1', 'Path=/'), v => v.replace('access-a', 'a b')]) {
    assert.throws(() => credentials(origin, body, [change(cookies()[0]), cookies()[1]]))
  }
})

test('only login sends password, with origin, web transport and saved device id', async () => {
  const { publicSite, values, requests } = fixture(() => response(loginBody(), 200, cookies()))
  const client = await publicSite.login(' reader ', ' spaced ', 'device', 'ABCD-2345 EFGH')
  const login = JSON.parse(requests[0].body)
  assert.equal(login.device_id, 'device')
  assert.equal(login.password, ' spaced ')
  assert.equal(login.transport, 'web')
  assert.equal(requests[0].headers.Origin, origin)
  assert.equal(requests[0].headers.Cookie, undefined)
  assert.equal(login.telegram.code, 'ABCD2345EFGH')
  assert.throws(() => bindingCode('012345678901'))
  assert.equal(values.get(client.owner).access, 'access-a')
  assert.ok(!JSON.stringify(values.get(client.owner)).includes('spaced'))
})

test('concurrent 401s rotate once and replay with access cookie only', async () => {
  let rotations = 0
  const { client, values } = fixture(async (req, path) => {
    if (path === 'auth/refresh') {
      rotations++
      assert.equal(req.body, undefined)
      assert.equal(req.headers.Origin, origin)
      assert.equal(req.headers.Cookie, '__Secure-audiobook-refresh=refresh-a')
      await new Promise(resolve => setTimeout(resolve, 5))
      return response(loginBody(), 200, cookies('b'))
    }
    if (req.headers.Cookie === '__Secure-audiobook-access=access-a') return response({}, 401)
    assert.equal(req.headers.Cookie, '__Secure-audiobook-access=access-b')
    assert.equal(req.headers.Origin, req.method === 'GET' ? undefined : origin)
    return response({ ok: true })
  })
  await Promise.all([client.get('me'), client.get('items'), client.json('PUT', 'me/shelf/book'),
    client.media('/api/v1/media/v1/covers/art', 4096)])
  assert.equal(rotations, 1)
  assert.equal(values.get(client.owner).refresh, 'refresh-b')
  await client.disconnect(true)
  assert.equal(values.size, 0)
  await assert.rejects(client.get('me'), /失效/)
})

test('no redirect replay, no cross-identity refresh or arbitrary URL requests', async () => {
  const { client, requests, values } = fixture((_, path) => path === 'auth/refresh' ?
    response(loginBody('other'), 200, cookies('b')) : response({}, path === 'items' ? 302 : 401))
  await assert.rejects(client.get('items'), /重定向/)
  await assert.rejects(client.get('https://bad.example/'))
  await assert.rejects(client.get('auth/refresh'))
  await assert.rejects(client.media('//bad.example/audio', 4096))
  assert.equal(requests.length, 1)
  await assert.rejects(client.get('me'), /失效/)
  assert.equal(values.size, 0)
  assert.equal(requests.length, 3)
})

test('an empty bookmark gets a chapter and absolute time, even after crossing a track', () => {
  const { bookmarkText } = require('../.cache/tests/Timeline')
  const point = new BookClock(timeline).point(75500)
  assert.equal(bookmarkText('  ', point, '书名', timeline), '小径 · 01:15')
  assert.equal(bookmarkText('', { ...point, media_version_id: 'old' }, '书名', timeline), '书名 · 01:15')
  assert.equal(bookmarkText('   注意这里   ', point, '书名', timeline), '注意这里')
  assert.equal(bookmarkText('', point, '书'.repeat(2200)).length, 2048)
  assert.throws(() => bookmarkText('A'.repeat(2049), point, '书名'))
})

test('GitHub update checks use only the public endpoint and never trust a download link', async () => {
  const { newer, checkRelease } = require('../.cache/tests/Release')
  assert.ok(newer('0.0.10', '0.0.9'))
  assert.ok(!newer('v0.0.1'))
  assert.ok(!newer('2.1.3/injected'))
  const { net } = fixture(request => {
    assert.equal(request.url, 'https://api.github.com/repos/hicocos/Audnext-HarmonyOS/releases/latest')
    assert.deepEqual(Object.keys(request.headers).sort(), ['Accept', 'User-Agent'])
    return response({ tag_name: '0.1.0', prerelease: false, draft: false, html_url: 'https://bad.example' })
  })
  assert.equal(await checkRelease(net), '0.1.0')
})

test('switching accounts keeps newly rotated credentials but rejects data from the detached client', async () => {
  let ready,proceed
  const begun = new Promise(resolve=>{ready=resolve})
  const gate = new Promise(resolve=>{proceed=resolve})
  const { client, values, requests }=fixture(async (req,path)=>{
    if(path==='auth/refresh'){
      ready()
      await gate
      return response(loginBody(),200,cookies('b'))
    }
    return response({code:'expired'},401)
  })
  const old=client.get('me')
  await begun
  const switching=client.disconnect(false)
  proceed()
  await switching
  await assert.rejects(old,/失效/)
  assert.equal(values.get(client.owner).access,'access-b')
  assert.equal(requests.length,2)
})

test('cancelling a request releases its caller even if a native operation never resolves', async () => {
  const { Cancellation, Cancelled } = require('../.cache/tests/Cancel')
  const signal = new Cancellation()
  let stopped = 0
  const { client } = fixture(req => {
    req.signal.listen(() => { stopped++ })
    return new Promise(() => {})
  })
  const pending = client.get('items/long', signal)
  signal.cancel()
  signal.cancel()
  await assert.rejects(pending, Cancelled)
  assert.equal(stopped, 1)
  await assert.rejects(client.get('items/long', signal), Cancelled)
})

test('release reminders honor six hours, snooze per version for a day and tolerate clock rollback', () => {
  const { canRemind, cachedRelease, checkDue, snooze } = require('../.cache/tests/Release')
  const now = Date.UTC(2026,11,27)
  const hour = 3600000
  const s = { available: 'v0.8.3', checkedAt: now }
  assert.ok(!checkDue(s, now + 6*hour - 1))
  assert.ok(checkDue(s, now + 6*hour))
  assert.ok(checkDue(s, now - 1))
  assert.equal(cachedRelease(s, now + hour), 'v0.8.3')
  assert.equal(cachedRelease(s, now + 6*hour), '')
  snooze(s, 'v0.8.3', now)
  assert.ok(canRemind(s, '0.8.4', now + 1))
  snooze(s, '0.8.4', now + hour)
  assert.ok(!canRemind(s, '0.8.3', now + 24*hour - 1))
  assert.ok(canRemind(s, '0.8.3', now + 24*hour))
  assert.ok(!canRemind(s, '0.8.4', now + 24*hour))
  assert.ok(!canRemind(s, '0.0.1', now + 24*hour))
  assert.ok(!canRemind(s, '0.8.4/other', now))
})

test('public update metadata pins the HAP name, bytes, digest and one anonymous GitHub redirect', async () => {
  const { latestRelease, fetchUpdate, PROJECT } = require('../.cache/tests/Release')
  const { verifyUpdate } = require('../.cache/tests/Hap')
  const { Cancellation } = require('../.cache/tests/Cancel')
  const digest = 'sha256:' + '1'.repeat(64)
  const name = 'Audnext-HarmonyOS-0.1.0-unsigned.hap'
  const file = {name,size:3,digest,browser_download_url:'https://example.invalid/other'}
  let target = 'https://release-assets.githubusercontent.com/production/a?file=abc'
  const {net,requests} = fixture(req => {
    if (req.url.startsWith('https://api.github.com/')) {
      return response({tag_name:'0.1.0', draft:false, prerelease:false, assets:[file], body:'- 改进收听体验'})
    }
    assert.deepEqual(Object.keys(req.headers).sort(),['Accept','User-Agent'])
    if (req.url===PROJECT+'/releases/download/0.1.0/'+name) return response({},302,[],{location:target})
    assert.equal(req.url,target)
    return response(new Uint8Array([1,2,3]))
  })
  const release = await latestRelease(net)
  assert.equal(release.notes,'• 改进收听体验')
  assert.deepEqual(release.asset,{name,size:3,digest})
  const bytes = await fetchUpdate(net,release,new Cancellation(),()=>{})
  assert.equal(bytes.byteLength,3)
  assert.throws(()=>verifyUpdate(release,bytes,'2'.repeat(64),net.decode),/SHA-256/)
  assert.throws(()=>verifyUpdate(release,bytes,'1'.repeat(64),net.decode),/格式/)
  target = 'https://release-assets.githubusercontent.com.example.invalid/a'
  await assert.rejects(fetchUpdate(net,release,new Cancellation(),()=>{}),/来源/)
  assert.equal(requests.length,4)
  file.digest = ''
  assert.equal((await latestRelease(net)).asset,undefined)
})
