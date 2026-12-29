"""Smoke-test one isolated ArkWeb debug page, already on the logged-out /mobile screen.

Start the sibling AgencyOS-Mobile fixture and arrange loopback forwarding before
running this script. No device commands, new tabs, browser launch or browser close.
"""
import json
import re
from http.client import HTTPConnection
from pathlib import Path
from uuid import UUID, uuid4

from playwright.sync_api import Error, expect, sync_playwright

ROOT = Path(__file__).resolve().parents[1]
READY = ROOT.parent / 'AgencyOS-Mobile' / '.runtime' / 'fixture' / 'ready.json'
OUT = ROOT / '.runtime' / 'qa'
DEV = 'http://127.0.0.1:15379'
ORIGIN = 'http://127.0.0.1:5378'
HOME = ORIGIN + '/mobile'


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def request(port, path, body=None, token=None):
    # Direct loopback only. Never follow redirects or use a system proxy.
    conn = HTTPConnection('127.0.0.1', port, timeout=6)
    headers = {'Origin': ORIGIN} if port == 5378 else {}
    if token:
        headers['Authorization'] = 'Bearer ' + token
    if body is not None:
        headers['Content-Type'] = 'application/json'
    try:
        conn.request('GET' if body is None else 'POST', path,
                     None if body is None else json.dumps(body), headers)
        reply = conn.getresponse()
        require(200 <= reply.status < 300, f'{path}: HTTP {reply.status}')
        return json.load(reply)
    finally:
        conn.close()


def guard(page):
    browser = page.context.browser
    require(browser.contexts == [page.context] and page.context.pages == [page],
            'Expected a single isolated ArkWeb page')
    require(page.url.startswith(ORIGIN + '/') and page.evaluate(
        "origin => location.origin === origin && document.documentElement.matches('.agency-harmony')",
        ORIGIN), 'Unexpected origin or missing HarmonyOS client marker')


def click(locator):
    guard(locator.page)
    locator.click()


def fill(locator, value):
    guard(locator.page)
    locator.fill(value)


def shot(locator, label):
    # Only post-login content, never the login form or a failure screenshot.
    page = locator.page
    guard(page)
    try:
        if page.locator('.os-enter, input[type=password], input[name=email]').count():
            return
        data = locator.screenshot(timeout=3000, mask=[page.locator('input, textarea')])
        guard(page)
        OUT.mkdir(parents=True, exist_ok=True)
        (OUT / f'harmony-{label}.png').write_bytes(data)
    except (Error, OSError):
        print('Screenshot unavailable:', label, flush=True)


def enter_room(page, info):
    print('Checking fixture login and lobby', flush=True)
    page.locator('.os-enter').wait_for()
    if page.locator('.auth-cookie-consent').is_visible():
        click(page.get_by_text('不允许', exact=True))
    fill(page.locator('[name=email]'), info['kp']['email'])
    fill(page.locator('[name=password]'), info['kp']['password'])
    click(page.locator('.os-enter'))
    directory = page.locator('.mob-directory')
    expect(directory).to_contain_text('雾港守密人', timeout=12000)
    shot(directory, 'home')
    click(directory.locator('.mob-row[href="/coc"]'))
    click(page.locator('.coc-lobby-links a[href="/coc/scenarios"]'))
    room = info['roomPath']
    scenario = room.replace('/rooms/', '/scenarios/')
    click(page.locator(f'a.abyss-scenario[href="{scenario}"]').filter(has_text='雾港 · 逆潮值夜簿'))
    page.locator('.abyss-scenario-header').wait_for()
    click(page.locator(f'a[href="{room}"]').first)
    expect(page).to_have_url(ORIGIN + room)
    feed = page.locator('[data-m2-feed]')
    expect(feed).to_contain_text('远处传来一声短哨', timeout=12000)
    return feed


