const test = require('node:test')
const assert = require('node:assert/strict')
const { MemoryStore, timeline } = require('./fixtures.cjs')
const { Orders, albumOrder, albumEdge, moveAlbum, unavailable } = require('../.cache/tests/Orders')
const { ApiError, NetworkError } = require('../.cache/tests/Site')
const { memberKey } = require('../.cache/tests/Library')

const book = { item_id: 'album', title: '海边', media_version_id: 'v1', timeline, duration_ms: 160000 }
const copy = { item: book, version: 'v1', bytes: 5, total: 5, done: 2, count: 2, status: 'ready',
  checked: Date.now(), expires: Date.now() + 86400000 }
const other = { item_id: 'other', title: '未下载的书' }
const first = { ...book, track: timeline.tracks[0], source_track_id: 'old-one' }
const second = { ...book, track: timeline.tracks[1] }
const list = {collection_id: 'list1', revision: 2, name: '睡前', items: [second, other, book, first]}
const keys = entries => entries.map(e => memberKey(e))

test('offline orders keep source IDs after a rescan and resolve only currently licensed tracks', () => {
  const db = new MemoryStore(), orders = new Orders('reader', db)
  orders.remember(list)
  const stored = [...db.data.values()].join('')
  for (const forbidden of ['未下载的书','海边','timeline','offset_ms','cover_url']) assert.ok(!stored.includes(forbidden))
  let reads = 0
  const read = () => { reads++; return book }
  const offline = orders.available([copy], read)
  assert.equal(offline.length, 1)
  assert.equal(reads, 1)
  assert.ok(offline[0].local)
  assert.deepEqual(keys(offline[0].items), ['album/old-one', 'album/two', 'album'])
  assert.equal(offline[0].items[0].track.track_id, 'one')
  assert.deepEqual(new Orders('guest', db).available([copy], read), [])
  assert.deepEqual(orders.available([{...copy, status: 'denied'}], read), [])
  assert.deepEqual(orders.available([{...copy, expires: Date.now() - 1}], read), [])
  assert.deepEqual(keys(orders.available([copy], () => undefined)[0].items), ['album'])
  const changed = {...copy, version: 'v2', item: {...book, media_version_id: 'v2'}}
  assert.deepEqual(keys(orders.available([changed], read)[0].items), ['album'])
  orders.retain([])
  assert.equal(db.data.size, 0)
})

test('order revisions protect long lists against delayed reads and trim obsolete chunks', () => {
  const db = new MemoryStore(), orders = new Orders('reader', db)
  const items = Array.from({length: 2621}, (_, i) => ({item_id: 'b' + i, title: 'B'}))
  items.push(book)
  orders.remember({...list, items})
  assert.ok(db.data.size > 10)
  assert.equal(orders.available([copy], () => book, list.collection_id)[0].item_count, 1)
  orders.remember({...list, revision: 1})
  assert.ok(db.data.size > 10)
  orders.remember({...list, revision: 3})
  assert.equal(db.data.size, 2)
  orders.forget(list.collection_id)
  assert.equal(db.data.size, 0)
})

test('mixed-list controls move an entire album selection while deleting just the requested episode', () => {
  const ordered = albumOrder(list.items)
  assert.deepEqual(keys(ordered), ['album/old-one', 'album/two', 'other', 'album'])
  assert.equal(albumEdge(ordered, 1, -1), 0)
  assert.equal(albumEdge(ordered, 0, 1), 1)
  const moved = moveAlbum(ordered, 0, 1)
  assert.deepEqual(keys(moved), ['other', 'album/old-one', 'album/two', 'album'])
  assert.deepEqual(moveAlbum(moved, 2, -1), ordered)
  assert.deepEqual(moveAlbum(moved, 0, 1), ordered)
  assert.deepEqual(keys(moveAlbum(moved, 1, 0)), ['other', 'album/two', 'album'])
  assert.deepEqual(moveAlbum(ordered, 1, -1), ordered)
})

test('offline collection fallback does not mask authorization, quota or TLS failures', () => {
  for (const status of [401, 403, 404, 409, 410, 429]) assert.ok(!unavailable(new ApiError(status, 'DENIED')))
  assert.ok(!unavailable(new Error('证书无效')))
  assert.ok(unavailable(new NetworkError()))
  for (const status of [408, 502, 503, 504]) assert.ok(unavailable(new ApiError(status, 'TEMPORARY')))
})

test('home and shelf resume valid copies by listening order and ignore stale version progress', () => {
  const { offlineTitles } = require('../.cache/tests/Orders')
  const two = {...copy, item: {...book, item_id: 'two'}}
  const stale = {...copy, item: {...book, item_id: 'stale'}}
  const recent = [two, copy, stale].map((row, i) => ({book:row.item,
    position:{media_version_id:i===2?'changed':'v1', book_ms:12000+i*1000}}))
  assert.deepEqual(offlineTitles([copy, stale, two], recent, true).map(b=>b.item_id), ['two', 'album'])
  const all = offlineTitles([copy, stale, two], recent)
  assert.deepEqual(all.map(b => b.item_id), ['two', 'album', 'stale'])
  assert.deepEqual(all.map(b => b.card?.progress_ms), [12000, 13000, undefined])
  assert.equal(copy.item.card, undefined)
})

test('local search combines all search words across title, author, narrator and series fields', () => {
  const {matchesBook} = require('../.cache/tests/Orders')
  const sample = {...book, authors:[{name:'南山'}], narrators:[{name:'Jo'}], series:[{name:'星群'}]}
  assert.ok(matchesBook(sample,' JO '))
  assert.ok(matchesBook(sample,'  星群  海边  南   jo '))
  assert.ok(!matchesBook(sample,'星群 海边 北'))
  assert.ok(matchesBook({title:'山川',card:{authors:['南山'],narrators:['舟舟']}},'山 舟'))
  assert.ok(matchesBook(book,' '))
})

test('dragging across album boundaries never splits a neighboring group or removes a member', () => {
  const {placeAlbum} = require('../.cache/tests/Orders')
  const pair = [first,second].map(e => ({...e, item_id:'pair'}))
  const all = [first,second,other,...pair,book]
  assert.deepEqual(placeAlbum(all,0,3),[other,...pair,first,second,book])
  assert.deepEqual(placeAlbum(all,4,1),[...pair,first,second,other,book])
  assert.deepEqual(placeAlbum(all,4,3),all)
  for (let from = 0; from < all.length; from++) {
    for (let to = -1; to <= all.length; to++) {
      const moved = placeAlbum(all, from, to)
      assert.deepEqual(keys(moved).sort(), keys(all).sort())
      assert.deepEqual(moved, albumOrder(moved))
    }
  }
})

test('resume candidates retain only newer local changes once the continue shelf arrives', () => {
  const { continueBooks } = require('../.cache/tests/Orders')
  const row = {book:{...book,library_id:'bookcase'},position:{media_version_id:'v1',book_ms:1234}}
  assert.equal(continueBooks([row],'bookcase')[0].card.progress_ms,1234)
  assert.deepEqual(continueBooks([row],'other'),[])
  assert.deepEqual(continueBooks([row],'',[]),[])
  assert.equal(continueBooks([{...row,pending:true}],'',[book])[0].card.progress_ms,1234)
  assert.equal(continueBooks([{...row,pending:true}],'',[book]).length,1)
})
