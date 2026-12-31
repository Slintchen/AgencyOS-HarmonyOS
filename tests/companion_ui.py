"""Exercise a HarmonyOS HAP's companion UI in desktop Chromium, not on an ArkWeb device.

With the sibling AgencyOS-Mobile fixture already running, from the HarmonyOS root:
    python tests/companion_ui.py entry/build/default/outputs/default/entry-default-unsigned.hap
"""
import argparse
import json
import mimetypes
from pathlib import Path
import re
import runpy
import time
import traceback
from urllib.parse import unquote, urlsplit
from zipfile import ZipFile

from playwright.sync_api import expect, sync_playwright

import device as d


shared = runpy.run_path(str(d.ROOT.parent / 'AgencyOS-Mobile/tests/apk_ui.py'))
OUT = d.ROOT / '.runtime/rehearsal/companion'
SHELL = 'section.companion-shell'
PICKER = 'dialog.companion-picker[open]'
PUBLIC = ('map', 'sheet', 'clues', 'combat', 'dice')


def serve_hap(archive):
    root = shared['web_root'](archive)
    d.require(('/' + root).endswith('/resources/rawfile/web'), 'Expected HAP rawfile web assets')

    def handle(route):
        url = urlsplit(route.request.url)
        if f'{url.scheme}://{url.netloc}' != d.ORIGIN:
            return route.abort()
        path = unquote(url.path)
        if path.startswith(('/api/', '/socket.io/')):
            return route.continue_()
        if route.request.is_navigation_request() and not path.endswith('.html'):
            path = '/index.html'
        try:
            body = archive.read(root + path)
        except KeyError:
            return route.fulfill(status=404)
        mime = 'text/javascript' if path.endswith('.js') else mimetypes.guess_type(path)[0]
        return route.fulfill(body=body, content_type=mime or 'application/octet-stream')

    return handle


def pair(page, room, mode):
    d.click(page.locator('.companion-receive-open'))
    dialog = page.locator('dialog.companion-receive[open]')
    field = dialog.locator('textarea')
    submit = dialog.locator('button[type=submit]')
    now = int(time.time())
    target = f'!{mode}!{d.ORIGIN}!{room}'
    d.fill(field, f'agencyos://companion/v1#{now - 301}{target}')
    expect(dialog.get_by_role('alert')).to_contain_text('已过期')
    expect(submit).to_be_disabled()
    d.fill(field, f'agencyos://companion/v1#{now}{target}')
    expect(dialog.locator('[role=status] bdi')).to_have_text(room)
    expect(page).to_have_url(d.HOME)
    d.click(submit)
    expect(page).to_have_url(d.ORIGIN + room)


def picker(page, *, kp=False):
    dialog = page.locator(PICKER)
    expect(dialog).to_be_visible()
    for mode in PUBLIC:
        expect(dialog.locator(f'button[data-mode="{mode}"]')).to_be_enabled()
    keeper = dialog.locator('button[data-mode="keeper"]')
    if kp:
        expect(keeper).to_be_enabled()
    else:
        expect(keeper).to_have_count(0)
    return dialog


