const test = require('node:test')
const assert = require('node:assert/strict')
const {tabPull,tabAfterDrag} = require('../.cache/tests/Navigation')

test('content swipes use the Android threshold and advance one tab without wrapping',()=>{
  assert.equal(tabAfterDrag(0,3,300,-65,0),0)
  assert.equal(tabAfterDrag(0,3,300,-66,0),1)
  assert.equal(tabAfterDrag(0,4,920,-88,0),1)
  assert.equal(tabAfterDrag(0,4,920,-87,0),0)
  assert.equal(tabAfterDrag(0,3,384,-500,20),1)
  assert.equal(tabAfterDrag(1,3,384,140,20),0)
  assert.equal(tabAfterDrag(0,3,384,150,20),0)
  assert.equal(tabAfterDrag(2,3,384,-150,20),2)
})

test('vertical motion, invalid measurements and single pages cannot change the active tab',()=>{
  for (const [width,dx,dy] of [[0,40,0],[400,100,120],[320,120,-120],[400,NaN,10],[300,50,20]]) {
    assert.equal(tabAfterDrag(1,3,width,dx,dy),1)
  }
  assert.equal(tabAfterDrag(0,1,400,-240,0),0)
  assert.equal(tabPull(400,400),54)
  assert.equal(tabPull(400,-400),-54)
  assert.equal(tabPull(300,-50),-16)
  assert.equal(tabPull(0,400),0)
})
