"""HAP in Chromium: simulate only native endpoints, not actual device effects."""
import json
import sys
import time
from pathlib import Path
from zipfile import ZipFile

from companion_ui import serve_hap, screen
import device as d


def run(hap):
    info = json.loads(d.READY.read_text(encoding='utf-8'))
    room = info['roomPath']
    link = f'agencyos://companion/v1#{int(time.time())}!map!{d.ORIGIN}!{room}'
    with ZipFile(hap) as archive, d.sync_playwright() as pw:
        browser = pw.chromium.launch()
        page = browser.new_page(viewport={'width': 380, 'height': 772}, has_touch=True,
                                is_mobile=True, service_workers='block')
        page.set_default_timeout(8000)
        page.route('**/*', serve_hap(archive))
        versions = []
        page.on('request', lambda req: versions.append(req.url) if req.url.endswith('-version.json') else None)
        page.add_init_script('window.__agencyPairLink = ' + json.dumps(link))
        page.goto(d.HOME)
        d.guard(page)
        dialog = page.locator('dialog.companion-receive[open]')
        d.click(dialog.get_by_text('先去登录'))
        if page.locator('.auth-cookie-consent').is_visible():
            d.click(page.get_by_text('不允许', exact=True))
        for name in ('email', 'password'):
            d.fill(page.locator(f'[name={name}]'), info['kp'][name])
        d.click(page.locator('.os-enter'))
        d.expect(dialog.locator('bdi')).to_have_text(room)
        d.expect(page).to_have_url(d.HOME)
        d.require(page.evaluate('window.__agencyAndroidBack()'), 'Pair dialog did not consume Back')
        d.expect(dialog).to_have_count(0)
        page.evaluate('''() => {
            const channel = new MessageChannel();
            window.commands = [];
            channel.port1.onmessage = e => commands.push(e.data);
            window.mockHost = channel.port1;
            dispatchEvent(new MessageEvent('message', {data:'agency:preferences', ports:[channel.port2]}));
        }''')
        page.wait_for_function("commands.includes('release') && commands.includes('font:100')")
        d.click(page.locator('.mob-nav a[href="/mobile/me"]'))
        d.click(page.get_by_role('button', name='客户端设置'))
        settings = page.locator('dialog.android-options')
        d.require(not versions, 'Unexpected update query before user action')
        d.click(settings.get_by_text('检查版本', exact=True))
        output = settings.locator('output')
        d.expect(output).to_contain_text('0.4.0')
        d.expect(output).to_contain_text('1.62.0')
        d.require(versions == [d.ORIGIN + '/harmony-version.json'], 'Wrong update path')
        d.click(settings.get_by_text('生成诊断', exact=True))
        d.expect(output).to_contain_text('0.4.0')
        d.expect(settings.get_by_text('保存诊断文本')).to_be_visible()
        d.require(not any(t in output.inner_text() for t in ('127.0.0.1', '@', 'http:', '雾港')), 'Unexpected diagnostic detail')
        settings.get_by_label('文字大小').select_option('110')
        settings.get_by_label('手机团桌方向').select_option('portrait')
        for label in ('团桌内常亮', '掷骰触感'):
            settings.get_by_label(label).check()
        page.wait_for_function("commands.includes('font:110')")
        d.require(page.evaluate('window.__agencyAndroidBack()'), 'Settings did not consume Back')
        d.expect(settings).not_to_be_visible()
        page.evaluate('''link => {
            window.__agencyPairLink = link;
            dispatchEvent(new Event('agency:pair-link'));
        }''', link)
        d.expect(dialog.locator('bdi')).to_have_text(room)
        d.click(dialog.locator('button[type=submit]'))
        screen(page, 'map', kp=True)
        page.wait_for_function("commands.includes('awake') && commands.includes('portrait')")
        page.evaluate("dispatchEvent(new CustomEvent('agency:roll',{detail:'success'}))")
        page.wait_for_function("commands.includes('success')")
        browser.close()
        print('HAP UI: pre-login + warm link, back, version, diagnostics, mock host preferences passed')


if __name__ == '__main__':
    try:
        run(Path(sys.argv[1]))
    except Exception as exc:
        import traceback
        for entry in traceback.extract_tb(exc.__traceback__):
            if Path(entry.filename).parent == Path(__file__).resolve().parent:
                print(entry.name, entry.lineno)
        raise SystemExit(str(exc) if type(exc) is RuntimeError else type(exc).__name__) from None
