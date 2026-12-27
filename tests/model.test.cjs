const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const ts = require('typescript')
const { MemoryStore, services, fixture, response, timeline, origin } = require('./fixtures.cjs')
const { Journal } = require('../.cache/tests/Sync')

// Run the ArkTS controllers themselves. Substitute the ArkUI observation
// decorators and device services. All core data and session logic stays intact.
function controller(file, platform) {
  const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/model/', file + '.ets'), 'utf8')
  const js = ts.transpileModule(source, { compilerOptions: { experimentalDecorators: true,
    target: ts.ScriptTarget.ES2021, module: ts.ModuleKind.CommonJS } }).outputText
  const mod = {}
  new Function('exports', 'require', 'ObservedV2', 'Trace', js)(mod, name => {
    if (name.startsWith('../core/')) return require('../.cache/tests/' + name.slice(8))
    if (name.startsWith('@kit.')) return {}
    assert.ok(Object.hasOwn(platform, name), name)
    return platform[name]
  }, x => x, () => {})
  return mod
}
class Services { constructor() { Object.assign(this, services) } }
const platform = {
  '../platform/Database': { NativeServices: Services },
  '../platform/Network': { randomId: services.id, digest: services.hash, HarmonyTransport: class {}, SystemVault: class {} }
}
const { Books } = controller('Books', platform)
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

const { Reader } = controller('Reader', {
  ...platform, './Books': { Books },
  '../ui/Theme': { Palette: class {}, Preferences: class { speed = 1 } },
  '../platform/Loopback': { Loopback: class { destroy() {} } },
  '../platform/Artwork': {}, '../platform/HarmonyOutput': {}, '../platform/SystemControls': {},
  '../platform/Storage': {networkType: () => 'wifi'}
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
  r.books = { refreshHome() {}, notifications() {} }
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