def screen(page, mode, *, kp=False):
    expect(page.locator(PICKER)).not_to_be_visible()
    shell = page.locator(SHELL)
    expect(shell).to_be_visible()
    expect(shell).to_have_attribute('data-mode', mode)
    expect(shell).to_have_attribute('data-locked', 'true')
    if mode in ('map', 'clues', 'dice'):
        expect(shell.locator('.companion-lock')).to_have_attribute('aria-pressed', 'true')
    else:
        expect(shell.locator('.companion-readonly')).to_have_text('只读')
        expect(shell.locator('.companion-lock')).to_have_count(0)
    if mode == 'map':
        expect(shell.locator('.companion-map[data-scene] canvas[aria-label="战棋地图画布"]')).to_be_visible()
        turn = shell.locator('.companion-map-scene > span')
        expect(turn).to_have_text(re.compile(r'第\s*\d+\s*回合'))
        expect(turn).to_be_visible()
        expect(turn).to_be_in_viewport(ratio=0.99)
    elif mode == 'sheet':
        expect(shell.locator('.companion-sheet h2')).to_be_visible()
    elif mode == 'clues':
        board = shell.locator('.companion-clues[data-locked="true"] .cb-board[data-loaded="true"]')
        expect(board.locator('.cb-canvas')).to_be_visible()
    elif mode == 'combat':
        expect(shell.locator('.companion-combat[data-state="idle"]')).to_be_visible()
    elif mode == 'dice':
        expect(shell.locator('fieldset.companion-dice-controls:disabled')).to_be_visible()
    elif mode == 'keeper':
        expect(shell.locator('.keeper-screen')).to_be_visible()
    if not kp:
        expect(page.locator('.keeper-screen')).to_have_count(0)
        expect(page.locator('body')).not_to_contain_text('KP-')
    return shell


def switch(page, mode, *, kp=False):
    d.click(page.locator(SHELL + ' .companion-switch'))
    d.click(picker(page, kp=kp).locator(f'button[data-mode="{mode}"]'))
    return screen(page, mode, kp=kp)


def capture(page, label):
    d.guard(page)
    page.evaluate('document.fonts.ready')
    shell = page.locator(SHELL)
    size = page.viewport_size
    d.require(page.evaluate('[innerWidth, innerHeight]') == [size['width'], size['height']],
              f'{label}: unexpected viewport')
    d.require(shell.evaluate('''el => {
        const r = el.getBoundingClientRect();
        return Math.abs(r.left) <= 1 && Math.abs(r.top) <= 1 &&
            Math.abs(r.right - innerWidth) <= 1 && Math.abs(r.bottom - innerHeight) <= 1 &&
            el.scrollWidth <= el.clientWidth + 1 && document.documentElement.scrollWidth <= innerWidth + 1;
    }'''), f'{label}: shell does not fit the viewport')
    for selector in ('.companion-switch', '.companion-lock, .companion-readonly', '.companion-exit'):
        expect(shell.locator(selector)).to_be_in_viewport(ratio=0.99)
    expect(page.locator('.os-enter, input[type=password], input[name=email]')).to_have_count(0)
    page.screenshot(path=OUT / f'{label}.png', mask=[page.locator('input, textarea')])
    print(label, size, 'ok', flush=True)


def exit_to_room(page, room):
    d.click(page.locator(SHELL + ' .companion-exit'))
    expect(page.locator(SHELL)).to_have_count(0)
    expect(page).to_have_url(d.ORIGIN + room)
    expect(page.locator('.companion-launch')).to_be_visible()
    expect(page.locator('[data-m2-feed]')).to_contain_text('远处传来一声短哨')


def player(page, room):
    pair(page, room, 'map')
    board = screen(page, 'map')
    capture(page, 'player-320-map')
    d.click(board.locator('.companion-lock'))
    expect(board).to_have_attribute('data-locked', 'false')
    sheet = switch(page, 'sheet')
    expect(sheet.locator('.companion-sheet h2')).to_have_text('阿岚')
    expect(sheet.get_by_label('切换调查员')).to_have_count(0)
    capture(page, 'player-320-sheet')
    page.set_viewport_size({'width': 740, 'height': 360})
    switch(page, 'clues')
    capture(page, 'player-landscape-clues')
    switch(page, 'combat')
    capture(page, 'player-landscape-combat')
    dice = switch(page, 'dice')
    custom = dice.get_by_role('button', name='自定义骰', exact=True)
    expect(custom).to_be_disabled()
    d.click(dice.locator('.companion-lock'))
    expect(dice).to_have_attribute('data-locked', 'false')
    expect(custom).to_be_enabled()
    capture(page, 'player-landscape-dice')

    # Only an ordinary screen, never its unlocked state, may survive re-entry.
    page.goto(d.HOME)
    expect(page.locator('.companion-receive-open')).to_be_visible()
    page.goto(d.ORIGIN + room)
    screen(page, 'dice')
    expect(custom).to_be_disabled()
    exit_to_room(page, room)
    page.reload()
    expect(page.locator('.companion-launch')).to_be_visible()
    expect(page.locator(SHELL)).to_have_count(0)

    # A valid keeper navigation hint must not grant access to this player.
    page.goto(d.HOME)
    pair(page, room, 'keeper')
    dialog = picker(page)
    expect(dialog.locator('.companion-note[role=status]')).to_contain_text('当前席位无法使用')
    expect(page.locator(SHELL + ', .keeper-screen')).to_have_count(0)
    expect(page.locator('body')).not_to_contain_text('KP-')
    d.click(dialog.locator('button[data-mode="map"]'))
    screen(page, 'map')
    exit_to_room(page, room)


