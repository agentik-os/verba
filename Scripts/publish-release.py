#!/usr/bin/env python3
"""Validate an immutable release candidate and promote only after native acceptance."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET

REPO = 'agentik-os/Verba-releases'
SPARKLE = '{http://www.andymatuschak.org/xml-namespaces/sparkle}'
CHECKS = ('runningVersion', 'codexVisible', 'chatgptLogin', 'rewrite',
          'preferencesReopened', 'cancelAndRetry', 'actionConfirmation',
          'fnRecordingAndPaste', 'permissionsPreserved', 'compactAndNormalLayout',
          'upgradeFromPreviousVersion')


def sha(path):
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


def require(condition, message):
    if not condition:
        raise ValueError(message)


def version_tuple(value):
    require(isinstance(value, str) and re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', value),
            'Version must be numeric MAJOR.MINOR.PATCH')
    return tuple(map(int, value.split('.')))


def validate(folder, receipt_path, native_waiver=None):
    manifest = json.loads((folder / 'candidate.json').read_text())
    receipt = json.loads(receipt_path.read_text())
    version = manifest['version']
    version_tuple(version)
    dmg = f'Verba-{version}.dmg'
    require(manifest['bundleIdentifier'] == 'com.agentik.verba', 'Wrong bundle identity')
    require(set(manifest['assets']) == {dmg, 'appcast.xml'}, 'Unexpected candidate assets')
    for name, expected in manifest['assets'].items():
        require(sha(folder / name) == expected, f'Candidate asset changed: {name}')
    for field in ('version', 'sourceCommit', 'binarySHA256'):
        require(receipt.get(field) == manifest[field], f'Native receipt mismatch: {field}')
    require(receipt.get('dmgSHA256') == manifest['assets'][dmg], 'Receipt is for another DMG')
    require(receipt.get('installedPath') == '/Applications/Verba.app', 'Wrong tested installation')
    if native_waiver:
        require(receipt.get('nativeVerificationWaiver') == native_waiver,
                'Explicit waiver must match the recorded user instruction')
    else:
        checks = receipt.get('checks', {})
        for name in CHECKS:
            check = checks.get(name, {})
            require(check.get('status') == 'passed' and bool(check.get('observation', '').strip()),
                    f'Native acceptance incomplete: {name}')
    root = ET.parse(folder / 'appcast.xml').getroot()
    items = root.findall('./channel/item')
    require(len(items) == 1, 'Feed must contain exactly one version')
    item = items[0]
    enclosures = item.findall('enclosure')
    require(len(enclosures) == 1, 'Expected one full download enclosure')
    enclosure = enclosures[0]
    versions = [e.text.strip() for e in item.findall(SPARKLE + 'version') if e.text]
    if enclosure.get(SPARKLE + 'version'):
        versions.append(enclosure.get(SPARKLE + 'version'))
    require(versions and set(versions) == {version}, 'Feed version does not match candidate')
    require(enclosure.get('url') == f'https://github.com/{REPO}/releases/download/v{version}/{dmg}',
            'Feed points to a different artifact')
    require(int(enclosure.get('length', '-1')) == (folder / dmg).stat().st_size, 'Wrong feed length')
    require(bool(enclosure.get(SPARKLE + 'edSignature')), 'Missing Sparkle signature')
    return manifest


def verify_sparkle_signature(folder, manifest):
    enclosure = ET.parse(folder / 'appcast.xml').getroot().find('./channel/item/enclosure')
    script = """
import CryptoKit
import Foundation
let a = CommandLine.arguments
 guard let pub = Data(base64Encoded: a[1]), let sig = Data(base64Encoded: a[3]),
       let bytes = try? Data(contentsOf: URL(fileURLWithPath: a[2])),
       let key = try? Curve25519.Signing.PublicKey(rawRepresentation: pub),
       key.isValidSignature(sig, for: bytes) else { exit(1) }
