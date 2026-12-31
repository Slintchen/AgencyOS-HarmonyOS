"""Check a built AgencyOS entry HAP against the local Web output; no signing required."""

import argparse
import json
import sys
import zipfile
import zlib
from html.parser import HTMLParser
from pathlib import Path

WEB = Path(__file__).resolve().parents[1] / '.runtime' / 'assets' / 'web'
PREFIX = 'resources/rawfile/web/'
VERSION = '0.4.0'
VERSION_CODE = 400
# Look in shipped JavaScript, not CSS, source maps or chunk filenames.
COMPANION_MARKERS = {
    'agencyos://companion/v1#', 'companion-receive', 'companion-shell',
    'companion-sheet', 'companion-dice', 'companion-map', 'companion-clues',
    'companion-combat', 'keeper-screen',
}
ENTRIES = {
    'index.html', 'character-artist.html', 'character-lab.html',
    'plans/character-lab.html', 'studio-lab.html', 'tactical-map.html',
}
SENSITIVE = (
    '.p12', '.pfx', '.cer', '.crt', '.csr', '.p7b', '.p7c', '.p8', '.pem',
    '.key', '.jks', '.keystore', '.properties', '.env', '.mobileprovision',
    'build-profile.json5',
)


class RootClass(HTMLParser):
    classes = None

    def handle_starttag(self, tag, attrs):
        if tag == 'html' and self.classes is None:
            self.classes = (dict(attrs).get('class') or '').split()


def handles_pairing(skill):
    if not isinstance(skill, dict):
        return False
    actions = skill.get('actions')
    uris = skill.get('uris')
    return (isinstance(actions, list) and 'ohos.want.action.viewData' in actions
            and isinstance(uris, list) and any(
                isinstance(uri, dict) and uri.get('scheme') == 'agencyos'
                and uri.get('host') == 'companion' and uri.get('path') in ('v1', '/v1')
                for uri in uris))


def check_module(data):
    if not data:
        raise ValueError('empty module.json')
    manifest = json.loads(data.decode('utf-8-sig'))
    module = manifest.get('module') if isinstance(manifest, dict) else None
    if not isinstance(module, dict) or module.get('name') != 'entry' or module.get('type') != 'entry':
        raise ValueError('module.json: expected module.name and module.type to be entry')
    app = manifest.get('app')
    if not isinstance(app, dict) or app.get('bundleName') != 'ink.agencyos.harmony':
        raise ValueError('module.json: expected app.bundleName ink.agencyos.harmony')
    if app.get('versionName') != VERSION or app.get('versionCode') != VERSION_CODE:
        raise ValueError(f'module.json: expected {VERSION} ({VERSION_CODE}), '
                         f'got {app.get("versionName")} ({app.get("versionCode")})')
    abilities = module.get('abilities')
    if isinstance(abilities, list):
        for ability in abilities:
            if not isinstance(ability, dict) or ability.get('name') != 'EntryAbility':
                continue
            skills = ability.get('skills')
            if (ability.get('exported') is True and isinstance(skills, list)
                    and any(handles_pairing(skill) for skill in skills)):
                return
    raise ValueError('module.json: missing exported EntryAbility for agencyos://companion/v1')


def check(hap, web=WEB):
    with zipfile.ZipFile(hap) as archive:
        files = {}
        for item in archive.infolist():
            if item.is_dir():
                continue
            name = item.filename
            if name in files:
                raise ValueError(f'duplicate HAP member: {name}')
            leaf = name.rsplit('/', 1)[-1].lower()
            if leaf.endswith(SENSITIVE) or leaf.startswith('.env.'):
                raise ValueError(f'sensitive package material: {name}')
            files[name] = item.file_size

        bad = archive.testzip()
        if bad is not None:
            raise ValueError(f'CRC failure: {bad}')
        if 'module.json' not in files:
            raise ValueError('missing module.json')
        check_module(archive.read('module.json'))
        if not any(n.startswith('ets/') and n.endswith('.abc') and size for n, size in files.items()):
            raise ValueError('missing non-empty ArkTS bytecode under ets/')

        packed = {name[len(PREFIX):] for name in files if name.startswith(PREFIX)}
        if not packed:
            raise ValueError(f'missing {PREFIX} assets')
        for name in sorted(ENTRIES):
            if name not in packed:
                raise ValueError(f'missing HTML entry: {name}')
            parser = RootClass()
            parser.feed(archive.read(PREFIX + name).decode('utf-8-sig'))
            parser.close()
            if 'agency-harmony' not in (parser.classes or []):
                raise ValueError(f'{name}: missing agency-harmony class on <html>')

        if not web.is_dir():
            raise ValueError(f'missing Web build output: {web}')
        local = {p.relative_to(web).as_posix(): p for p in web.rglob('*') if p.is_file()}
        if packed != local.keys():
            missing = sorted(local.keys() - packed)
            extra = sorted(packed - local.keys())
            raise ValueError(f'Web tree differs: missing ({len(missing)}) {missing[:5]}, '
                             f'extra ({len(extra)}) {extra[:5]}')
        missing_markers = COMPANION_MARKERS.copy()
        for name, path in local.items():
            data = archive.read(PREFIX + name)
            if data != path.read_bytes():
                raise ValueError(f'Web bytes differ: {name}')
            if name.endswith(('.js', '.mjs')):
                missing_markers = {m for m in missing_markers if m.encode('ascii') not in data}
        if missing_markers:
            raise ValueError(f'missing companion JavaScript markers: {sorted(missing_markers)}')
        print(f'OK: HAP {VERSION} ({VERSION_CODE}), pairing URI, companion markers, '
              f'ZIP/CRC, ArkTS, {len(ENTRIES)} Harmony HTML entries, '
              f'{len(packed)} byte-identical Web files, no sensitive file suffixes')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('hap', type=Path, help='path to the entry .hap')
    args = parser.parse_args()
    try:
        check(args.hap)
    except (OSError, ValueError, RuntimeError, EOFError, zipfile.BadZipFile, zlib.error) as exc:
        print(f'FAIL: {exc}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
