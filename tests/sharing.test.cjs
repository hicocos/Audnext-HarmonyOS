const test = require('node:test')
const assert = require('node:assert/strict')
const { bookAddress, parseBookLink, sharedPosition } = require('../.cache/tests/Sharing')
const { origin, timeline } = require('./fixtures.cjs')
const item = '332539e5-e399-45a4-b349-bb53975276b0'
const version = '3cd780a0-5d2e-4e03-aacb-5662f95b3ef1'
const value = { origin, item, at: 79000, version }
const prefix = origin + '/app/#/reader/book/'
const link = prefix + item + '?at_ms=79000&version=' + version

test('shared book URLs round-trip Android and browser reader links with no account details', () => {
  assert.equal(bookAddress({...value, token:'private',device_id:'private'}),link)
  assert.deepEqual(parseBookLink('小径\n' + link),value)
  assert.deepEqual(parseBookLink(link.replace('/app/','/')),value)
  assert.deepEqual(parseBookLink(link.replace('/app/', '/app').replace(item,item.toUpperCase())),value)
  assert.equal(bookAddress({origin,item}),prefix+item)
  assert.equal(parseBookLink(prefix+item).at,undefined)
  const zero = {...value, at:0}
  assert.deepEqual(parseBookLink(bookAddress(zero)),zero)
  assert.deepEqual(parseBookLink(bookAddress({...value,origin:'https://[::1]:8443'})),{...value,origin:'https://[::1]:8443'})
})

test('shared positions are bound to one media version and timeline', () => {
  const matching = {...timeline,media_version_id:version}
  assert.equal(sharedPosition(value,matching),79000)
  assert.equal(sharedPosition(value,timeline),undefined)
  assert.equal(sharedPosition({...value,at:timeline.duration_ms+1},matching),undefined)
  assert.equal(sharedPosition(value),undefined)
  assert.throws(()=>bookAddress({...value,at:-5}))
  assert.throws(()=>bookAddress({...value,version:'?access=secret'}))
})

test('rejects non-reader URLs, ambiguous shares, userinfo and unsolicited query parameters',()=>{
  for(const invalid of [
    link.replace('https:', 'http:'), link.replace('https://','https://user@'),
    link.replace('/app/', '/admin/'), link.replace('/app/', '/app/?access=secret'), link+'#fragment',
    link+'\n'+link, link+'&more=1', link.replace(item,'..'), link.replace(version,''),
    link.replace('79000','-1'), link.replace('79000','9007199254740992'), link.replace('/app/','\\app\\'),
    prefix+item+'?at_ms=5', 'z'.repeat(3001)+'\n'+link, 'https://a.example\n'+link
  ]) assert.equal(parseBookLink(invalid),undefined)
})
