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
