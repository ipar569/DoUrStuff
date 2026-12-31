"""Builds the signed APK and MSIX and the Windows ZIP of one commit, once, on Windows.

Needs android/key.properties and a code-signing certificate in the user's
certificate store (docs/runbooks/releases.md). Nothing here creates, reads or
prints a key or password, and nothing is published or installed.

The files, their hashes and build.json go to
build/release/<version>-<commit>. Test exactly these files: a second build
of the same commit is another build.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import zipfile

ROOT = Path(__file__).resolve().parents[1]
APK = ROOT / 'build/app/outputs/flutter-apk/app-release.apk'


def require(condition, message):
    if not condition:
        sys.exit(message)


def run(args, **kwargs):
    result = subprocess.run([str(a) for a in args], cwd=ROOT, text=True, **kwargs)
    require(result.returncode == 0, f'{Path(str(args[0])).name} failed')
    return (result.stdout or '').strip()


def constant(path, pattern):
    match = re.search(pattern, (ROOT / path).read_text(encoding='utf-8'), re.M)
    require(match, f'{path} has no {pattern}')
    return match.group(1)


def apksigner():
    sdk = os.environ.get('ANDROID_HOME') or Path(os.environ['LOCALAPPDATA']) / 'Android/Sdk'
    tools = [p for p in Path(sdk).glob('build-tools/*/apksigner.bat')
             if re.fullmatch(r'[\d.]+', p.parent.name)]
    require(tools, 'apksigner not found: install the Android build tools')
    return max(tools, key=lambda p: [int(n) for n in p.parent.name.split('.')])


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--thumbprint', required=True, help='the code-signing certificate')
    backend = parser.add_mutually_exclusive_group(required=True)
    backend.add_argument('--sync', type=Path, help='file with the DOURSTUFF_ sync values')
    backend.add_argument('--guest-only', action='store_true', help='a build without a backend')
    parser.add_argument('--flutter', default='flutter')
    args = parser.parse_args()
    found = shutil.which(args.flutter)
    require(found, 'Flutter not found')
    # Absolute: Windows does not start a program from a relative path here.
    flutter = Path(found).resolve()
    dart = flutter.with_name(flutter.name.replace('flutter', 'dart'))
    pinned = (ROOT / '.flutter-version').read_text().strip()
    used = re.search(r'"frameworkVersion":\s*"([^"]+)"', run([flutter, '--version', '--machine'], capture_output=True))
    require(used and used.group(1) == pinned, f'A release is built with Flutter {pinned}: pass it as --flutter')

    require(not run(['git', 'status', '--porcelain'], capture_output=True),
            'Commit or put aside your changes first: a release is built from a commit')
    require((ROOT / 'android/key.properties').exists(), 'Signing needs android/key.properties')
    commit = run(['git', 'rev-parse', 'HEAD'], capture_output=True)
    version = constant('pubspec.yaml', r'^version: (\S+)')
    out = ROOT / 'build/release' / f'{version}-{commit[:7]}'
    require(not out.exists(), f'{out} exists: these files were already built')
    defines, origin = [], None
    if args.sync:
        checked = run([dart, 'run', 'tool/check_sync_build.dart', args.sync.resolve()], stdout=subprocess.PIPE)
        # The Dart tool writes its own progress on the same line.
        origin = re.search(r'https?://\S+$', checked).group()
        defines = [f'--dart-define-from-file={args.sync.resolve()}']

    # Build into place only when everything succeeded.
    APK.unlink(missing_ok=True)
    run([flutter, 'pub', 'get', '--enforce-lockfile'])
    run([flutter, 'build', 'apk', '--release', '--no-pub', '--target-platform', 'android-arm64', *defines],
        env=dict(os.environ, DOURSTUFF_REQUIRE_SIGNING='true'))
    certificates = run([apksigner(), 'verify', '--print-certs', APK], capture_output=True)
    require('CN=Android Debug' not in certificates, 'The APK is signed with the debug key')
    signer = re.search(r'certificate SHA-256 digest: (\w+)', certificates)
    require(signer, 'The APK has no signer')
    with zipfile.ZipFile(APK) as apk:
        abis = {n.split('/')[1] for n in apk.namelist() if n.startswith('lib/')}
    require(abis == {'arm64-v8a'}, f'The APK has libraries for {sorted(abis)}, not only arm64-v8a')

    run([flutter, 'build', 'windows', '--release', '--no-pub', *defines])
    work = out.with_name(out.name + '.partial')
    shutil.rmtree(work, ignore_errors=True)
    work.mkdir(parents=True)
    name = 'DoUrStuff-' + version.replace('+', '-')
    run(['powershell', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', 'tool/package_windows.ps1',
         '-Output', work / f'{name}.msix', '-Thumbprint', args.thumbprint])
    shutil.copyfile(APK, work / f'{name}.apk')
    # The same build without installation. The program in it is not signed.
    folder = ROOT / 'build/windows/x64/runner/Release'
    with zipfile.ZipFile(work / f'{name}-windows.zip', 'w', zipfile.ZIP_DEFLATED) as archive:
        for file in sorted(p for p in folder.rglob('*') if p.is_file()):
            # Leftovers of the linker are not part of the app.
            if file.suffix not in {'.pdb', '.lib', '.exp', '.ilk'}:
                archive.write(file, Path('DoUrStuff') / file.relative_to(folder))
    # The public half only: what a PC must trust before it installs the MSIX.
    run(['powershell', '-NoProfile', '-Command',
         f"Export-Certificate -Cert 'Cert:\\CurrentUser\\My\\{args.thumbprint}' "
         f"-FilePath '{work / 'DoUrStuff.cer'}' -Type CERT | Out-Null"])
    require((work / 'DoUrStuff.cer').exists(), 'The public certificate was not exported')

    hashes = {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(work.iterdir())}
    (work / 'SHA256SUMS.txt').write_text(
        ''.join(f'{digest}  {file}\n' for file, digest in hashes.items()), encoding='utf-8', newline='\n')
    (work / 'build.json').write_text(json.dumps({
        'commit': commit,
        'version': version,
        'flutter': pinned,
        'schema': int(constant('lib/data/local/database.dart', r'^const localSchemaVersion = (\d+)')),
        'last_migration': sorted((ROOT / 'supabase/migrations').glob('*.sql'))[-1].name,
        'backend': origin,
        'apk_signer_sha256': signer.group(1),
        'msix_certificate': args.thumbprint.upper(),
        'sha256': hashes,
    }, indent=2) + '\n', encoding='utf-8')
    work.rename(out)
    print(f'Built {out}')


if __name__ == '__main__':
    main()
