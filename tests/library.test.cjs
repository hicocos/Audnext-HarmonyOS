const test = require('node:test')
const assert = require('node:assert/strict')
const { collectionBody, missingEntries, playableEntry, episodeMatch, listCount, memberKey } = require('../.cache/tests/Library')
const whole = item_id => ({ item_id, title: item_id })
const [a, b, c, d, e] = ['a','b','c','d','e'].map(whole)
const episode = { ...b, source_track_id: 'old', track: { track_id: 'new', duration_ms: 5 }, media_version_id: 'v' }
const list = { collection_id: '1', name: '散步', revision: 7, items: [a, b, c, d] }
function change(items) { return JSON.parse(collectionBody(list, ' 夜间 ', items, false)) }

test('reordering, deleting, renaming and appending send minimal collection patches', () => {
  assert.deepEqual(change([a,c,b,d]), { expected_revision: 7, name: '夜间', item_ids: ['c','b'], base_item_ids: ['b','c'] })
  assert.deepEqual(change([a,c,d]).base_item_ids, ['b'])
  assert.deepEqual(change([a,c,d]).item_ids, [])
  assert.deepEqual(change([a,b,c,d]).base_item_ids, [])
  assert.deepEqual(change([a,b,c,d,e]).item_ids, ['e'])
  assert.deepEqual(change([a,b,c,d,e]).base_item_ids, [])
  assert.throws(() => change([a,b,b]))
  assert.throws(() => change([a,episode]))
  assert.throws(() => change([whole('../path')]))
})

test('a rescan keeps source keys for editing and uses current track IDs for listening', () => {
  const entries = [a,episode,c]
  const body = JSON.parse(collectionBody({ ...list, items: entries }, '夜间', [a,c], true))
  assert.deepEqual(body.base_entries, [{ item_id: 'b', track_id: 'old' }])
  assert.equal(memberKey(episode, true), 'b/new')
  assert.deepEqual(missingEntries(entries, [{...episode,source_track_id:undefined}, episode, b, b]), [b])
  assert.equal(listCount({ ...list, items: entries }), '2 本 · 1 集')
  assert.ok(playableEntry(episode))
  for (const invalid of [{track_current:false},{track:undefined},{media_version_id:undefined},{preview:{playable:false}}]) {
    assert.ok(!playableEntry({ ...episode, ...invalid }))
  }
  assert.ok(episodeMatch(3, '黎明', '2 至 5'))
  assert.ok(episodeMatch(5, '海上日出', '日出'))
  assert.ok(!episodeMatch(8, '日落', '1-7'))
})
