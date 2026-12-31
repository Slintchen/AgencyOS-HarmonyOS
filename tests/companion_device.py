"""Same disposable KP in desktop Chromium and one isolated HarmonyOS ArkWeb.

Run python -B tests/companion_device.py with Python Playwright + its Chromium.
Set AGENCYOS_ROOT to the absolute checkout with matching built apps/web/dist.
Start a fresh sibling AgencyOS-Mobile fixture. Before running, manually verify
HDC forwarding: device 5378 -> host 5378, host 15379 -> this debug HAP's ArkWeb.
Leave only its signed-out USB /mobile page open. No device commands, native
back gesture, pairing or playback tests. Only the new desktop browser is closed.
"""
import argparse
import json
import mimetypes
import os
import re
import traceback
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import unquote, urlsplit
from uuid import UUID, uuid4

from playwright.sync_api import expect, sync_playwright

import device as d


TIMEOUT = 12000


def fixture():
    root = Path(os.environ['AGENCYOS_ROOT'])
    d.require(root.is_absolute(), 'Set an absolute AGENCYOS_ROOT')
    dist = (root / 'apps/web/dist').resolve(strict=True)
    d.require((dist / 'index.html').is_file(), 'Build matching desktop Web assets first')
    info = json.loads(d.READY.read_text(encoding='utf-8'))
    started = datetime.fromisoformat(info['startedAt'].replace('Z', '+00:00'))
    age = (datetime.now(timezone.utc) - started).total_seconds()
    d.require(0 <= age < 1800, 'Expected a fresh shared fixture')
    room = info['roomPath']
    table = str(UUID(room.rsplit('/', 1)[-1]))
    d.require(room == '/coc/rooms/' + table, 'Invalid fixture room')
    kp = info['kp']
    d.require(re.fullmatch(r'[0-9a-f]{16}@studio\.test', kp['email']) and
              re.fullmatch(r'[0-9a-f]{24}', kp['password']), 'Expected a disposable fixture KP')
    return dist, info, table


def arkweb(pw):
    targets = [t for t in d.request(15379, '/json/list') if t['type'] == 'page']
    homes = (d.HOME, d.HOME + '/')
    d.require(len(targets) == 1 and targets[0]['url'] in homes, 'Expected only the USB login page')
    # Do not let CDP discovery supply a remote browser address or follow a redirect.
    ws = urlsplit(d.request(15379, '/json/version')['webSocketDebuggerUrl'])
    d.require(ws.scheme == 'ws' and ws.netloc in ('127.0.0.1:15379', 'localhost:15379') and
              ws.path.startswith('/devtools/browser') and not ws.query and not ws.fragment,
              'Unexpected forwarded ArkWeb debugger address')
    browser = pw.chromium.connect_over_cdp('ws://127.0.0.1:15379' + ws.path,
                                          no_defaults=True, timeout=8000)
    context, = browser.contexts
    page, = context.pages
    d.require(page.url in homes, 'USB page changed before attachment')
    d.guard(page)
    d.require(not context.service_workers, 'Expected an isolated page without service workers')
    return page


def restrict(page, table, violations, dist=None, packaged=None):
    """Keep ArkWeb's bundled UI; only the desktop needs a local static file handler."""
    allowed = {'/api/v1/auth/login', '/api/v1/auth/logout',
               f'/api/v1/coc7/scenarios/{table}/messages/updates'}  # read-only message polling
    if dist is not None:
        allowed.update((f'/api/v1/coc7/scenarios/{table}/messages',
                        f'/api/v1/tables/{table}/tactical'))

    def route_request(route):
        req = route.request
        path = urlsplit(req.url).path
        if not req.url.startswith(d.ORIGIN + '/'):
            violations.append('non-fixture HTTP')
            return route.abort()
        if path.startswith('/socket.io/'):
            return route.continue_()
        if req.method not in ('GET', 'HEAD', 'OPTIONS') and not (req.method == 'POST' and path in allowed):
            violations.append('unexpected desktop write' if dist else 'unexpected ArkWeb write')
            return route.abort()
        if packaged is not None:
            return packaged(route)
        if dist is None or path.startswith('/api/'):
            return route.continue_()
        path = '/index.html' if req.is_navigation_request() else unquote(path)
        if '\\' in path or ':' in path or '..' in path.split('/') or '\x00' in path:
            return route.fulfill(status=404)
        asset = (dist / path.lstrip('/')).resolve()
        if not asset.is_relative_to(dist) or not asset.is_file():
            return route.fulfill(status=404)
        mime = 'text/javascript' if path.endswith('.js') else mimetypes.guess_type(path)[0]
        return route.fulfill(path=asset, content_type=mime or 'application/octet-stream')

    def route_socket(ws):
        if ws.url.startswith('ws://127.0.0.1:5378/socket.io/'):
            ws.connect_to_server()
        else:
            violations.append('non-fixture WebSocket')
            ws.close()

    page.set_default_timeout(TIMEOUT)
    page.context.route('**/*', route_request)
    page.context.route_web_socket('**/*', route_socket)
    page.on('pageerror', lambda _: violations.append('page error'))


