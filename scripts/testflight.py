#!/usr/bin/env python3
"""Archive Snowbelly for iOS and macOS; add --upload to send the builds to App Store Connect.

Reads ASC_KEY_ID, ASC_ISSUER_ID and optionally ASC_KEY_PATH from the environment or the
ignored scripts/testflight.local.env. Without --upload nothing is signed and nothing leaves this Mac.
"""
import argparse, os, plistlib, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BUNDLE, TEAM = 'net.dseelig.snowbelly', 'VPJ67Y6LD9'
PLATFORMS = {'ios': ('generic/platform=iOS', 'Info.plist'), 'mac': ('generic/platform=macOS', 'Contents/Info.plist')}


def credentials():
    local = Path(__file__).with_name('testflight.local.env')
    if local.exists():
        for line in local.read_text().splitlines():
            name, found, value = line.strip().partition('=')
            if found and name in {'ASC_KEY_ID', 'ASC_ISSUER_ID', 'ASC_KEY_PATH'}:
                os.environ.setdefault(name, value.strip().strip('"\''))
    key, issuer = os.environ.get('ASC_KEY_ID'), os.environ.get('ASC_ISSUER_ID')
    if not key or not issuer:
        sys.exit('Set ASC_KEY_ID and ASC_ISSUER_ID in the environment or scripts/testflight.local.env')
    path = Path(os.environ.get('ASC_KEY_PATH') or f'~/.appstoreconnect/private_keys/AuthKey_{key}.p8').expanduser()
    if not path.is_file():
        sys.exit('The App Store Connect private key file is missing')
    return ['-allowProvisioningUpdates', '-authenticationKeyPath', str(path), '-authenticationKeyID', key, '-authenticationKeyIssuerID', issuer]


def run(command, log):
    with log.open('w') as out:
        if subprocess.run(command, stdout=out, stderr=subprocess.STDOUT, cwd=ROOT).returncode:
            sys.exit(f'Failed; see {log}')


def archive(name, release, version, build):
    destination, plist = PLATFORMS[name]
    path = release / f'{name}.xcarchive'
    run(['xcodebuild', '-project', 'Snowbelly.xcodeproj', '-scheme', 'Snowbelly', '-configuration', 'Release',
         '-destination', destination, '-archivePath', str(path), '-derivedDataPath', f'build/dd-release-{name}',
         'CODE_SIGNING_ALLOWED=NO', f'MARKETING_VERSION={version}', f'CURRENT_PROJECT_VERSION={build}', 'archive'], release / f'{name}-archive.log')
    app = path / 'Products/Applications/Snowbelly.app'
    info = plistlib.loads((app / plist).read_bytes())
    got = (info['CFBundleIdentifier'], info['CFBundleShortVersionString'], info['CFBundleVersion'])
    if got != (BUNDLE, version, build):
        sys.exit(f'Unexpected {name} archive contents: {got}')
    if name == 'mac':       # carry the sandbox entitlement into distribution signing
        subprocess.run(['codesign', '-f', '-s', '-', '--entitlements', 'App/Snowbelly.entitlements', str(app)], check=True, cwd=ROOT)
    print(f'{name}: archived {version} ({build})', flush=True)
    return path


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--version', required=True); p.add_argument('--build', required=True)
    p.add_argument('--platform', choices=[*PLATFORMS, 'all'], default='all'); p.add_argument('--upload', action='store_true')
    a = p.parse_args()
    auth = credentials() if a.upload else []
    release = ROOT / 'build/releases' / datetime.now().strftime('%Y%m%d-%H%M%S'); release.mkdir(parents=True)
    names = list(PLATFORMS) if a.platform == 'all' else [a.platform]
    with ThreadPoolExecutor() as pool:
        archives = list(pool.map(lambda n: archive(n, release, a.version, a.build), names))
    if not a.upload:
        return print(f'Archives are in {release}. Nothing was uploaded.')
    options = release / 'ExportOptions.plist'
    options.write_bytes(plistlib.dumps({'method': 'app-store-connect', 'destination': 'upload', 'signingStyle': 'automatic', 'teamID': TEAM,
                                        'manageAppVersionAndBuildNumber': False, 'uploadSymbols': True}))
    for name, path in zip(names, archives):
        run(['xcodebuild', '-exportArchive', '-archivePath', str(path), '-exportPath', str(release / name), '-exportOptionsPlist', str(options)] + auth,
            release / f'{name}-upload.log')
        print(f'{name}: uploaded', flush=True)


if __name__ == '__main__':
    main()
