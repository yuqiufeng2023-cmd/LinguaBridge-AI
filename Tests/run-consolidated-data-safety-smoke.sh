#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -O -strict-concurrency=complete -warnings-as-errors LinguaBridge/{API,PhraseTools,Backup,HistoryTools}.swift Tests/ConsolidatedDataSafetySmoke.swift -o "$work/smoke"
python3 - "$work/smoke" <<'PY'
import http.server, subprocess, sys, threading, time
class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    def log_message(self, *_): pass
    def do_GET(self):
        data=b'0123456789'; status=200
        if self.path=='/limit': data=b'x'*32
        elif self.path=='/large': data=b'x'*128
        elif self.path=='/overload': status=503; data=b'x'*70000
        elif self.path=='/rejected': status=401; data=b'x'*70000
        elif self.path=='/redirect': status=302; data=b''
        elif self.path=='/slow': time.sleep(2)
        self.send_response(status)
        if status==302: self.send_header('Location','/ok')
        self.send_header('Transfer-Encoding','chunked'); self.end_headers()
        try:
            for i in range(0,len(data),4096):
                chunk=data[i:i+4096]; self.wfile.write(f'{len(chunk):x}\r\n'.encode()+chunk+b'\r\n'); self.wfile.flush()
            self.wfile.write(b'0\r\n\r\n'); self.wfile.flush()
        except (BrokenPipeError,ConnectionResetError): pass
with http.server.ThreadingHTTPServer(('127.0.0.1',0), Handler) as server:
    thread=threading.Thread(target=server.serve_forever,daemon=True); thread.start()
    try: subprocess.run([sys.argv[1],f'http://127.0.0.1:{server.server_port}'],check=True,timeout=40)
    finally: server.shutdown(); thread.join()
PY
