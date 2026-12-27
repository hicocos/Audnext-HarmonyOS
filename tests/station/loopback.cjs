const net = require('node:net')
const { randomUUID } = require('node:crypto')
const assert = require('node:assert/strict')
const arkts = require('../arkts.cjs')

const utf8 = value => new TextEncoder().encode(value)
const decode = data => new TextDecoder().decode(data)
const network = { utf8, decode, randomId: randomUUID }

// Map the SDK's TCP socket callbacks to real Node TCP sockets. The application
// parses each HTTP request and emits all HTTP headers and payload bytes.
function bridge() {
  let bytes = 0
  const servers = new Set()
  function peer(socket) {
    assert.equal(socket.remoteAddress, '127.0.0.1')
    return {
      on(event, callback) {
        if (event !== 'message') return socket.on(event, callback)
        socket.on('data', chunk => {
          const deliver = part => callback({
            message: part.buffer.slice(part.byteOffset, part.byteOffset + part.byteLength),
            remoteInfo: {address: socket.remoteAddress}
          })
          // Deliberately split the request line between socket notifications.
          deliver(chunk.subarray(0, 3))
          if (chunk.length > 3) deliver(chunk.subarray(3))
        })
      },
      send({data}) {
        if (data instanceof ArrayBuffer) bytes += data.byteLength
        return new Promise((resolve, reject) => {
          socket.write(Buffer.from(data), error => error ? reject(error) : resolve())
        })
      },
      async close() { socket.end() }
    }
  }

  const socket = {
    constructTCPSocketServerInstance() {
      const server = net.createServer()
      servers.add(server)
      const eventName = e => e === 'connect' ? 'connection' : e
      return {
        on(event, callback) {
          server.on(eventName(event), event === 'connect' ? connection => callback(peer(connection)) : callback)
        },
        off(event) { server.removeAllListeners(eventName(event)) },
        listen({address, port, family}) {
          assert.deepEqual([address,port,family],['127.0.0.1',0,1])
          return new Promise((resolve, reject) => {
            server.once('error', reject)
            server.listen(port, address, resolve)
          })
        },
        async getLocalAddress() { return server.address() }
      }
    }
  }
  const {Loopback} = arkts('platform/Loopback', {'@kit.NetworkKit': {socket}, './Network':network})
  const loop = new Loopback()
  return {loop, bytes:()=>bytes, close() {loop.destroy(); for (const server of servers) server.close()}}
}
module.exports = bridge
