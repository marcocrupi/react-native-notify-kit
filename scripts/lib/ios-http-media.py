"""Loopback HTTP regression suite. Run via scripts/test-ios-http-media.sh."""
import base64
import collections
import concurrent.futures
import gzip
import hashlib
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import struct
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
INVALID = {'html': b'<html>error</html>', 'json': b'{"error":401}', 'plain': b'failure',
           'random': bytes(range(128)), 'header': PNG[:33], 'truncated': PNG[:48]}
RANGES = {'prefix': 'bytes 0-81/100', 'middle': 'bytes 4-85/100', 'tail': 'bytes 4-85/86',
          'unknown': 'bytes 0-81/*', 'absent': None, 'inverted': 'bytes 8-2/82',
          'pastEnd': 'bytes 0-82/82', 'length': 'bytes 0-79/80',
          'unit': 'items 0-81/82', 'malformed': 'bytes 0-81/82x',
          'overflow': 'bytes 0-81/18446744073709551698', 'multipart': 'bytes 0-81/82',
          'full': 'ByTeS 00-081/082', 'shortChunk': 'bytes 0-82/83'}
STATUS.update({key: 200 for key in (*INVALID, 'chunked', 'noLength', 'compressed', 'noMime',
                                    'wrongMime', 'wrongExt', 'noExt')})
STATUS.update({key: 206 for key in (*RANGES, 'compressedFull', 'compressedPrefix')})
STATUS.update(unsatisfied=416, redirectPrefix=302, audio=200, htmlWav=200, htmlMovie=200,
              jsonWav=200, plainMovie=200, fullChunk=206, encodedChunk=206)
WAV = struct.pack('<4sI4s4sIHHIIHH4sI', b'RIFF', 116, b'WAVE', b'fmt ', 16, 1, 1, 8000, 8000,
                  1, 8, b'data', 80) + bytes([128]) * 80
(BUILD / 'fixture.wav').write_bytes(WAV)
RANGES.update(fullChunk='bytes 0-81/82')
REDIRECT['redirectPrefix'] = 'prefix'
RECEIPTS = collections.defaultdict(list)
STOP_WRITING = threading.Event()
AV_ERRORS = {name + kind: payload for kind in ('Movie', 'Wav') for name, payload in (
    ('tiny', b'\0'), ('binary', bytes(range(128))),
    ('long', b'<html>' + b'error' * 3400 + b'</html>'))}
STATUS.update({key: 200 for key in AV_ERRORS})


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        _, case, route, _ = self.path.split('/')
        if route in ('cancel', 'stall'):
            RECEIPTS[case].append({'route': route, 'action': 'withhold headers'})
            if route == 'cancel':
                (BUILD / case / 'started').touch()
            time.sleep(27)
            return
        body, mime = INVALID.get(route, PNG), 'image/png'
        started = time.monotonic()
        if route == 'midCancel':
            self.send_response(200)
            block = PNG * 2048
            self.send_header('Content-Length', str(len(block) * 2))
            self.send_header('Content-Type', mime)
            self.end_headers()
            self.wfile.write(block)
            RECEIPTS[case].append(dict(route=route, status=200, declared=len(block)*2,
                                       bytes=len(block), range_request=self.headers.get('Range')))
            STOP_WRITING.wait(25)
            return
        extra = {}
        if route in ('audio', 'htmlWav', 'jsonWav'):
            body = WAV if route == 'audio' else INVALID['json' if route == 'jsonWav' else 'html']
            mime = 'audio/wav'
        if route in ('htmlMovie', 'plainMovie'):
            body, mime = INVALID['plain' if route == 'plainMovie' else 'html'], 'video/mp4'
        if route in AV_ERRORS:
            body = AV_ERRORS[route]
            mime = 'audio/wav' if route.endswith('Wav') else 'video/mp4'
        if route == 'wrongMime':
            mime = 'text/html'
        if route == 'multipart':
            mime = 'multipart/byteranges; boundary=example'
        if route.startswith('compressed') or route == 'encodedChunk':
            body = gzip.compress(body, mtime=0)
            extra['Content-Encoding'] = 'gzip'
            if route != 'compressed':
                total = len(body) + int(route == 'compressedPrefix')
                extra['Content-Range'] = f'bytes 0-{len(body)-1}/{total}'
        if RANGES.get(route):
            extra['Content-Range'] = RANGES[route]
        if route == 'unsatisfied':
            extra['Content-Range'] = 'bytes */82'
        chunked = route in ('chunked', 'shortChunk', 'fullChunk', 'encodedChunk')
        if chunked:
            self.protocol_version = 'HTTP/1.1'
            extra.update({'Transfer-Encoding': 'chunked', 'Connection': 'close'})
            self.close_connection = True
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
        if route != 'noMime':
            extra['Content-Type'] = mime
        filename = {'wrongExt': 'asset.jpg', 'noExt': 'asset'}.get(route, 'asset.png')
        if mime in ('audio/wav', 'video/mp4'):
            filename = 'asset.wav' if mime == 'audio/wav' else 'asset.mp4'
        extra['Content-Disposition'] = f'inline; filename="{filename}"'
        if not chunked and route not in ('empty204', 'noLength'):
            extra['Content-Length'] = str(length)
        if route in REDIRECT:
            extra['Location'] = f'/{case}/{REDIRECT[route]}/asset.png'
        if route == 'partial':
            extra['Content-Range'] = f'bytes 0-{len(body)-1}/{len(body)}'
        for key, value in extra.items():
            self.send_header(key, value)
        receipt = dict(route=route, status=STATUS[route], headers=extra, bytes=len(body),
                       sha256=hashlib.sha256(body).hexdigest(),
                       range_request=self.headers.get('Range'))
        RECEIPTS[case].append(receipt)
        self.end_headers()
        if chunked:
            self.wfile.write(f'{len(body):x}\r\n'.encode() + body + b'\r\n0\r\n\r\n')
        else:
            self.wfile.write(body)
        receipt['write_ms'] = round((time.monotonic() - started) * 1000, 3)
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


