const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const ts = require('typescript')
const {services, fixture, session, timeline, point} = require('./fixtures.cjs')
const {Journal, Recorder, SyncEngine} = require('../.cache/tests/Sync')
const {Notes} = require('../.cache/tests/Notes')
const {BookClock} = require('../.cache/tests/Timeline')

// Node's built-in SQLite is available on 22.13+. Run the production ArkTS storage methods
// against SQLite, substituting only the OS-specific store and row cursor interfaces.
let DatabaseSync
try { DatabaseSync = require('node:sqlite').DatabaseSync } catch {}
const sqlTest = (name, run) => test(name, {skip: !DatabaseSync && 'requires Node 22.13 or newer'}, run)
const code = fs.readFileSync(path.join(__dirname,'../entry/src/main/ets/platform/Database.ets'), 'utf8')
const compiled = ts.transpileModule(code, { compilerOptions: { target: ts.ScriptTarget.ES2021,
  module: ts.ModuleKind.CommonJS } }).outputText
const production = {}
const libraries = { '@kit.ArkData':{}, './Network':{}, '../core/Sync':require('../.cache/tests/Sync'),
  '../core/Notes':require('../.cache/tests/Notes') }
new Function('exports', 'require', compiled)(production, name => {
  assert.ok(Object.hasOwn(libraries, name), name)
  return libraries[name]
})

class Rdb {
  constructor() {
    this.db = new DatabaseSync(':memory:')
    this.rowsRead = 0
  }
  set version(value) { this.db.exec('PRAGMA user_version='+Number(value)) }
  get version() { return this.db.prepare('PRAGMA user_version').get().user_version }
  executeSync(sql,values=[]) { this.db.prepare(sql).run(...values) }
  querySqlSync(sql,values=[]) {
    this.last = {sql,values}
    const rows = this.db.prepare(sql).all(...values).map(row => Object.values(row))
    this.rowsRead += rows.length
    let pos = -1
    return {getString:i=>rows[pos][i], getLong:i=>rows[pos][i],
      goToFirstRow:()=>{pos=0;return rows.length>0},goToNextRow:()=>++pos<rows.length,close(){}}
  }
  plan() {
    return this.db.prepare('EXPLAIN QUERY PLAN '+this.last.sql).all(...this.last.values).map(r=>r.detail).join(' ')
  }
  beginTransaction() { this.db.exec('BEGIN') }
  commit() { this.db.exec('COMMIT') }
  rollBack() { this.db.exec('ROLLBACK') }
  close() { this.db.close() }
}

const book = { item_id:'book', title:'小径', timeline, media_version_id:'v1' }
function store() {
  const raw = new Rdb()
  return {raw, db:new production.Database(raw)}
}

sqlTest('in-place database upgrade keeps pending playback, note ownership and timestamps', () => {
  const {db,raw} = store()
  try {
    raw.db.exec('CREATE TABLE records (owner TEXT, box TEXT, name TEXT, value TEXT, PRIMARY KEY(owner,box,name))')
    raw.version=1
    const add = (owner,box,key,value)=>raw.executeSync('INSERT INTO records VALUES (?,?,?,?)',[owner,box,key,JSON.stringify(value)])
    for(let i=0;i<250;i++) {
      const active=i%50===0
      const id='branch'+i
      add('alice','branches',id,{session:{...session,branch_id:id},touched:i,unsent:active?1:0,closed:true})
      add('alice','recent','item'+i,{at:i*1000,branch:id,book:{item_id:'item'+i}})
    }
    add('alice','notes','n1',{local:'n1',item:book,desired:'你好',updated:120})
    add('alice','notes','n2',{local:'n2',item:book,remote:{note:'已同步'},desired:'已同步',updated:140})
    add('bob','notes','n1',{local:'n1',item:book,desired:'未同步',updated:140})
    db.upgrade(1)
    assert.equal(raw.version,2)
    const journal = new Journal('alice',db,services)
    assert.equal(journal.pending(),5)
    assert.match(raw.plan(),/ranked_records/)
    assert.deepEqual(journal.history(2,48).map(r=>r.at),[201000,200000])
    assert.deepEqual(db.ranked('alice','notes',1).map(n=>n.local),['n1'])
    assert.equal(db.list('alice','notes',undefined,'book').length,2)
    assert.equal(db.list('alice','notes',undefined,'other').length,0)
    assert.equal(db.ranked('bob','notes',1)[0].desired,'未同步')
  } finally { raw.close() }
})

