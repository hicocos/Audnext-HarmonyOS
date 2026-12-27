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

test('adaptive accents retain text contrast with very bright and dark system colors',()=>{
  const {adaptiveColor}=require('../.cache/tests/Colors')
  for(const rgb of [0x000000,0xffffff,0x123456,0x00ff00,0xff0000,0x0000ff,0x80aced,0x999999]) {
    for(const dark of [true,false]){
      const result=adaptiveColor(rgb,dark)
      assert.match(result,/^#[0-9a-f]{6}$/i)
      const lum=result.slice(1).match(/../g).map(x=>parseInt(x,16)/255)
        .reduce((t,v,i)=>t+[.2126,.7152,.0722][i]*(v<=.04045?v/12.92:((v+.055)/1.055)**2.4),0)
      if (dark) assert.ok(lum>.54 && lum<.60)
      else assert.ok(1.05/(.05+lum)>6)
    }
  }
})

test('album text is plain, retains paragraphs and series order, and clearing keywords restores browsing sort', () => {
  const {albumDescription, seriesLabel, selectedOrder, personImage} = require('../.cache/tests/Works')
  assert.equal(albumDescription('序章。\x60n\x60n第二段。\x60r\x60n末尾。'), '序章。\n\n第二段。\n末尾。')
  assert.equal(albumDescription('代码 \x60name\x60 和 \x60n\x60'), '代码 \x60name\x60 和 \x60n\x60')
  assert.equal(albumDescription('<p>甲 &amp; 乙</p><p>春<br/>夏<script>alert(1)</script></p>'), '甲 & 乙\n春\n夏')
  assert.equal(seriesLabel({name:'远山',volume:2,sequence:'2.5a'}),'远山 · 2.5a')
  assert.equal(selectedOrder('recent',true,'山',true),'relevance')
  assert.equal(selectedOrder('recent',true,' ',true),'recent')
  assert.equal(selectedOrder('recent',false,'',false),'title')
  assert.equal(personImage({avatar_id:'a',url:'https://outside.example/a'}),'')
})

test('related titles follow volume order across pages, skipping the open book, duplicates and repeated cursors',async()=>{
  const {Works,relatedQuery}=require('../.cache/tests/Works')
  const requests=[]
  const list=new Works({get:async path=>{
    requests.push(path)
    return {items:requests.length===1?[{item_id:'a'},{item_id:'b'}]:[{item_id:'b'},{item_id:'c'}],next_cursor:'cursor'}
  }},relatedQuery({series:[{id:'s'}],authors:[{id:'a'}]}),'a')
  await list.load()
  await list.load()
  await list.load()
  assert.deepEqual(list.items.map(b=>b.item_id),['b','c'])
  assert.equal(requests.length,2)
  assert.ok(requests.every(s=>s.includes('series_id=s')&&s.includes('sort=volume')))
  assert.equal(list.more,false)
})

test('discover appends without reshuffling or duplicating a strip and bounds a repeated cursor', async()=>{
  const {Discovery,selection} = require('../.cache/tests/Discovery')
  const {fixture,response} = require('./fixtures.cjs')
  const books=Array.from({length:30},(_,i)=>whole(String(i)))
  const {client}=fixture((_,path)=>{
    if (!path.includes('listening=not_started')) return response({items:[books[0],a,b,a]})
    return response({items:path.includes('cursor=second')?[books[1],c]:books,next_cursor:'second'})
  })
  const feed = new Discovery(client,'library')
  await feed.load()
  const first = selection(feed.items)
  assert.equal(first.strip.length,12)
  assert.equal(feed.roaming.length,2)
  await feed.next()
  assert.equal(feed.more,false)
  assert.deepEqual(selection(feed.items).strip,first.strip)
  assert.deepEqual(selection(feed.items).carousel,first.carousel.concat(c))
  assert.deepEqual(selection([b]),{carousel:[b],strip:[]})
})
