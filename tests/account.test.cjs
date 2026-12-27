const test = require('node:test')
const assert = require('node:assert/strict')
const {validateExport,exportId,feedbackBody,noticeContent,cost,passwordChange}=require('../.cache/tests/Account')
const {fixture,response}=require('./fixtures.cjs')

test('a reader can only save a complete unexpired export for that account and volume',()=>{
  const status={state:'ready',export_id:'f',page_number:2,has_more:false,expires_at:new Date(Date.now()+60000).toISOString()}
  const file={format_version:1,user_id:'reader',page_number:2,has_more:false,progress:[{}],bookmarks:[],history:[]}
  assert.match(validateExport(JSON.stringify(file),status,'reader'),/1 本/)
  for (const patch of [{user_id:'other'},{page_number:1},{format_version:2},{has_more:true},{extra:'private'},
    {history:Array.from({length:2001},()=>({}))},{progress:[null]}]){
    assert.throws(()=>validateExport(JSON.stringify({...file,...patch}),status,'reader'))
  }
  assert.throws(()=>exportId(status,Date.now()+60001))
  assert.throws(()=>exportId({...status,export_id:'../me'}))
})

test('feedback attaches a selected item only on request, and rejects mismatched notifications',async()=>{
  const personal=JSON.parse(feedbackBody(' 建议 ',0))
  assert.deepEqual(personal,{message:'建议',category:'general',source:'personal'})
  const playback=JSON.parse(feedbackBody('编排',1,{item_id:'book',media_version_id:'v'}))
  assert.equal(playback.item_id,'book')
  assert.equal(playback.source,'player')
  const {client}=fixture(()=>response({message_id:'wrong'}))
  await assert.rejects(noticeContent(client,{kind:'message',notification_id:'n'}),/不匹配/)
})

test('renewal rounds the discounted cost up and password length counts Unicode code points',()=>{
  const w={points_per_day:3,rewards:{week_discount:10,month_discount:5,year_discount:20}}
  assert.equal(cost(w,7),19)
  assert.equal(cost(w,365),876)
  assert.throws(()=>cost(w,8))
  assert.throws(()=>passwordChange('old','🔑'.repeat(6),'🔑'.repeat(6)))
  assert.throws(()=>passwordChange('old','a'.repeat(12),'b'.repeat(12)))
})

test('six-cell email input normalises pasted digits and replaces a partial code', () => {
  const {emailDigits,pasteEmailCode} = require('../.cache/tests/Verification')
  assert.equal(emailDigits('验证码 １２３ ٤٥٦！'), '123456')
  assert.equal(pasteEmailCode('12',2,2,'１２３-４５６'),'123456')
  assert.equal(pasteEmailCode('012345',1,3,'９８'),'098345')
  assert.equal(pasteEmailCode('012345',2,2,'9'),'012345')
})

test('expired accounts query balance without a session and bind confirmation to the quoted price and receipt', async () => {
  const {expiredBalance,renewExpired} = require('../.cache/tests/Account')
  const {publicSite,requests} = fixture((req,path) => path === 'auth/membership-points'
    ? response({enabled:true,balance:100,points_per_day:3,rewards:{week_discount:10},membership_status:'expired'})
    : response({idempotency_key:'order',kind:'renew',days:7,delta:-19,membership_expires_at:'2030-01-01T00:00:00Z'}))
  const wallet = await expiredBalance(publicSite,' user ','secret')
  const quote = {days:7,max_points:19}
  await assert.rejects(renewExpired(publicSite,'user','secret',wallet,{...quote,max_points:20},'order'),/信息已变化/)
  assert.equal(requests.length,1)
  await renewExpired(publicSite,'user','secret',wallet,quote,'order')
  assert.equal(requests[1].headers['Idempotency-Key'],'order')
  assert.equal(requests[1].headers.Cookie,undefined)
  assert.deepEqual(JSON.parse(requests[1].body),{username:'user',password:'secret',days:7,max_points:19})
  await assert.rejects(renewExpired(publicSite,'user','secret',wallet,quote,'another'),/核对续期/)
})
