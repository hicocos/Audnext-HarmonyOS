const { PublicSite, Client, credentials } = require('../.cache/tests/Site')
const { createHash, randomUUID } = require('node:crypto')
const origin = 'https://books.example'
const api = origin + '/api/v1/'
const timeline = {
  media_version_id: 'v1', duration_ms: 160000,
  tracks: [
    { track_id: 'one', offset_ms: 0, duration_ms: 60000 },
    { track_id: 'two', offset_ms: 60000, duration_ms: 100000 }
  ],
  chapters: [
    { chapter_id: '1', title: '小径', start_ms: 0, end_ms: 77000 },
    { chapter_id: '2', title: '潮汐', start_ms: 77000, end_ms: 160000 }
  ]
}
const point = { media_version_id: 'v1', track_id: 'one', book_ms: 0, track_ms: 0 }
const session = {
  branch_id: 'branch1', session_id: 'session1', initial_base_revision: 7, start_position: point,
  item_id: 'book', device_id: 'device', media_version_id: 'v1', branch_mode: 'progress',
  state: 'active', active_until: new Date(Date.now() + 300000).toISOString(),
  sync_deadline_at: new Date(Date.now() + 86400000).toISOString(), track_selection: true
}
function loginBody(user_id = 'reader') {
  return { device: { device_id: 'device' }, user_id, transport: 'web',
    access_expires_at: new Date(Date.now() + 180000).toISOString(),
    refresh_expires_at: new Date(Date.now() + 7200000).toISOString() }
}
function cookies(suffix = 'a') {
  const tail = '; Max-Age=1800; Secure; HttpOnly; SameSite=Strict'
  return ['__Secure-audiobook-access=access-' + suffix + '; Path=/api/v1' + tail,
    '__Secure-audiobook-refresh=refresh-' + suffix + '; Path=/api/v1/auth/refresh' + tail]
}
function response(body, status = 200, setCookies = [], headers = {}) {
  const data = body instanceof Uint8Array ? body : new TextEncoder().encode(JSON.stringify(body))
  return { status, setCookies, headers, data: data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength) }
}
function fixture(send, id = 'reader') {
  const values = new Map(), requests = []
  const vault = {
    async write(k, v) { values.set(k, v) },
    async read(k) { return values.get(k) },
    async remove(k) { values.delete(k) }
  }
  const net = {
    decode(data) { return new TextDecoder().decode(data) },
    async send(spec) {
      requests.push(spec)
      return send(spec, spec.url.slice(api.length))
    }
  }
  const client = new Client(credentials(origin, loginBody(id), cookies()), net, vault)
  const publicSite = new PublicSite(origin, net, vault)
  return { client, publicSite, values, requests, net, vault }
}
function sha(text) { return createHash('sha256').update(text).digest('hex') }
module.exports = { origin, api, point, timeline, session, loginBody, cookies, response, fixture, sha, randomUUID }

class MemoryStore {
  constructor() { this.data = new Map(); this.index = new Map() }
  key(owner, box, name) { return [owner, box, name].join('\0') }
  read(owner, box, name) {
    const value = this.data.get(this.key(owner, box, name))
    return value === undefined ? undefined : JSON.parse(value)
  }
  list(owner, box, limit, group) {
    const prefix = this.key(owner, box, '')
    const keys = [...this.data.keys()].filter(key => key.startsWith(prefix) &&
      (group === undefined || this.index.get(key)?.group === group)).sort().slice(0, limit)
    return keys.map(key => JSON.parse(this.data.get(key)))
  }
  ranked(owner, box, minimum, limit, offset = 0) {
    const prefix = this.key(owner, box, '')
    return [...this.index.entries()].filter(([k, v]) => k.startsWith(prefix) && v.priority >= minimum)
      .sort(([a,x],[b,y])=>y.priority-x.priority || (a<b?-1:a>b?1:0))
      .slice(offset,limit === undefined ? undefined : offset+limit)
      .map(([key])=>JSON.parse(this.data.get(key)))
  }
  write(owner, box, name, value, priority = 0, group = '') {
    const key = this.key(owner, box, name)
    this.data.set(key, JSON.stringify(value))
    this.index.set(key, {priority,group})
  }
  remove(owner, box, name) {
    this.data.delete(this.key(owner, box, name))
    this.index.delete(this.key(owner, box, name))
  }
  removeBox(owner, box) {
    const prefix = this.key(owner, box, '')
    for (const key of this.data.keys()) {
      if (!key.startsWith(prefix)) continue
      this.data.delete(key)
      this.index.delete(key)
    }
  }
  transaction(action) {
    const before = new Map(this.data)
    const index = new Map(this.index)
    try { action() } catch (e) { this.data = before; this.index = index; throw e }
  }
}
const services = { id: randomUUID, hash: sha, wait: async () => {} }
module.exports.MemoryStore = MemoryStore
module.exports.services = services