sqlTest('a power-loss rollback cannot separate a bookmark, queued event or position from its index',()=>{
  const {db,raw}=store()
  const {client}=fixture(()=>{ throw new Error('offline') })
  try {
    db.upgrade(0)
    const journal = new Journal(client.owner, db, services)
    journal.open(session)
    const notes = new Notes(client, db, services)
    const key = notes.edit(book,point,'未上传')
    assert.throws(()=>db.transaction(()=>{
      db.remove(client.owner,'notes',key)
      db.write(client.owner,'recent','temp',{at:3},3)
      db.write(client.owner,'branches',session.branch_id,{unsent:10},1)
      throw new Error('rollback')
    }),/rollback/)
    assert.equal(journal.recent('temp'),undefined)
    assert.equal(journal.working().length,0)
    assert.equal(notes.pending()[0].local,key)
    const recorder = new Recorder(journal, book, new BookClock(timeline), session)
    recorder.start(0,0)
    const write = db.write.bind(db)
    db.write=(owner,box,...args)=>{
      if(box==='branches') throw new Error('disk full')
      write(owner,box,...args)
    }
    assert.throws(()=>recorder.cut(12000,12000,'pause'),/disk full/)
    const restored = new Journal(client.owner,new production.Database(raw),services)
    assert.equal(restored.pending(),1)
    assert.equal(restored.recent('book').position.book_ms,0)
    assert.equal(restored.days().length,0)
    assert.equal(JSON.parse(restored.prepare(session.branch_id,40)).events.length,1)
  } finally {raw.close()}
})

sqlTest('idle sync avoids historical scans with 10000 closed branches and 10000 clean notes', async()=>{
  const {db,raw}=store()
  const {client}=fixture(()=>{throw new Error('unexpected I/O')})
  try {
    db.upgrade(0)
    const owner=client.owner
    const journal=new Journal(owner,db,services)
    const sync=new SyncEngine(client,journal,40)
    const notes=new Notes(client,db,services)
    db.transaction(()=>{
      const put=raw.db.prepare('INSERT INTO records VALUES (?,?,?,?,?,?)')
      for(let i=0;i<10000;++i){
        const key='k'+i
        put.run(owner,'branches',key,JSON.stringify({session:{...session,branch_id:key},closed:true,unsent:0}),0,'')
        put.run(owner,'notes',key,JSON.stringify({item:{item_id:key},desired:'ok',remote:{note:'ok'}}),0,key)
        put.run(owner,'receipts',key,JSON.stringify({branch_id:key}),i,'')
        put.run(owner,'recent',key,JSON.stringify({book:{item_id:key},at:i}),i,'')
      }
    })
    raw.rowsRead=0
    await sync.flush()
    await notes.flush()
    assert.equal(raw.rowsRead,0)
    assert.match(raw.plan(),/ranked_records/)
    assert.equal(notes.list('k721').length,1)
    assert.match(raw.plan(),/grouped_records/)
    assert.equal(raw.rowsRead,1)
    assert.equal(journal.receipts()[0].branch_id,'k9999')
    assert.equal(raw.rowsRead,21)
    assert.equal(journal.history(48)[47].book.item_id,'k9952')
    assert.equal(raw.rowsRead,69)
    assert.match(raw.plan(),/ranked_records/)
    const mark=notes.edit(book,point,'待同步')
    assert.equal(notes.pending()[0].local,mark)
    journal.open(session)
    journal.markClosing(session.branch_id)
    assert.equal(journal.working().length,1)
    journal.closed(session.branch_id)
    assert.deepEqual(journal.working(),[])
  } finally {raw.close()}
})

sqlTest('local calendar clear is transactional even if removing the second day fails', () => {
  const {db,raw} = store()
  db.upgrade(0)
  try {
    const journal = new Journal('alice', db, services)
    for(const day of ['2025-12-24','2025-12-25']) {
      db.write('alice','days',day,{day,ms:15000})
      db.write('alice','day/'+day,'book',{book,ms:15000,at:Date.now(),position:point})
      db.write('bob','day/'+day,'book',{book,ms:13000,at:Date.now(),position:point})
    }
    raw.db.exec("CREATE TRIGGER simulate_failure BEFORE DELETE ON records WHEN old.name='2025-12-25' BEGIN SELECT RAISE(ABORT,'test failure'); END")
    assert.throws(()=>journal.clearListening(),/test failure/)
    assert.equal(journal.days().length,2)
    assert.equal(journal.day('2025-12-24')[0].ms,15000)
    raw.db.exec('DROP TRIGGER simulate_failure')
    journal.clearListening()
    assert.equal(journal.days().length,0)
    assert.equal(journal.day('2025-12-24').length,0)
    assert.equal(new Journal('bob',db,services).day('2025-12-24')[0].ms,13000)
  } finally {raw.close()}
})
