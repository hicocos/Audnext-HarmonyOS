const test = require('node:test')
const assert = require('node:assert/strict')
const arkts = require('./arkts.cjs')
const { MemoryStore, services, fixture, response, timeline, origin } = require('./fixtures.cjs')
const { Journal } = require('../.cache/tests/Sync')

class Services { constructor() { Object.assign(this, services) } }
const platform = {
  '../platform/Database': { NativeServices: Services },
  '../platform/Network': { randomId: services.id, digest: services.hash, HarmonyTransport: class {}, SystemVault: class {} }
}
const { Books } = arkts('model/Books', platform)
const profile = {origin, account: {username: 'reader'}, site: {name: '测试站'}, userId: 'reader', deviceId: 'device'}
const book = {item_id: 'book', title: '近海', media_version_id: 'v1', timeline, library_id: 'one',
  permissions: {play: true, download: true}, availability: 'available'}
function library(wire) {
  const { client } = fixture(wire)
  const db = new MemoryStore()
  return new Books(client, profile, db, new Journal(client.owner, db, services))
}
function deferred() {
  let resolve
  const promise = new Promise(r => { resolve = r })
  return { promise, resolve }
}

test('late shelf pages cannot undo a successful favorite or unfavorite', async () => {
  const old = deferred()
  const other = {item_id: 'other', title: '远山', favorite: true}
  const untouched = {item_id: 'third', title: '秋山'}
  const books = library((req, url) => {
    if (url.startsWith('me/shelf?')) return old.promise
    if (url.startsWith('me/shelf/')) return response({})
    throw new Error(url)
  })
  const read = books.shelf(1)
  await books.toggle(book)
  await books.toggle(other)
  old.resolve(response({items: [{item: other}, {item: untouched}]}))
  await read
  assert.deepEqual(books.favoriteBooks.map(b => b.item_id), ['book', 'third'])
  assert.ok(books.favorite(book))
  assert.ok(!books.favorite(other))
  assert.ok(books.favorite(untouched))
  assert.ok(!books.loadingShelf)
})

test('a later full favorites refresh reconciles a removal on another device', async () => {
  const books = library((_req, url) => response(url.startsWith('me/shelf?') ? {items: []} : {}))
  await books.toggle(book)
  assert.ok(books.favorite(book))
  await books.shelf(1)
  assert.ok(!books.favorite(book))
})

test('in-flight recent pages do not resurrect a book just hidden by the reader', async () => {
  const listing = deferred()
  const books = library((req, url) => url.startsWith('me/continue?') ? listing.promise : response({}))
  const entry = {...book, recent_revision: 3}
  books.recent = [entry]
  const read = books.moreRecent()
  await books.hide(entry)
  listing.resolve(response({items: [entry]}))
  await read
  assert.deepEqual(books.recent, [])
})

const { Reader } = arkts('model/Reader', {
  ...platform, './Books': { Books },
  '@kit.BasicServicesKit': { deviceInfo: { sdkApiVersion: 18 } },
  '../platform/LocalNetwork': {},
  '../ui/Theme': { Palette: class {}, Preferences: class { speed = 1 } },
  '../platform/Loopback': { Loopback: class { destroy() {} } },
  '../platform/Artwork': {}, '../platform/HarmonyOutput': {}, '../platform/Desktop': {}, '../platform/SystemControls': {},
  '../platform/Storage': {networkLabel: () => '当前使用 Wi-Fi', networkType: () => 'wifi'}
})

function reader(wire) {
  const r = new Reader()
  r.profile = profile
  r.client = fixture(wire).client
  return r
}

test('offline state hides new downloads while keeping local file management accessible', () => {
  const r = reader()
  r.grant(book)
  assert.ok(r.allowed(book) && r.mayDownload)
  r.connected = false
  assert.ok(!r.mayDownload && !r.allowed(book) && !r.showDownloads)
  r.copies = [{item: book, status: 'paused'}]
  assert.ok(r.showDownloads)
})

