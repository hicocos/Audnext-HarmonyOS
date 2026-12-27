const test = require('node:test')
const assert = require('node:assert/strict')
const { dateKey, calendar, readClock, periods, splitDays } = require('../.cache/tests/History')
const { Journal } = require('../.cache/tests/Sync')
const { MemoryStore, services, session, point } = require('./fixtures.cjs')

test('wall-clock time spans two local days and a seek does not increase either total', () => {
  const journal = new Journal('me',new MemoryStore(),services)
  journal.open(session)
  const at = new Date(2024,1,29,0,0,3).getTime()
  const book = { item_id:'book',title:'二月',media_version_id:'v1' }
  const end = {...point,book_ms:10000,track_ms:10000}
  journal.record(book,session.branch_id,[{action:'listen',position:end,listened_ms:5000}],at)
  journal.record(book,session.branch_id,[{action:'seek',position:point}],at+5000)
  assert.deepEqual(journal.days(),[{day:'2024-02-28',ms:2000},{day:'2024-02-29',ms:3000}])
  assert.equal(journal.day('2024-02-29')[0].ms,3000)
  assert.equal(calendar(2024,1).filter(Boolean).length,29)
  assert.equal(calendar(2024,11).length,42)
  assert.equal(dateKey(new Date(at)),'2024-02-29')
  const start = new Date(2026,2,8).getTime(), stop = new Date(2026,2,10).getTime()
  const days=splitDays(stop,stop-start)
  assert.equal(days.length,2)
  assert.equal(days[0].ms+days[1].ms,stop-start)
})

test('manual progress accepts minutes or hours and rejects negative and out of range fields', () => {
  for (const sample of ['01:15', '0:01:15', '1：15']) assert.equal(readClock(sample),75000)
  assert.equal(readClock('100:00:00'),360000000)
  for(const sample of ['1:60','-2:15','1:72:03','1','10:']) assert.equal(readClock(sample),undefined)
})

test('adjacent listening checkpoints merge across commits, not across jumps and devices', () => {
  function e(id,start,end,secs,dev='phone'){
    return {event_id:id,session_id:'abc',device_id:dev,committed_at:'2026-04-01T12:00:30Z',
      client_at:new Date(1700000000000+secs*1000).toISOString(),interval_start:{...point,book_ms:start},
      position:{...point,book_ms:end},listened_ms:1000}
  }
  const a=e('a',0,2000,1),b=e('b',2000,4000,2),c=e('c',9000,11000,3),d=e('d',11000,12000,4,'tablet')
  const merged=periods([a,d,b,a,c])
  assert.deepEqual(merged.map(p=>p.heard),[1000,1000,2000])
  assert.equal(merged[2].start.book_ms,0)
  assert.equal(merged[2].latest.event_id,'b')
  assert.equal(periods([a,{...b,client_at:new Date(1700000200000).toISOString()}]).length,2)
})

test('clearing a calendar date or all local totals never clears another device or playback data', () => {
  const store = new MemoryStore()
  const journal = new Journal('me', store, services)
  journal.open(session)
  const item = {item_id:'book', title:'海面', media_version_id:'v1'}
  const at = new Date(2024, 1, 29, 0, 0, 3).getTime()
  const end = {...point, book_ms:5000, track_ms:5000}
  journal.record(item, session.branch_id, [{action:'listen', position:end, listened_ms:5000}], at)
  const recent = journal.recent('book'), pending = journal.pending()
  store.write('me', 'notes', 'one', {text:'保留'})
  store.write('other', 'days', '2024-02-29', {day:'2024-02-29', ms:5000})
  assert.throws(() => journal.clearListening('2024-02-30'), /日期/)
  journal.clearListening('2024-02-29')
  assert.equal(journal.dayTotal('2024-02-28'), 2000)
  assert.deepEqual(journal.day('2024-02-29'), [])
  assert.equal(journal.dayTotal('2024-02-29'), 0)
  journal.clearListening()
  assert.deepEqual(journal.days(), [])
  assert.deepEqual(journal.day('2024-02-28'), [])
  assert.equal(journal.pending(), pending)
  assert.deepEqual(journal.recent('book'), recent)
  assert.equal(store.read('me','notes','one').text,'保留')
  assert.equal(store.read('other','days','2024-02-29').ms, 5000)
})
