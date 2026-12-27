// Execute the non-visual ArkTS classes in Node. Only the supplied platform
// bindings and observation decorators are replaced. Core modules come from tsc.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const ts = require('typescript')
const compiled = new Map()

function arkts(file, bindings, canIUse = () => false) {
  if (!compiled.has(file)) {
    const location = path.join(__dirname, '../entry/src/main/ets', file + '.ets')
    const js = ts.transpileModule(fs.readFileSync(location, 'utf8'), { compilerOptions: {
      experimentalDecorators: true, target: ts.ScriptTarget.ES2021, module: ts.ModuleKind.CommonJS
    }}).outputText
    compiled.set(file, new Function('exports', 'require', 'ObservedV2', 'Trace', 'canIUse', js))
  }
  const mod = {}
  compiled.get(file)(mod, name => {
    if (name.startsWith('../core/')) return require('../.cache/tests/' + name.slice(8))
    if (Object.hasOwn(bindings, name)) return bindings[name]
    assert.ok(name.startsWith('@kit.'), 'missing ArkTS binding ' + name)
    return {}
  }, x => x, () => {}, canIUse)
  return mod
}

module.exports = arkts
