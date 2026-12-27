const { spawn } = require('node:child_process')
const http = require('node:http')
const assert = require('node:assert/strict')
const { randomUUID, createHash } = require('node:crypto')
const { MediaStream } = require('../../.cache/tests/Media')

function decode(input, data) {
  return new Promise((resolve, reject) => {
    const proc = spawn(process.env.FFMPEG, [
      '-hide_banner', '-v', 'error', '-xerror', '-nostdin', '-protocol_whitelist', 'http,tcp,pipe,crypto',
      '-i', input, '-map', '0:a:0', '-f', 'null', '-'
    ], { timeout: 45000, stdio: ['pipe', 'ignore', 'pipe'] })
    let errors = ''
    proc.stderr.on('data', bytes => { errors = (errors + bytes).slice(-250) })
    proc.on('close', code => code === 0 ? resolve() : reject(new Error('FFmpeg ' + code + ' ' + errors)))
    proc.on('error', reject)
    proc.stdin.on('error', reject)
    proc.stdin.end(data)
  })
}

async function streamAudio(source, version, client) {
  let stream
  let count = 0
  const bridge = http.createServer((req, res) => {
    if (!stream) return res.writeHead(404).end()
    stream.serve({ path: req.url, range: req.headers.range, method: req.method }, {
      active: () => !res.destroyed,
      async headers(status, mime, length, range) {
        const h = { 'Content-Type': mime, 'Content-Length': length, Connection: 'close', 'Accept-Ranges': 'bytes' }
        if (range) h['Content-Range'] = range
        res.writeHead(status, h)
      },
      async write(data) {
        count += data.byteLength
        res.write(Buffer.from(data))
      }
    }).then(() => res.end()).catch(() => res.destroy())
  })
  await new Promise((resolve, reject) => {
    bridge.on('error', reject)
    bridge.listen(0, '127.0.0.1', resolve)
  })
  try {
    const host = '127.0.0.1:' + bridge.address().port
    stream = new MediaStream(source, version, client, host, randomUUID(), s => new TextEncoder().encode(s).buffer)
    await decode('http://' + host + stream.path)
    assert.ok(count > 0 && stream.complete(), 'incomplete audio')
    console.log('Decoded', source.kind, count, 'bytes')
  } finally {
    stream?.stop()
    bridge.close()
  }
}

class Disk {
  files = new Map()
  async bytes(k) { return this.files.get(k)?.length ?? 0 }
  async append(k, pos, data) {
    const prefix = pos ? this.files.get(k) : Buffer.alloc(0)
    assert.equal(prefix.length, pos)
    this.files.set(k, Buffer.concat([prefix, Buffer.from(data)]))
  }
  async remove(k) { this.files.delete(k) }
  async digest(k) { return createHash('sha256').update(this.files.get(k)).digest('hex') }
  async free() { return 2 ** 30 }
}

module.exports = { streamAudio, decode, Disk }