test('denials are scoped to the library, and a delayed earlier grant cannot restore access', async () => {
  const slow = deferred()
  const r = reader((_req, url) => url === 'items/later' ? slow.promise : response({...book, permissions: {play: true, download: false}}))
  const other = {...book, item_id: 'other', library_id: 'two'}
  const delayed = {...book, item_id: 'later'}
  r.grant(other)
  r.grant(book)
  const read = r.detail('later')
  await r.detail('book')
  slow.resolve(response(delayed))
  await read
  assert.ok(!r.allowed(book))
  assert.ok(!r.allowed(delayed))
  assert.ok(r.allowed(other))
})

test('item reads from another identity or foreground period never add download controls', async () => {
  for (const change of [r => { r.foregroundId++ }, r => { r.client = fixture(() => {}, 'guest').client }]) {
    const slow = deferred()
    const r = reader(() => slow.promise)
    const read = r.detail('book')
    change(r)
    slow.resolve(response(book))
    await read
    assert.ok(!r.mayDownload)
  }
})

test('a foreground refresh checks one prior entitlement per library and avoids duplicate detail requests', async () => {
  const calls = []
  const r = reader((_req, url) => {
    calls.push(url)
    return response(book)
  })
  r.books = { refreshHome() {}, notifications() {}, libraries: [{}] }
  r.refreshIdentity = async () => {}
  r.grant(book)
  r.grant({...book, item_id: 'sibling'})
  r.grant({...book, item_id: 'other', library_id: 'two'})
  r.routes = [{ name: 'detail', arg: 'other' }]
  r.background()
  r.resume()
  await new Promise(resolve => setImmediate(resolve))
  assert.deepEqual(calls, ['items/book'])
  assert.ok(r.allowed(book))
  assert.ok(!r.grants.has('sibling') && !r.grants.has('other'))
})

test('previously opened collections work offline, stay read-only and disappear after a denial', async () => {
  const collection = { collection_id: 'favorites', name: '秋日', revision: 4, items: [book] }
  let online = true, denied = false, calls = 0
  const books = library(() => {
    calls++
    return denied ? response({code: 'FORBIDDEN'}, 403) : response({ items: [collection] })
  })
  books.online = () => online
  books.downloads = {
    list: () => [{item: book, version:'v1', status:'ready', checked:Date.now(), expires:Date.now()+60000,
      done:2, count:2, total:90, bytes:90}],
    cached: () => book
  }
  const remote = await books.list('favorites', true)
  assert.equal(remote.revision, 4)
  online = false
  await books.shelf(2)
  assert.ok(books.localLists)
  assert.equal(books.collections.length, 1)
  const local = await books.list('favorites', true)
  assert.ok(local.local)
  assert.equal(local.items[0].item_id, 'book')
  await assert.rejects(books.saveList(local, '修改', []), /连接站点/)
  await assert.rejects(books.deleteList(local), /连接站点/)
  await assert.rejects(books.list('favorites'))
  assert.equal(calls, 1)
  online = true
  denied = true
  await assert.rejects(books.list('favorites', true), e => e.status === 403)
  online = false
  await books.shelf(2)
  assert.equal(books.collections.length, 0)
})

