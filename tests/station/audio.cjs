const { spawn } = require('node:child_process')
const assert = require('node:assert/strict')
const { createHash } = require('node:crypto')
const bridge = require('./loopback.cjs')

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
  const connection = bridge()
  try {
    const url = await connection.loop.open(source, version, client)
    await decode(url)
    assert.ok(connection.bytes() > 0 && connection.loop.current.complete(), 'incomplete audio')
    assert.equal(connection.loop.failure, undefined)
    console.log('Decoded', source.kind, connection.bytes(), 'bytes')
  } finally {
    connection.close()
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
