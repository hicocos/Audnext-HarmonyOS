const test = require('node:test')
const assert = require('node:assert/strict')
const {frame, moveFrame} = require('../.cache/tests/Portrait')
const {fixture, response, origin} = require('./fixtures.cjs')

test('avatar preview and encoder share an in-bounds square even when panning on a rotated photo', () => {
  const start = frame(800, 1200)
  assert.deepEqual(start, {left:0, top:200, zoom:1, edge:800})
  assert.deepEqual(moveFrame(800, 1200, start, 2, 20, -60), {left:180, top:460, zoom:2, edge:400})
  for (const [w, h] of [[1200,800], [1199,897], [650,1199], [1,1]]) {
    const source = frame(w,h)
    for (const zoom of [0,1,1.7,2,3,4,50]) {
      const v = moveFrame(w,h,source,zoom,49999,-99999)
      assert.equal(v.left,0)
      assert.equal(v.top+v.edge,h)
      assert.ok(v.zoom>=1 && v.zoom<=4 && v.edge>0)
    }
  }
  assert.throws(()=>frame(0, 44))
  assert.throws(()=>frame(10, 10, NaN))
})

const jpeg = Uint8Array.of(255,216,255,217).buffer
for (const token of [null,'t'.repeat(43)]) test('avatar upload uses a scoped permit and a binary body, token=' + !!token, async()=>{
  const {client,requests}=fixture((req,path)=>{
    assert.equal(req.headers.Origin,origin)
    if (path==='me/avatar/authorize') return response({upload_token:token})
    assert.equal(path,'me/avatar')
    assert.equal(req.method,'PUT')
    assert.equal(req.headers['X-Avatar-Upload'],token??undefined)
    assert.equal(req.headers['Content-Type'],'image/jpeg')
    assert.equal(req.body,jpeg)
    return response({avatar_id:'a1'})
  })
  assert.equal(await client.saveAvatar(jpeg),'a1')
  assert.equal(requests.length,2)
  assert.equal(requests[0].body,'{}')
})

test('an invalid avatar permit never sends image bytes',async()=>{
  const {client,requests}=fixture(()=>response({upload_token:'unexpected'}))
  await assert.rejects(client.saveAvatar(new ArrayBuffer(150000)))
  await assert.rejects(client.saveAvatar(Uint8Array.of(5,2,1,0).buffer))
  assert.equal(requests.length,0)
  await assert.rejects(client.saveAvatar(jpeg))
  assert.equal(requests.length,1)
})
