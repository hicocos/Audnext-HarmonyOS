// Node adapters for the production protocol. This helper accepts only a fresh local station.
const assert = require('node:assert/strict')
const { randomBytes, randomUUID } = require('node:crypto')
const fs = require('node:fs')
const https = require('node:https')
const { PublicSite, NetworkError } = require('../../.cache/tests/Site')
const { services } = require('../fixtures.cjs')
const { setTimeout: wait } = require('node:timers/promises')

const origin = process.env.AB_PUBLIC_ORIGIN
assert.match(origin, /^https:\/\/127\.0\.0\.1:\d+$/)
const ca = fs.readFileSync('cert.pem')
const username = 'labreader'
const password = randomBytes(25).toString('base64url')
const keys = new Map()
const vault = {
  async write(id, value) { keys.set(id, value) },
  async read(id) { return keys.get(id) },
  async remove(id) { keys.delete(id) }
}
const wire = {
  online: true,
  loseBatch: false,
  submissions: 0,
  refreshes: 0,
  decode(data) { return new TextDecoder().decode(data) },
  send(spec) {
    assert.equal(new URL(spec.url).origin, origin)
    if (!this.online) throw new NetworkError()
    const post = spec.url === origin + '/api/v1/sync/batches' && spec.method === 'POST'
    if (post) ++this.submissions
    if (spec.url.endsWith('/auth/refresh')) ++this.refreshes
    return new Promise((resolve, reject) => {
      const req = https.request(spec.url, { ca, method: spec.method, headers: spec.headers, timeout: 30000 }, res => {
        const parts = []
        let length = 0
        res.on('error', reject)
        res.on('data', b => {
          length += b.length
          if (length > spec.maxBytes) req.destroy(new Error('oversized response'))
          else parts.push(b)
        })
        res.on('end', () => {
          if (post && this.loseBatch && res.statusCode === 200) {
            this.loseBatch = false
            reject(new NetworkError())
            return
          }
          const bytes = Buffer.concat(parts)
          resolve({
            status: res.statusCode, headers: res.headers, setCookies: res.headers['set-cookie'] ?? [],
            data: bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength)
          })
        })
      })
      req.on('error', reject)
      req.on('timeout', () => req.destroy(new NetworkError()))
      req.end(spec.body instanceof ArrayBuffer ? Buffer.from(spec.body) : spec.body)
    })
  }
}

async function start() {
  const api = new PublicSite(origin, wire, vault)
  const probe = await wire.send({ url: origin + '/api/v1/site', method: 'GET', headers: {}, maxBytes: 65536 })
  assert.equal(JSON.parse(wire.decode(probe.data)).setup_required, true, 'already initialized')
  await api.submit('auth/setup', JSON.stringify({ site_name: 'Lab', username, password }))
  const site = await api.site()
  const client = await api.login(username, password)
  const profile = await client.profile(site)
  try {
    const dir = await client.get('admin/scan-directories?path=')
    await client.json('POST', 'admin/scan-roots', JSON.stringify({
      name: 'Test', path: dir.path, pin: dir.pin, default_group_access: true
    }), randomUUID())
    const libraries = await client.get('libraries?limit=100')
    const job = await client.json('POST', 'jobs', JSON.stringify({
      type: 'scan', mode: 'full', library_id: libraries.items[0].library_id
    }), randomUUID())
    for (let i = 0; i < 120; ++i) {
      const scan = await client.get('jobs/' + job.job_id)
      if (scan.state === 'succeeded') break
      assert.ok(!['failed', 'cancelled'].includes(scan.state), 'scan failed')
      await wait(500)
    }
    // Expire only the local copy of the access expiry. The real refresh endpoint must rotate once.
    client.tokens.accessUntil = 0
    const [page, home] = await Promise.all([
      client.get('items?cards=true&limit=24&include_total=true'), client.get('me/library-home?recent_limit=12')
    ])
    assert.equal(wire.refreshes, 1)
    assert.equal(page.items.length, 1)
    assert.equal(home.counts.readable_items, 1)
    const book = await client.get('items/' + page.items[0].item_id)
    assert.equal(book.timeline.tracks.length, 2)
    assert.equal(book.permissions.play, true)
    assert.equal((await client.artwork(book.cover.url, true)).status, 200)
    return { api, client, profile, site, book }
  } catch (err) {
    await client.disconnect(true).catch(() => {})
    throw err
  }
}

async function finish(api, client, profile) {
  await client.disconnect(true)
  assert.equal(keys.size, 0)
  const second = await api.login(username, password, profile.deviceId)
  assert.equal(second.deviceId, profile.deviceId)
  await second.disconnect(true)
}
async function readerFlow(ctx) {
  await require('./reader.cjs')(ctx, wire, username, password)
}
module.exports = { start, finish, readerFlow, wire, services: { ...services, wait } }
