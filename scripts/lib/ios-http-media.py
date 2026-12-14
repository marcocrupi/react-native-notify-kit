"""Loopback HTTP regression suite. Run via scripts/test-ios-http-media.sh."""
import base64
import collections
import concurrent.futures
import hashlib
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import subprocess
import sys
import threading
import time

BUILD = Path(sys.argv[1])
PNG = base64.b64decode(
    'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAAGUlEQVR4nGNQ7Lr/nxLMMGrAqAGjBgwXAwAhu4kfEkE2yAAAAABJRU5ErkJggg==')
SAMPLE = BUILD / 'fixture.png'
SAMPLE.write_bytes(PNG)
LOCAL = {'file': SAMPLE.as_uri(), 'absolute': str(SAMPLE), 'bundle': SAMPLE.name,
         'data': 'data:image/png;base64,' + base64.b64encode(PNG).decode()}
STATUS = {'ok': 200, 'png404': 404, 'html404': 404, 'png500': 500, 'terminal': 302,
          'redirectOK': 302, 'redirect404': 302, 'empty': 200, 'empty204': 204,
          'generic': 200, 'partial': 206, 'last2xx': 299, 'broken': 200, 'oversize': 200}
REDIRECT = {'redirectOK': 'ok', 'redirect404': 'png404'}
RECEIPTS = collections.defaultdict(list)


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        _, case, route, _ = self.path.split('/')
        if route in ('cancel', 'stall'):
            RECEIPTS[case].append({'route': route, 'action': 'withhold headers'})
            if route == 'cancel':
                (BUILD / case / 'started').touch()
            time.sleep(27)
            return
        body, mime = PNG, 'image/png'
        if route == 'html404':
            body, mime = b'<html>missing</html>', 'text/html'
        if route in ('empty', 'empty204'):
            body = b''
        if route == 'generic':
            mime = 'application/octet-stream'
        if route == 'oversize':
            body *= 1024
        length = {'broken': len(body) + 99, 'oversize': 50000001}.get(route, len(body))
        self.send_response(STATUS[route])
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Content-Type', mime)
        self.send_header('Content-Disposition', 'inline; filename="asset.png"')
        if route != 'empty204':
            self.send_header('Content-Length', str(length))
        if route in REDIRECT:
            self.send_header('Location', f'/{case}/{REDIRECT[route]}/asset.png')
        if route == 'partial':
            self.send_header('Content-Range', f'bytes 0-{len(body)-1}/{len(body)}')
        RECEIPTS[case].append(dict(route=route, status=STATUS[route], mime=mime, bytes=len(body),
                                   sha256=hashlib.sha256(body).hexdigest(),
                                   range_request=self.headers.get('Range')))
        self.end_headers()
        self.wfile.write(body)
        if route == 'oversize':
            # Leave the response open. A truncated connection must not cause the fallback.
            time.sleep(27)

    def log_message(self, *args):
        pass


def cases():
    for fault in ('ordering', 'limit', 'write', 'close'):
        yield 'delegate', fault, '', '', 0, 0
    for mode in ('nse', 'local'):
        for route in ('ok', 'png404', 'html404', 'png500', 'redirectOK', 'redirect404',
                      'terminal', 'empty', 'empty204', 'generic', 'partial', 'last2xx',
                      'broken', 'cancel', 'stall', 'file'):
            valid = int(route in ('ok', 'redirectOK', 'generic', 'partial', 'last2xx', 'file'))
            yield mode, route, route, '', valid, int(mode == 'local' and valid and route != 'file')
        for fault in ('missing', 'move', 'factory'):
            yield mode, fault, 'ok', '', 0, 0
    yield 'nse', 'data', 'data', '', 1, 0
    yield 'nse', 'imageOK', 'ok', '', 1, 0
    yield 'nse', 'image404', 'png404', '', 0, 0
    yield 'nse', 'explicit', 'png404', 'ok', 0, 0
    for route in ('absolute', 'bundle', 'file'):
        if route != 'file':
            yield 'local', route, route, '', 1, 0
        yield 'local', 'factory-' + route, route, '', 0, 0
    for mode in ('trigger', 'rolling', 'local'):
        if mode != 'local':
            yield mode, 'ok', 'ok', '', 1, 1
            yield mode, 'png404', 'png404', '', 0, 0
        yield mode, 'mixed', 'ok', 'png404', 2, 2
    for mode in ('avatar', 'bounded'):
        for name, sender, group, mask, files in (
                ('ok', 'ok', 'ok', 3, 1), ('png404', 'png404', 'png404', 0, 0),
                ('sender', 'ok', 'png404', 1, 1), ('group', 'png404', 'ok', 2, 1),
                ('both', 'ok', 'generic', 3, 2), ('empty', 'empty', 'empty204', 0, 0),
                ('avatarNilBoth', 'ok', 'ok', 0, 0), ('avatarNilOne', 'ok', 'ok', 2, 1),
                ('avatarNilDistinct', 'ok', 'generic', 2, 1)):
            yield mode, name, sender, group, mask, files
    for name in ('cancel', 'broken', 'oversize', 'collision', 'png404', 'empty', 'missing'):
        yield 'sync', name, 'ok' if name in ('missing', 'collision') else name, '', 0, 0


def run(row):
    mode, name, first, second, expected, files = row
    case = mode + '-' + name
    cache = BUILD / case
    cache.mkdir()

    def url(route):
        return LOCAL.get(route, f'http://127.0.0.1:{server.server_port}/{case}/{route}/asset.png')

    start = time.monotonic()
    process = subprocess.run([BUILD / 'media', mode, name, cache, url(first), url(second),
                              str(expected)], capture_output=True, text=True, timeout=38)
    elapsed = round(time.monotonic() - start, 3)
    receipts = RECEIPTS[case]
    routes = [first] if first and first not in LOCAL and name != 'collision' else []
    if name == 'mixed':
        routes.extend([second, first])
    if mode in ('avatar', 'bounded') and first != second:
        routes.append(second)
    if first in REDIRECT:
        routes.append(REDIRECT[first])
    contents = [p for p in cache.iterdir() if p.name not in ('started', 'probe')]
    ok = (process.returncode == 0 and SAMPLE.read_bytes() == PNG and len(contents) == files
          and all(p.suffix == '.png' and p.read_bytes() == PNG for p in contents)
          and sorted(r['route'] for r in receipts) == sorted(routes)
          and not any(r.get('range_request') for r in receipts)
          and (name != 'stall' or 24 <= elapsed < 30)
          and (name != 'oversize' or elapsed < 10))
    print('PASS' if ok else 'FAIL', case, json.dumps(dict(
        exit=process.returncode, seconds=elapsed, stdout=process.stdout.strip(),
        stderr=process.stderr.strip(), cache=[p.name for p in contents], http=receipts)), flush=True)
    return ok


if __name__ == '__main__':
    rows = list(cases())
    if '--anchors' in sys.argv:
        rows = [r for r in rows if r[1] in ('ok', 'png404') and r[0] != 'sync']
    with ThreadingHTTPServer(('127.0.0.1', 0), Handler) as server:
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            with concurrent.futures.ThreadPoolExecutor(max_workers=6) as pool:
                results = list(pool.map(run, rows))
        finally:
            server.shutdown()
            worker.join()
    print(f'{sum(results)}/{len(results)} passed')
    sys.exit(0 if all(results) else 1)