test('ability destruction drops account UI in memory but keeps the saved active device for a new launch', async () => {
  const r = reader()
  const db = r.db = new MemoryStore()
  db.write('@device', 'settings', 'active', r.client.owner)
  const owner = r.client.owner
  const before = []
  r.player = { stop: async () => { before.push('player') } }
  r.controls = { close: async () => { before.push('controls') } }
  r.sync = { flush: async () => {}, stop: () => { before.push('sync') } }
  r.audio.book = book
  r.grant(book)
  r.copies = [{item:book}]
  r.editingBook = book
  r.sleepRecord = {item: book.item_id, from: 400}
  r.incoming = { origin, item: book.item_id }
  r.go('detail', book.item_id)
  await r.shutdown()
  assert.deepEqual(before, ['player', 'controls', 'sync'])
  assert.equal(db.read('@device', 'settings', 'active'), owner)
  assert.equal(r.client, undefined)
  assert.equal(r.profile, undefined)
  assert.equal(r.audio.book, undefined)
  assert.equal(r.copies.length, 0)
  assert.equal(r.grants.size, 0)
  assert.equal(r.editingBook, undefined)
  assert.equal(r.sleepRecord, undefined)
  assert.equal(r.incoming, undefined)
  assert.deepEqual(r.routes, [])
})

test('a stalled sign-in is single-flight and cannot attach to the next ability', async () => {
  const r = new Reader()
  r.db = new MemoryStore()
  const login = deferred()
  const closed = []
  let attempts = 0
  r.publicSite = () => ({ login() { attempts++; return login.promise } })
  const signingIn = r.login(profile.site, origin, 'reader', 'test-only')
  await assert.rejects(r.login(profile.site, origin, 'reader', 'test-only'), /切换账号/)
  await r.shutdown()
  login.resolve({profile: async () => profile, disconnect: async logout => { closed.push(logout) }})
  await assert.rejects(signingIn, /重新登录/)
  assert.equal(attempts, 1)
  assert.deepEqual(closed, [true])
  assert.equal(r.client, undefined)
  assert.ok(!r.busy && !r.closing)
})

test('a slow deactivation is shared, and logout clears only the active selection', async () => {
  const r = reader(() => response({}))
  const db = r.db = new MemoryStore()
  const owner = r.client.owner
  db.write('@device', 'settings', 'active', owner)
  db.write(owner, 'notes', 'one', {comment:'kept'})
  const stopping = deferred()
  let stops = 0, closes = 0
  r.player = {stop: () => { stops++; return stopping.promise }}
  r.controls = {close: async () => { closes++ }}
  const first = r.leave(true)
  const second = r.leave(true)
  assert.equal(first, second)
  assert.ok(r.closing)
  stopping.resolve()
  await Promise.all([first, second])
  assert.ok(!r.closing)
  assert.deepEqual([stops, closes], [1, 1])
  assert.equal(db.read('@device','settings','active'), undefined)
  assert.deepEqual(db.read(owner, 'notes', 'one'), {comment:'kept'})
})

test('system back lets the active editor confirm discarded changes before leaving its route', () => {
  const r = reader()
  r.go('collection', 'id')
  r.panel = 'editList'
  let warned = false
  r.sheetBack = () => {warned = true; return true}
  assert.ok(r.back() && warned)
  assert.equal(r.panel, 'editList')
  assert.equal(r.routes.length, 1)
  r.sheetBack = () => false
  assert.ok(r.back())
  assert.equal(r.panel, '')
  assert.equal(r.routes.length, 1)
  assert.ok(r.back())
  assert.equal(r.routes.length, 0)
})

test('automatic update checks honor the switch, are throttled across launches and bypassed by manual checks', async () => {
  const db = new MemoryStore()
  db.write('@device','settings','appearance',{updates:false})
  const api = fixture(() => response({tag_name:'0.1.0', prerelease:false, draft:false}))
  const launch = () => {
    const r = new Reader()
    r.db = db
    r.network = api.net
    r.readPrefs()
    return r
  }
  const r = launch()
  await r.check(true)
  assert.equal(api.requests.length, 0)
  db.write('@device', 'settings', 'appearance', {updates:true})
  r.readPrefs()
  await r.check(true)
  assert.equal(r.release, '0.1.0')
  assert.equal(r.panel, 'newRelease')
  assert.ok(r.back())
  assert.equal(r.panel, '')
  const again = launch()
  await again.check(true)
  assert.equal(again.release, '0.1.0')
  assert.equal(again.panel, '')
  assert.equal(api.requests.length, 1)
  await again.check()
  assert.equal(api.requests.length, 2)
  assert.equal(again.updateStatus, '可更新至 0.1.0')
  assert.equal(again.panel, '')
})

