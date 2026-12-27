const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const { VERSION, BUILD_NUMBER } = require('../.cache/tests/Release')

const root = path.join(__dirname, '..')
const main = path.join(root, 'entry', 'src', 'main')
const source = file => fs.readFileSync(path.join(main, 'ets', file), 'utf8')
const json = file => JSON.parse(fs.readFileSync(path.join(root,file),'utf8'))
const navigation = source('core/Navigation.ts')
const routes = source('ui/Routes.ets')
const ui = ['ui','model','pages'].flatMap(dir => fs.readdirSync(path.join(main, 'ets', dir))
  .filter(name=>name.endsWith('.ets')).map(name=>source(dir+'/'+name))).join('\n')
const extract = (src, regex) => new Set([...src.matchAll(regex)].map(m=>m[1]))
const declared = type => extract(navigation.split('export type '+type+' =')[1].split(';')[0], /'(\w+)'/g)

test('every app page has an entry point and a registered ArkUI destination',()=>{
  const pages = declared('PageName')
  const targets = extract(routes, /this\.route\.name === '([^']+)'/g)
  for (const match of routes.matchAll(/\[([^\[\]]+)\]\.includes\(this\.route\.name\) && r.books/g)) {
    for(const name of extract(match[1], /'([^']+)'/g)) targets.add(name)
  }
  const links = extract(ui, /(?:r|this)\.go\('([^']+)'/g)
  assert.deepEqual(links,pages)
  assert.deepEqual(targets,pages)
  assert.match(source('pages/Index.ets'),/RoutePage\(\{ route: route \}\)/)
})

test('every panel name is handled by a view, and each player action opens an available sheet',()=>{
  const panels = declared('PanelName')
  const targets = extract(ui, /(?:this|r)\.panel === '([^']+)'/g)
  assert.deepEqual(panels, targets)
  const tools = extract(source('ui/Listening.ets'),/this\.tool\(\{ label: '[^']+', name: '([^']+)'/g)
  const labels = extract(source('ui/PlayerPanels.ets').split('const panels:')[1].split('};')[0],/'([^']+)':/g)
  for(const tool of tools) {
    assert.ok(labels.has(tool),tool)
    assert.ok(panels.has(tool),tool)
  }
})

test('app resources and version references are complete and the entry point stays native',()=>{
  const app = json('AppScope/app.json5').app
  assert.equal(app.bundleName,'com.audnext.reader')
  assert.equal(app.versionName,VERSION)
  assert.equal(app.versionCode, BUILD_NUMBER)
  assert.ok(Number.isSafeInteger(app.versionCode) && app.versionCode>0)
  for(const file of ['package.json','oh-package.json5','entry/oh-package.json5','entry/src/main/cpp/types/libaudnext/oh-package.json5']){
    assert.equal(json(file).version,VERSION,file)
  }
  const entry = json('entry/src/main/module.json5').module
  const ability = entry.abilities.find(a=>a.name===entry.mainElement)
  assert.ok(ability.backgroundModes.includes('audioPlayback'))
  assert.deepEqual(json('entry/src/main/resources/base/profile/main_pages.json').src,['pages/Index'])
  assert.equal((ui.match(/\bWeb\(\{/g)??[]).length,1)
  assert.match(source('ui/Verification.ets'),/incognitoMode: true/)
  assert.ok(!ui.includes('https://books.example'))
  const media = path.join(main, 'resources', 'base', 'media')
  const files = new Set(fs.readdirSync(media).map(name=>path.parse(name).name))
  for(const name of extract(ui,/\$r\('app\.media\.([\w-]+)'\)/g)) assert.ok(files.has(name),name)
})
