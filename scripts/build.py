"""Compile the embedded UI and Stage host with a process-local DevEco toolchain."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
TOOLS = Path(os.environ.get('DEVECO_HOME', 'D:/Program Files/DevEco Studio'))
MOBILE = ROOT.parent / 'AgencyOS-Mobile'
WEB = ROOT / '.runtime/assets/web'
RAW = ROOT / 'entry/src/main/resources/rawfile/web'
PROFILE = ROOT / 'build-profile.json5'


def run(*args, env=None):
    subprocess.run([str(a) for a in args], cwd=ROOT, env=env, check=True)


def sync_web():
    if RAW.resolve() != RAW or WEB.resolve() != WEB:
        raise ValueError('Refusing a redirected resource tree')
    if 'agency-harmony' not in (WEB / 'index.html').read_text(encoding='utf8'):
        raise ValueError('Missing HarmonyOS UI')
    source = list(WEB.rglob('*'))
    for p in source + list(RAW.rglob('*')):
        if p.resolve() != p or p.is_symlink():
            raise ValueError('Unexpected asset link')
    for p in source:
        if p.name.startswith('.') or p.suffix.lower() in {'.map', '.pem', '.key', '.p12', '.p7b', '.cer'}:
            raise ValueError('Unexpected asset: ' + str(p))
    if RAW.exists():
        shutil.rmtree(RAW)
    shutil.copytree(WEB, RAW)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--mode', choices=['debug', 'release'], default='debug')
    parser.add_argument('--skip-web', action='store_true', help='reuse an already verified local Web build')
    parser.add_argument('--prepare', action='store_true', help='just prepare the sources for DevEco Studio')
    args = parser.parse_args()
    if not PROFILE.exists():
        with PROFILE.open('xb') as out:
            out.write((ROOT / 'build-profile.example.json5').read_bytes())
    env = dict(os.environ, AGENCYOS_PLATFORM='harmony', AGENCYOS_HOST_ROOT=str(ROOT))
    env.pop('AGENCYOS_BUNDLE_OUT', None)
    if not args.skip_web:
        run('node', MOBILE / 'scripts/check.mjs', env=env)
        run('node', MOBILE / 'scripts/bundle.mjs', env=env)
    sync_web()
    if args.prepare:
        return
    env.update(DEVECO_SDK_HOME=str(TOOLS / 'sdk'), JAVA_HOME=str(TOOLS / 'jbr'))
    env['PATH'] = os.pathsep.join([str(TOOLS / 'tools/node'), str(TOOLS / 'tools/ohpm/bin'), env['PATH']])
    run(TOOLS / 'tools/node/node.exe', TOOLS / 'tools/hvigor/bin/hvigorw.js', '--mode', 'module',
        '-p', 'product=default', '-p', 'module=entry@default', '-p', 'buildMode=' + args.mode,
        'assembleHap', '--no-daemon', env=env)
    outputs = ROOT / 'entry/build/default/outputs/default'
    candidates = list(outputs.glob('entry-default-*.hap'))
    if not candidates:
        raise RuntimeError('Missing entry HAP')
    for hap in candidates:
        run(sys.executable, ROOT / 'tests/check_hap.py', hap)
        print(hap)


if __name__ == '__main__':
    main()