def post(page, path, button):
    with page.expect_response(lambda r: r.request.method == 'POST' and
                              r.url == d.ORIGIN + '/api/v1' + path) as result:
        button.click()
    d.require(result.value.ok, f'{path}: HTTP {result.value.status}')


def prepare_login(page):
    expect(page.locator('button.os-enter')).to_be_visible(timeout=TIMEOUT)
    d.require(page.evaluate('location.origin') == d.ORIGIN, 'Unexpected login origin')
    if page.locator('.auth-cookie-consent').is_visible():
        page.get_by_text('不允许', exact=True).click()
    for option in ('记住我', '保持登录'):
        page.get_by_label(option, exact=True).uncheck()


def send_message(pc, table):
    text = '雾港灯号 ' + uuid4().hex[:10]
    form = pc.locator('.abyss-composer')
    form.locator('textarea').fill(text)
    post(pc, f'/coc7/scenarios/{table}/messages', form.get_by_label('发送消息'))
    expect(pc.locator('[data-m2-feed]').get_by_text(text, exact=True)).to_have_count(1)
    return text


def choose(phone, mode):
    picker = phone.locator('dialog.companion-picker[open]')
    d.click(picker.locator(f'button[data-mode="{mode}"]'))
    expect(picker).to_have_count(0)
    shell = phone.locator(f'section.companion-shell[data-mode="{mode}"]')
    expect(shell).to_be_visible()
    expect(shell).to_have_attribute('data-locked', 'true')
    return shell


def check_round(board, number):
    expect(board).to_have_attribute('data-round', str(number), timeout=TIMEOUT)
    label = board.locator('.companion-map-scene').get_by_text(re.compile(rf'第\s*{number}\s*回合'))
    expect(label).to_be_visible()
    expect(label).to_be_in_viewport()