def keeper(page, room):
    page.goto(d.ORIGIN + room)
    d.click(page.locator('.companion-launch'))
    d.click(picker(page, kp=True).locator('button[data-mode="sheet"]'))
    sheet = screen(page, 'sheet', kp=True)
    selector = sheet.get_by_label('切换调查员')
    expect(selector.locator('option')).to_have_count(2)
    for name in ('阿岚', '伊莎贝拉'):
        selector.select_option(label=f'{name} · {name}')
        expect(sheet.locator('.companion-sheet h2')).to_have_text(name)
    capture(page, 'kp-tablet-sheet')
    shell = switch(page, 'keeper', kp=True)
    d.click(shell.locator('.keeper-screen').get_by_role('button', name='主持笔记', exact=True))
    expect(shell.locator('.ks-notes')).to_contain_text('KP-NOTE')
    capture(page, 'kp-tablet-keeper')
    page.reload()
    expect(page.locator('.companion-launch')).to_be_visible()
    expect(page.locator(SHELL + ', .keeper-screen')).to_have_count(0)
    expect(page.locator('body')).not_to_contain_text('KP-NOTE', use_inner_text=True)


def rehearse(hap):
    d.require(hap.suffix.lower() == '.hap', 'Expected a .hap archive')
    d.require(shared['ORIGIN'] == d.ORIGIN, 'Unexpected shared fixture origin')
    info = json.loads(d.READY.read_text(encoding='utf-8'))
    OUT.mkdir(parents=True, exist_ok=True)
    with ZipFile(hap) as archive, sync_playwright() as pw:
        serve = serve_hap(archive)
        browser = pw.chromium.launch()
        try:
            for account, test, width, height in [('peer', player, 320, 568), ('kp', keeper, 1024, 768)]:
                print('Checking', account, flush=True)
                errors = []
                context = browser.new_context(viewport={'width': width, 'height': height},
                                              has_touch=True, is_mobile=True, service_workers='block')
                try:
                    context.route('**/*', serve)
                    page = context.new_page()
                    page.set_default_timeout(10000)
                    page.on('pageerror', lambda _: errors.append(True))
                    shared['login'](page, info[account], harmony=True)
                    d.guard(page)
                    test(page, info['roomPath'])
                    d.require(not errors, f'{account}: {len(errors)} page errors')
                finally:
                    context.close()
        finally:
            browser.close()
    print('HarmonyOS companion: six screens, seats, pairing, locks and layouts passed (Chromium only)')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('hap', type=Path, help='Path to the entry .hap')
    args = parser.parse_args()
    try:
        rehearse(args.hap)
    except Exception as exc:
        # Playwright exceptions can include form values. Report locations, not arguments.
        for entry in traceback.extract_tb(exc.__traceback__):
            if Path(entry.filename).resolve() == Path(__file__).resolve():
                print(entry.name, entry.lineno)
        detail = str(exc) if type(exc) is RuntimeError else type(exc).__name__
        raise SystemExit('HarmonyOS companion rehearsal failed: ' + detail) from None
