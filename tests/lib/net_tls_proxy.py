#!/usr/bin/env python3
"""TLS in front of a plain WebSocket server on this machine.

    tests/lib/net_tls_proxy.py <listen port> <target port> <cert.pem> <key.pem>

wss://localhost:<listen port> then reaches ws://127.0.0.1:<target port>. This is what a tunnel does for the match
server (it ends the TLS and passes the bytes on), so the wss:// path of the client can be checked with no tunnel,
no account and no packet leaving the machine (tests/suites/net_tls.gd, tools/net_web_check.sh). It listens on
127.0.0.1 only. Standard library only. Not for real hosting: a real host ends TLS in its own front door.
"""
import asyncio
import ssl
import sys


async def pipe(reader, writer):
    try:
        while True:
            data = await reader.read(65536)
            if not data:
                break
            writer.write(data)
            await writer.drain()
    except (OSError, ssl.SSLError, asyncio.IncompleteReadError):
        pass
    finally:
        try:
            writer.close()
        except OSError:
            pass


async def main():
    listen_port, target_port, cert, key = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3], sys.argv[4]
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(cert, key)

    async def handle(reader, writer):
        try:
            up_reader, up_writer = await asyncio.open_connection("127.0.0.1", target_port)
        except OSError:
            writer.close()
            return
        await asyncio.gather(pipe(reader, up_writer), pipe(up_reader, writer))

    server = await asyncio.start_server(handle, "127.0.0.1", listen_port, ssl=ctx)
    print("tls proxy: wss://localhost:%d -> ws://127.0.0.1:%d" % (listen_port, target_port), flush=True)
    async with server:
        await server.serve_forever()


if __name__ == "__main__":
    if len(sys.argv) != 5:
        sys.exit(__doc__)
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