test('automatic checks cannot cover open panels, prompt in the background or outlive the ability', async () => {
  for (const action of ['panel', 'background', 'disabled', 'shutdown']) {
    const result = deferred()
    const r = new Reader()
    r.db = new MemoryStore()
    r.network = fixture(() => result.promise).net
    r.prefs.updates = true
    const pending = r.check(true)
    if (action === 'panel') r.panel = 'mark'
    if (action === 'background') r.background()
    if (action === 'disabled') r.prefs.updates = false
    if (action === 'shutdown') await r.shutdown()
    result.resolve(response({tag_name:'0.1.0', prerelease:false, draft:false}))
    await pending
    assert.equal(r.panel, action === 'panel' ? 'mark' : '')
    assert.equal(r.release, ['shutdown', 'disabled'].includes(action) ? '' : '0.1.0')
    assert.equal(r.checking, false)
  }
})

test('failed automatic checks count toward the cooldown but the reader can retry manually', async () => {
  const r = new Reader()
  r.db = new MemoryStore()
  r.prefs.updates = true
  const api = fixture(() => response({}, 403))
  r.network = api.net
  await r.check(true)
  await r.check(true)
  assert.equal(api.requests.length, 1)
  assert.equal(r.panel, '')
  assert.match(r.updateStatus, /检查失败/)
  await r.check()
  assert.equal(api.requests.length, 2)
})

test('0.0.1 settings migrate once and subsequent sound, timer and shortcut choices stay with their own account',()=>{
  const {migratePreferences,readPreferences,savePreferences}=require('../.cache/tests/Preferences')
  const {ownerKey}=require('../.cache/tests/Models')
  const db=new MemoryStore()
  const ids=[profile,{...profile,origin:'https://other.example'}].map(p=>{
    db.write('@device','profiles',ownerKey(p),p)
    return ownerKey(p)
  })
  db.write('@device','settings','appearance',{effect:'clear',finishChapter:true,homeActions:['queue','marks'],updates:false})
  migratePreferences(db)
  const a=readPreferences(db,ids[0])
  assert.deepEqual(a.homeActions,['marks'])
  assert.ok(a.finishChapter && !a.updates)
  assert.equal(a.background,2)
  savePreferences(db,ids[0],{...a,effect:'quiet',liquid:false,background:1,finishChapter:false})
  migratePreferences(db)
  const b=readPreferences(db,ids[1])
  assert.ok(!b.liquid && b.finishChapter && b.effect==='clear')
  assert.equal(b.background,1)
  assert.equal(readPreferences(db).background,1)
  assert.equal(readPreferences(db,ids[0]).effect,'quiet')
  assert.equal(readPreferences(db,'new-user').effect,'original')
})

test('home previews isolate libraries, omit progress and permission fields and expire at twelve hours',()=>{
  const {HomeCache}=require('../.cache/tests/HomeCache')
  const db=new MemoryStore()
  const cache=new HomeCache(profile,db)
  const home={counts:{readable_items:42},recently_added:[{...book,card:{progress_ms:22222,has_audio:true}}],
    continue_series:[book]}
  const now=Date.now()
  cache.write('one',home,now)
  assert.equal(cache.read('two',now),undefined)
  assert.equal(new HomeCache({...profile,userId:'another'},db).read('one',now),undefined)
  const read=cache.read('one',now)
  assert.equal(read.counts.readable_items,42)
  assert.equal(read.recently_added[0].card.progress_ms,undefined)
  assert.equal(read.recently_added[0].permissions,undefined)
  assert.equal(read.recently_added[0].timeline,undefined)
  assert.equal(read.continue_series.length,0)
  assert.equal(cache.read('one',now+43200000),undefined)
})