"""
    subprocess.run(['swift', '-', manifest['sparklePublicKey'],
                    str(folder / ('Verba-' + manifest['version'] + '.dmg')),
                    enclosure.get(SPARKLE + 'edSignature')], input=script, text=True, check=True)


def gh(*args):
    return subprocess.check_output(['gh', *args], text=True).strip()


def download(url, destination):
    subprocess.run(['curl', '-fsSL', '--retry', '3', '-o', str(destination), url], check=True)


def verify_public(folder, manifest):
    version = manifest['version']
    require(gh('api', f'repos/{REPO}/releases/latest', '--jq', '.tag_name') == 'v' + version,
            'Public latest points to another version')
    with tempfile.TemporaryDirectory(prefix='verba-public-readback-') as tmp:
        for name, expected in manifest['assets'].items():
            url = f'https://github.com/{REPO}/releases/download/v{version}/{name}'
            destination = Path(tmp) / name
            download(url, destination)
            require(sha(destination) == expected, f'Public asset differs: {name}')
        for name, expected in [('Verba.dmg', manifest['assets'][f'Verba-{version}.dmg']),
                               ('appcast.xml', manifest['assets']['appcast.xml'])]:
            destination = Path(tmp) / ('latest-' + name)
            download(f'https://github.com/{REPO}/releases/latest/download/{name}', destination)
            require(sha(destination) == expected, f'Actual latest download differs: {name}')


def publish(folder, manifest, notes_path):
    version = manifest['version']
    releases = json.loads(gh('api', f'repos/{REPO}/releases?per_page=100'))
    existing = next((r for r in releases if r['tag_name'] == 'v' + version), None)
    if existing and not existing['draft']:
        # Never overwrite a live version. A retry can only verify identical bytes.
        verify_public(folder, manifest)
        return
    try:
        latest = json.loads(gh('api', f'repos/{REPO}/releases/latest'))
    except subprocess.CalledProcessError:
        require(not releases, 'Cannot establish current public version; refusing to publish')
        latest = None
    if latest:
        require(version_tuple(version) > version_tuple(latest['tag_name'].removeprefix('v')),
                'Candidate must be newer than the current public version')
    require(notes_path and notes_path.is_file() and notes_path.stat().st_size > 0,
            'A reviewed release notes file is required')
    if not existing:
        gh('release', 'create', 'v' + version, '--repo', REPO, '--draft',
           '--title', 'Verba ' + version, '--notes-file', str(notes_path))
    else:
        gh('release', 'edit', 'v' + version, '--repo', REPO, '--notes-file', str(notes_path))
    with tempfile.TemporaryDirectory(prefix='verba-promote-') as tmp:
        stable = Path(tmp) / 'Verba.dmg'
        shutil.copyfile(folder / f'Verba-{version}.dmg', stable)
        gh('release', 'upload', 'v' + version, '--repo', REPO, '--clobber', str(stable),
           str(folder / f'Verba-{version}.dmg'), str(folder / 'appcast.xml'))
        # Check the draft's uploaded bytes before making it latest.
        readback = Path(tmp) / 'readback'
        gh('release', 'download', 'v' + version, '--repo', REPO, '--dir', str(readback))
        for name, expected in manifest['assets'].items():
            require(sha(readback / name) == expected, f'Draft upload differs: {name}')
        require(sha(readback / 'Verba.dmg') == manifest['assets'][f'Verba-{version}.dmg'],
                'Draft stable download differs')
    gh('release', 'edit', 'v' + version, '--repo', REPO, '--draft=false', '--latest')
    verify_public(folder, manifest)
    print(f'Published v{version}; website download and Sparkle assets match the tested candidate.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('candidate', type=Path)
    parser.add_argument('native_receipt', type=Path)
    parser.add_argument('--publish', action='store_true')
    parser.add_argument('--notes-file', type=Path)
    parser.add_argument('--native-checks-waived', metavar='USER_INSTRUCTION',
                        help='Explicit user instruction waiving native checks; also recorded in the receipt')
    args = parser.parse_args()
    manifest = validate(args.candidate, args.native_receipt, args.native_checks_waived)
    verify_sparkle_signature(args.candidate, manifest)
    print('Candidate hashes, feed and receipt match.')
    if args.native_checks_waived:
        print('Native checks waived by explicit user instruction. This is not a native acceptance pass.')
    if args.publish:
        publish(args.candidate, manifest, args.notes_file)
    else:
        print('Check only. Nothing published.')


if __name__ == '__main__':
    main()
