"""Exercise the device scenario against a real packaged UI in desktop Chromium, not ArkWeb."""
import json
import mimetypes
import sys
from pathlib import Path
from urllib.parse import unquote, urlsplit
from zipfile import ZipFile

import device as d


def rehearse(hap):
    d.OUT = d.ROOT / '.runtime/rehearsal'
    info = json.loads(d.READY.read_text(encoding='utf8'))
    with ZipFile(hap) as archive, d.sync_playwright() as pw:
        def handle(route):
            url = urlsplit(route.request.url)
            if not route.request.url.startswith(d.ORIGIN + '/'):
                return route.abort()
            path = unquote(url.path)
            if path.startswith(('/api/', '/socket.io/')):
                return route.continue_()
            if route.request.is_navigation_request() and not path.endswith('.html'):
                path = '/index.html'
            try:
                data = archive.read('resources/rawfile/web' + path)
            except KeyError:
                return route.fulfill(status=404)
            mime = 'text/javascript' if path.endswith('.js') else mimetypes.guess_type(path)[0]
            route.fulfill(status=200, body=data, content_type=mime or 'application/octet-stream')

        browser = pw.chromium.launch()
        page = browser.new_page(viewport={'width': 380, 'height': 772}, has_touch=True, is_mobile=True)
        page.set_default_timeout(7000)
        page.route('**/*', handle)
        page.goto(d.HOME)
        d.guard(page)
        feed = d.enter_room(page, info)
        token = d.request(5378, '/api/v1/auth/login', info['peer'])['data']['token']
        try:
            d.sync_and_roll(page, feed, info, token)
        finally:
            d.request(5378, '/api/v1/auth/logout', {}, token)
        d.tools_and_logout(page)
        browser.close()
        print('Desktop rehearsal passed (not a device result)')


if __name__ == '__main__':
    try:
        rehearse(Path(sys.argv[1]))
    except Exception as exc:
        import traceback
        for entry in traceback.extract_tb(exc.__traceback__):
            if Path(entry.filename).parent == Path(__file__).resolve().parent:
                print(Path(entry.filename).name, entry.lineno, entry.name)
        print(type(exc).__name__, str(exc) if type(exc) is RuntimeError else '')
        sys.exit(1)
