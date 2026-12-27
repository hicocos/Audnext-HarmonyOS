const { randomUUID, createHash } = require('node:crypto')
const arkts = require('./arkts.cjs')

// Provide the OS APIs, keeping the actual RCP request construction, response
// assembly, secure-store selectors and credential serialization under test.
module.exports = function bindings(wire) {
  const secrets = new Map(), requests = []
  const asset = {
    Tag: {ALIAS:1, SECRET:2, ACCESSIBILITY:3, SYNC_TYPE:4, CONFLICT_RESOLUTION:5, RETURN_TYPE:6},
    Accessibility: {DEVICE_FIRST_UNLOCKED:1}, SyncType: {NEVER:0}, ConflictResolution:{OVERWRITE:1},
    ReturnType:{ALL:1}, ErrorCode:{NOT_FOUND:100},
    async add(fields) { secrets.set(Buffer.from(fields.get(1)).toString(), fields) },
    async query(fields) {
      const hit = secrets.get(Buffer.from(fields.get(1)).toString())
      if (!hit) throw Object.assign(new Error('missing'),{code:100})
      return [hit]
    },
    async remove(fields) { secrets.delete(Buffer.from(fields.get(1)).toString()) }
  }
  const cryptoFramework = {
    createMd: algorithm => {
      const hash = createHash(algorithm)
      return {updateSync: part => hash.update(part.data), digestSync: () => ({data:hash.digest()})}
    }
  }
  const util = {
    TextEncoder: class { encodeInto(s) { return new TextEncoder().encode(s) } },
    TextDecoder: { create: encoding => ({decodeToString:data=>new TextDecoder(encoding).decode(data)}) },
    generateRandomUUID: cache => randomUUID({disableEntropyCache: !cache})
  }
  const rcp = {
    Request: class {
      constructor(url, method, headers, body) { Object.assign(this,{url, method, headers, body}) }
    },
    createSession() {
      const session = {
        closed:false,
        cancel(request) {request.cancelled=true},
        close() { this.closed=true },
        async fetch(request) {
          requests.push({request,session})
          const {url,method,headers,body} = request
          const result = await wire.send({url,method,headers,body,maxBytes:32*1024*1024})
          for (let i = 0; i < result.data.byteLength; i += 5117) {
            request.destination(result.data.slice(i,i+5117))
            if(request.cancelled) throw new Error('cancelled')
          }
          return {statusCode:result.status, headers:{...result.headers, 'set-cookie':result.setCookies}}
        }
      }
      return session
    }
  }
  const network = arkts('platform/Network', {
    '@kit.RemoteCommunicationKit': {rcp}, '@kit.AssetStoreKit':{asset},
    '@kit.CryptoArchitectureKit': {cryptoFramework}, '@kit.ArkTS': {util}
  })
  return {network,requests,secrets}
}
