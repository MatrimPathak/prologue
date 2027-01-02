#!/usr/bin/env python3
"""Serves a page that shows a run of tool/test_all.py while it goes.

    python3 tool/test_live.py [another repository's build/test-report ...]

Open http://localhost:8790. It follows whichever app's run started last. Only
this computer can open it.
"""
import json, os, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

ROOT = Path(__file__).resolve().parent.parent
OUTS = [ROOT / json.loads((ROOT / 'tool' / 'test_all.json').read_text())['out'], *map(Path, sys.argv[1:])]
PORT = int(os.environ.get('PORT', 8790))


class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        url = urlparse(self.path)
        if url.path == '/':
            return self.answer('text/html; charset=utf-8', (ROOT / 'tool' / 'test_live.html').read_bytes())
        if url.path != '/live':
            return self.send_error(404)
        files = [f for f in (o / 'live.jsonl' for o in OUTS) if f.exists()]
        if not files:
            return self.answer('application/json', b'{"run":null,"at":0,"lines":[]}')
        file = max(files, key=lambda f: f.stat().st_mtime)
        ask = parse_qs(url.query)
        with open(file, 'rb') as f:
            run = json.loads(f.readline() or b'{}').get('run')
            # Another run than the page follows: from its start.
            f.seek(int(ask['at'][0]) if ask.get('run') == [str(run)] else 0)
            text = f.read()
            text = text[:text.rfind(b'\n') + 1]
            at = (int(ask['at'][0]) if ask.get('run') == [str(run)] else 0) + len(text)
        self.answer('application/json', b'{"run":%s,"at":%d,"lines":[%s]}' % (
            json.dumps(run).encode(), at, b','.join(text.splitlines())))

    def answer(self, kind, body):
        self.send_response(200)
        self.send_header('Content-Type', kind)
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


if __name__ == '__main__':
    print(f'http://localhost:{PORT}', flush=True)
    ThreadingHTTPServer(('127.0.0.1', PORT), Page).serve_forever()
