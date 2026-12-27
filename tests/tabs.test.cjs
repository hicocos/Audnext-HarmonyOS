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

test('a fold must cross the active window before splitting the player or directory', () => {
  const {windowFold} = require('../.cache/tests/Navigation')
  const display = {width:1800, height:2200, densityPixels:2, rotation:0}
  const win = {left:0, top:0, width:1800, height:2200}
  const hinge = {left:880, top:0, width:40, height:2200}
  assert.deepEqual(windowFold(display, win, hinge), {vertical:true, start:440, gap:20})
  assert.equal(windowFold(display, {...win, width:820}, hinge), undefined)
  assert.equal(windowFold(display, {...win, left:980, width:820}, hinge), undefined)
  assert.deepEqual(windowFold(display, {...win,left:140,width:1600}, hinge), {vertical:true,start:370,gap:20})
  const landscape = {width:2200,height:1800,densityPixels:2,rotation:1}
  const rotated = {left:0, top:0, width:2200, height:1800}
  const table = {vertical:false, start:440, gap:20}
  assert.deepEqual(windowFold(landscape, rotated, hinge), table)
  assert.deepEqual(windowFold(landscape, rotated, {left:0,top:880,width:2200,height:40}), table)
  assert.equal(windowFold(display, win, {...hinge, height:100}), undefined)
})
