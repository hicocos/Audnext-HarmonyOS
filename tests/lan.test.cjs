const test=require('node:test')
const assert=require('node:assert/strict')
const {originOf,credentials}=require('../.cache/tests/Site')
const {LocalAccess}=require('../.cache/tests/Lan')
const {LocalResponse,localRequest}=require('../.cache/tests/LocalHttp')
const {MemoryStore,loginBody,cookies}=require('./fixtures.cjs')

const origin='http://172.26.0.2:8080'
test('HTTP requires a manually typed RFC1918 or ULA host, with separate host-only session cookies',()=>{
  for (const value of ['10.1.1.1','172.16.0.1','172.31.255.255','192.168.1.20','[fc00::]','[fdff::222]']) {
    assert.equal(originOf('http://'+value+':80/'),'http://'+value)
    assert.throws(()=>originOf('http://'+value,true))
  }
  for (const host of ['0xa.0.0.1','10.1','10.0.0.01','10.0.0.256','127.0.0.1','172.15.1.1','172.32.1.1',
    'localhost','192.168.1.1:1/path','192.168.1.1#foo','192.168.1.1@outside.example','192.168.1.1:65536',
    '[::ffff:0a00:1]','[fe80::1]','[fd11::1%25utun]','[fd12::::1]','[::1]','[fd11:1:2:3:4:5:6:7::]']) {
    assert.throws(()=>originOf('http://'+host),host)
  }
  assert.equal(originOf('192.168.1.11'),'https://192.168.1.11')
  assert.equal(originOf('HTTP://[FD10:0:0::0001]/'),'http://[fd10::1]')
  const plain=cookies().map(s=>s.replace('__Secure-','').replace('; Secure',''))
  assert.equal(credentials(origin,loginBody(),plain).access,'access-a')
  assert.throws(()=>credentials(origin,loginBody(),cookies()))
  assert.throws(()=>credentials(origin,loginBody(),plain.map(c=>c+'; Secure')))
  assert.throws(()=>credentials(origin.replace('http:','https:'),loginBody(),plain))
})

test('consent is isolated by port and connection, cancelled on change and only restorable within a known Wi-Fi boot',()=>{
  const db=new MemoryStore()
  const route={netId:115,wifi:true,boot:19}
  const open=r=>{const gate=new LocalAccess(db);gate.change(r);return gate}
  const gate=open(route)
  assert.equal(gate.current(origin),undefined)
  const initial=gate.token
  gate.approve(origin,initial)
  assert.ok(!gate.current(origin+'1'))
  assert.ok(open(route).current(origin))
  const old=gate.current(origin)
  gate.change({...route,netId:116})
  assert.ok(old.stop.stopped)
  assert.throws(()=>gate.approve(origin,initial))
  assert.ok(!gate.current(origin))
  for(const network of [route,{...route,boot:0},{...route,wifi:false}]) {
    const first=open(network)
    first.approve(origin,first.token)
    first.close()
    assert.ok(!open({...network,boot:network.boot?20:0}).current(origin))
  }
})

test('local transport accepts binary split chunks, bounds lengths and does not allow another origin or proxy headers',()=>{
  const b=s=>Buffer.from(s,'latin1')
  const raw='HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nSet-Cookie: a\r\nSet-Cookie: b\r\n\r\n3\r\nA\x00\xff\r\n1\r\nB\r\n0\r\n\r\n'
  const reader=new LocalResponse(4)
  for(const byte of b(raw))reader.push(Uint8Array.of(byte))
  assert.deepEqual(Buffer.from(reader.result().data),b('A\x00\xffB'))
  assert.deepEqual(reader.result().setCookies,['a','b'])
  for (const headers of ['Transfer-Encoding: chunked\r\nContent-Length: 1','Content-Length: 8','Content-Length: 1\r\nContent-Length: 1']) {
    assert.throws(()=>new LocalResponse(4).push(b('HTTP/1.1 200 OK\r\n'+headers+'\r\n\r\n')))
  }
  const request={url:origin+'/api/v1/auth/login',method:'POST',headers:{Origin:origin},body:'{"name":"夏"}'}
  const encode=value=>Buffer.from(value)
  assert.throws(()=>localRequest({...request,headers:{Origin:origin+'2'}},encode))
  assert.throws(()=>localRequest({...request,headers:{Origin:origin,Host:'elsewhere'}},encode))
  assert.match(Buffer.from(localRequest(request,encode).bytes).toString(),/Content-Length: 14\r\n/)
})