def sync_and_roll(page, feed, info, token):
    print('Checking two-way chat and public D100 against player API', flush=True)
    messages = '/api/v1/coc7/scenarios/' + info['roomPath'].split('/')[-1] + '/messages'
    tag = uuid4().hex[:10]
    sent, received, purpose = '鸿蒙发信 ' + tag, '码头回信 ' + tag, '验骰 ' + tag
    field = page.locator('.abyss-composer textarea')
    fill(field, sent)
    click(page.locator('.m2-room form button:not([type=button])').last)
    expect(feed.get_by_text(sent, exact=True)).to_have_count(1, timeout=12000)
    items = request(5378, messages, token=token)['data']['items']
    require(sum(m['content'] == sent for m in items) == 1, 'Player did not see one host message')
    request(5378, messages, {'content': received}, token)
    expect(feed.get_by_text(received, exact=True)).to_have_count(1, timeout=12000)

    click(page.get_by_role('button', name='自定义骰', exact=True))
    modal = page.get_by_role('dialog', name='自定义掷骰')
    click(modal.get_by_text('D100', exact=True))
    fill(modal.get_by_label('用途'), purpose)
    click(modal.locator('.abyss-primary'))
    roll = feed.locator('.abyss-roll').filter(has_text=purpose)
    expect(roll).to_contain_text('1D100', timeout=12000)
    expect(roll.locator('p b')).to_have_text(re.compile(r'^(100|[1-9][0-9]?)$'))
    total = int(roll.locator('p b').inner_text())
    items = request(5378, messages, token=token)['data']['items']
    totals = [m['roll']['total'] for m in items if m['kind'] == 'roll' and purpose in m['content']]
    require(totals == [total], 'Player roll missing, duplicated or different')
    shot(roll, 'dice')
    guard(page)
    page.reload(wait_until='domcontentloaded')
    guard(page)
    for text in (sent, received):
        expect(feed.get_by_text(text, exact=True)).to_have_count(1, timeout=12000)
    expect(roll.locator('p b')).to_have_text(str(total))
    print('Chat and D100 persisted:', total, flush=True)


def tools_and_logout(page):
    print('Checking private handbook, map and logout', flush=True)
    click(page.locator('.m2-bar').get_by_text('工具'))
    click(page.locator('.m35-tabs').get_by_text('手册与线索'))
    story = page.locator('.m35-story')
    click(story.locator('.abyss-studio-chapter > summary'))
    expect(story).to_contain_text('KP-NOTE')
    shot(story, 'handbook')
    click(page.locator('.m35-drawers').get_by_text('调查沙盘'))
    canvas = page.get_by_label('调查沙盘地图画布')
    expect(canvas).to_be_visible(timeout=12000)
    expect(page.get_by_label('调查沙盘场景')).to_have_value('pier')
    shot(canvas, 'map')
    click(page.locator('.tw-top button[title="收起调查沙盘"]'))
    expect(canvas).not_to_be_visible()
    click(page.get_by_label('关闭桌内工具'))
    expect(page.locator('.m35-pane')).not_to_be_visible()
    click(page.get_by_label('返回手机首页'))
    click(page.locator('.mob-nav a[href="/mobile/me"]'))
    click(page.get_by_role('button', name='退出登录', exact=True))
    expect(page.locator('.os-enter')).to_be_visible()
    guard(page)


def main():
    info = json.loads(READY.read_text(encoding='utf-8'))
    room_id = UUID(info['roomPath'].split('/')[-1])
    require(info['roomPath'] == f'/coc/rooms/{room_id}', 'Invalid fixture room path')
    for role in ('kp', 'peer'):
        require(re.fullmatch(r'[0-9a-f]{16}@studio\.test', info[role]['email']) and
                re.fullmatch(r'[0-9a-f]{24}', info[role]['password']), 'Expected disposable fixture users')
    targets = [t for t in request(15379, '/json/list') if t['type'] == 'page']
    require(len(targets) == 1 and targets[0]['url'] in (HOME, HOME + '/'),
            'Open just the isolated /mobile login page before connecting')
    with sync_playwright() as pw:
        browser = pw.chromium.connect_over_cdp(DEV, no_defaults=True, timeout=8000)
        context, = browser.contexts
        page, = context.pages
        require(page.url in (HOME, HOME + '/'), 'Unexpected initial page')
        guard(page)
        page.set_default_timeout(10000)
        errors = []
        page.on('pageerror', lambda _: errors.append(True))
        feed = enter_room(page, info)
        token = request(5378, '/api/v1/auth/login', info['peer'])['data']['token']
        try:
            sync_and_roll(page, feed, info, token)
        finally:
            request(5378, '/api/v1/auth/logout', {}, token)
        tools_and_logout(page)
        require(not errors, f'ArkWeb page errors: {len(errors)}')
        print('HarmonyOS fixture smoke passed')


if __name__ == '__main__':
    try:
        main()
    except Exception as exc:
        # Playwright diagnostics may include fill arguments; never print them.
        detail = str(exc) if type(exc) is RuntimeError else type(exc).__name__
        raise SystemExit('HarmonyOS fixture smoke failed: ' + detail) from None