def companion(pc, phone, table):
    pc.locator('.cb-map-tab[title="拉出调查沙盘"]').click()
    expect(pc.get_by_label('调查沙盘场景')).to_have_value('pier')
    panel = pc.locator('.tw-investigation .tw-panel')
    heading = panel.locator('h3').filter(has_text=re.compile(r'第\s*\d+\s*回合'))
    current = int(re.search(r'第\s*(\d+)', heading.inner_text()).group(1))
    document = phone.evaluate_handle('document')
    d.click(phone.locator('.m2-bar .companion-launch'))
    shell = choose(phone, 'map')
    expect(shell.locator('.companion-lock')).to_have_attribute('aria-pressed', 'true')
    board = shell.locator('.companion-map[data-locked="true"][data-scene="pier"]')
    check_round(board, current)
    canvas = board.get_by_label('战棋地图画布')
    expect(canvas).to_be_visible()
    d.shot(shell, 'companion-before')
    # Probe the investigator at (3, 2) on the fixture's centred 8 x 6 grid.
    box = canvas.bounding_box()
    width, height = box['width'], box['height']
    cell = min(72, (width - 36) // 8, (height - 36) // 6)
    d.require(cell > 0, 'Map canvas too small')
    point = {'x': width / 2 - cell / 2, 'y': height / 2 - cell / 2}
    d.guard(phone)
    canvas.click(position=point)
    canvas.drag_to(canvas, source_position=point, target_position={**point, 'y': point['y'] + cell})
    expect(shell).to_have_attribute('data-locked', 'true')
    post(pc, f'/tables/{table}/tactical', panel.get_by_role('button', name='下一回合', exact=True))
    expect(heading).to_contain_text(re.compile(rf'第\s*{current + 1}\s*回合'))
    check_round(board, current + 1)
    d.require(document.evaluate('doc => doc === document'), 'ArkWeb reloaded during map update')
    document.dispose()
    expect(shell).to_have_attribute('data-locked', 'true')
    d.shot(shell, 'companion-synced')
    d.click(shell.get_by_label('切换副屏'))
    keeper = choose(phone, 'keeper')
    expect(phone.locator('.companion-map')).to_have_count(0)
    expect(keeper.locator('.keeper-screen')).to_contain_text('铁窗外', timeout=TIMEOUT)
    d.click(keeper.get_by_label('退出副屏'))
    expect(phone.locator('section.companion-shell, dialog.companion-picker[open]')).to_have_count(0)
    pc.get_by_title('收起调查沙盘', exact=True).click()
    expect(panel).not_to_be_visible()
    print(f'Companion displayed round {current} -> {current + 1} without reload; keeper and UI exit passed')


def run(pc, phone, info, table):
    path = d.ORIGIN + info['roomPath']
    pc.goto(d.ORIGIN + '/login')
    prepare_login(pc)
    for name in ('email', 'password'):
        pc.locator(f'[name={name}]').fill(info['kp'][name])
    post(pc, '/auth/login', pc.locator('button.os-enter'))
    pc.wait_for_url(d.ORIGIN + '/workspace')
    pc.goto(path)
    expect(pc.locator('.abyss-field-header')).to_contain_text('守密人')
    expect(pc.locator('.abyss-chat.m2-room')).to_have_count(0)
    expect(pc.locator('[data-m2-feed]')).to_contain_text('远处传来一声短哨', timeout=TIMEOUT)
    d.guard(phone)
    prepare_login(phone)
    feed = d.enter_room(phone, info)
    expect(pc).to_have_url(path)
    message = feed.get_by_text(send_message(pc, table), exact=True)
    expect(message).to_have_count(1, timeout=TIMEOUT)
    companion(pc, phone, table)
    expect(phone).to_have_url(path)
    expect(message).to_have_count(1)
    expect(message).to_be_visible()
    d.click(phone.get_by_label('返回手机首页'))
    d.click(phone.locator('.mob-nav a[href="/mobile/me"]'))
    d.guard(phone)
    post(phone, '/auth/logout', phone.get_by_role('button', name='退出登录', exact=True))
    expect(phone.locator('button.os-enter')).to_be_visible()
    d.guard(phone)
    send_message(pc, table)  # Revoking the phone session must not revoke the desktop one.
    pc.goto(d.ORIGIN + '/workspace')
    post(pc, '/auth/logout', pc.get_by_text('退出登录', exact=True))
    expect(pc.locator('button.os-enter')).to_be_visible()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--archive', type=Path, help='Use two isolated Chromium browsers instead of a device')
    hap = parser.parse_args().archive
    dist, info, table = fixture()
    violations = []
    from contextlib import ExitStack
    with sync_playwright() as pw, ExitStack() as stack:
        if hap:
            from companion_ui import serve_hap, ZipFile
            archive = stack.enter_context(ZipFile(hap))
            mock = pw.chromium.launch()
            stack.callback(mock.close)
            phone = mock.new_page(viewport={'width': 380, 'height': 772}, is_mobile=True,
                                  has_touch=True, service_workers='block')
            d.OUT = d.ROOT / '.runtime/rehearsal/dual'
            print('HAP in Chromium only; no HDC or ArkWeb', flush=True)
            restrict(phone, table, violations, packaged=serve_hap(archive))
            phone.goto(d.HOME)
        else:
            phone = arkweb(pw)
            restrict(phone, table, violations)
        browser = pw.chromium.launch()
        try:
            pc = browser.new_page(viewport={'width': 1536, 'height': 960}, service_workers='block')
            restrict(pc, table, violations, dist)
            run(pc, phone, info, table)
            d.require(not violations, 'Unexpected activity: ' + ', '.join(sorted(set(violations))))
        finally:
            browser.close()
    print('HarmonyOS companion passed: same KP, single message, read-only sync and independent logout')


if __name__ == '__main__':
    try:
        main()
    except Exception as exc:
        # Playwright call logs can contain fixture login fields. Never print them.
        for frame in traceback.extract_tb(exc.__traceback__):
            if Path(frame.filename).parent == Path(__file__).resolve().parent:
                print(Path(frame.filename).name, frame.lineno, frame.name)
        detail = str(exc) if type(exc) is RuntimeError else type(exc).__name__
        raise SystemExit('HarmonyOS companion failed: ' + detail) from None