def reliability_cases():
    for mode in ('local', 'nse'):
        for route in (*INVALID, *AV_ERRORS, *RANGES, 'encodedChunk', 'audio', 'htmlWav', 'htmlMovie',
                      'jsonWav', 'plainMovie', 'unsatisfied', 'redirectPrefix', 'compressedPrefix',
                      'compressedFull', 'chunked', 'noLength', 'compressed', 'noMime',
                      'wrongMime', 'wrongExt', 'noExt'):
            valid = int(route in ('full', 'fullChunk', 'audio', 'compressedFull', 'chunked', 'noLength', 'compressed',
                                  'noMime', 'wrongMime', 'wrongExt', 'noExt'))
            # The sync resolver already requires a suggested extension. Only the NSE
            # has a MIME fallback when the suggested filename lacks one.
            if route == 'noExt' and mode == 'local':
                valid = 0
            yield mode, route, route, '', valid, int(mode == 'local' and valid)
    for mode in ('trigger', 'rolling', 'local'):
        for route in ('html', 'prefix'):
            yield mode, 'mixed-' + route, 'ok', route, 2, 2
    for mode in ('bounded', 'avatar'):
        for route in ('html', 'truncated', 'prefix', 'audio'):
            yield mode, 'badSender-' + route, route, 'ok', 2, 1
            yield mode, 'badGroup-' + route, 'ok', route, 1, 1
    for timing in ('Before', 'At', 'After'):
        accepted = int(timing == 'Before')
        yield 'nse', 'deadline' + timing, 'ok', '', accepted, 0
        yield 'bounded', 'deadline' + timing, 'ok', 'ok', accepted * 3, accepted
    yield 'nse', 'deadlineDelivered', 'ok', '', 0, 0
    for name, sender, group in (('Shared', 'ok', 'ok'), ('Distinct', 'ok', 'generic'),
                                ('Local', 'file', 'ok')):
        yield 'intent', 'expire' + name, sender, group, 0, 0
    yield 'bounded', 'deadlineAbandoned', 'ok', 'ok', 0, 0
    yield 'sync', 'midCancel', 'midCancel', '', 0, 0
    yield 'local', 'afterClose', 'ok', '', 1, 1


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
    if name == 'midCancel':
        STOP_WRITING.set()
    elapsed = round(time.monotonic() - start, 3)
    receipts = RECEIPTS[case]
    routes = [first] if first and first not in LOCAL and name != 'collision' else []
    if name.startswith('mixed'):
        routes.extend([second, first])
    if mode in ('avatar', 'bounded', 'intent') and first != second:
        routes.append(second)
    if first in REDIRECT:
        routes.append(REDIRECT[first])
    contents = [p for p in cache.iterdir() if p.name not in ('started', 'probe')]
    def matches(p):
        if name == 'audio':
            return p.suffix == '.wav' and p.read_bytes() == WAV
        return (p.suffix == '.png' or name == 'wrongExt') and p.read_bytes() == PNG

    ok = (process.returncode == 0 and SAMPLE.read_bytes() == PNG and len(contents) == files
          and all(matches(p) for p in contents)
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
    assert len(rows) == 83
    if '--b01' not in sys.argv:
        rows.extend(reliability_cases())
    if '--lifecycle' in sys.argv:
        rows = [r for r in rows if r[1].startswith('deadline') or
                r[1] in ('midCancel', 'afterClose', 'cancel', 'write', 'close', 'ordering')]
    if '--review' in sys.argv:
        rows = [r for r in rows if r[1] in AV_ERRORS or r[0] == 'intent' or r[1] in ('audio','ok')]
    if '--av' in sys.argv:
        rows = [r for r in rows if r[1] in ('ok', 'audio', 'htmlWav', 'htmlMovie', 'plainMovie',
                                             'jsonWav', 'badSender-audio', 'badGroup-audio')]
    if '--witness' in sys.argv:
        rows = [r for r in rows if r[0] == 'intent' or r[1] in ('ok', 'png404', 'html', 'prefix', 'avatarNilOne',
                                             'badSender-html', 'partial', 'deadlineAt',
                                             'deadlineBefore', 'deadlineDelivered', 'deadlineAbandoned')]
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
