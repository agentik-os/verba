#!/usr/bin/env python3
"""Offline negative-path checks for the actual promotion gate. No releases or signatures made."""
import copy
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location('promotion', Path(__file__).with_name('publish-release.py'))
promotion = importlib.util.module_from_spec(spec)
spec.loader.exec_module(promotion)


class PromotionGateTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.folder = Path(self.temp.name)
        (self.folder / 'Verba-0.9.111.dmg').write_bytes(b'synthetic candidate bytes')
        (self.folder / 'appcast.xml').write_text('''<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item><sparkle:version>0.9.111</sparkle:version><enclosure url="https://github.com/agentik-os/Verba-releases/releases/download/v0.9.111/Verba-0.9.111.dmg" length="25" sparkle:edSignature="fixture-only" /></item></channel></rss>''')
        self.manifest = dict(version='0.9.111', sourceCommit='fixture', binarySHA256='fixture',
                             bundleIdentifier='com.agentik.verba', assets={})
        self.refresh_manifest()
        self.receipt = {k: self.manifest[k] for k in ('version', 'sourceCommit', 'binarySHA256')}
        self.receipt.update(dmgSHA256=self.manifest['assets']['Verba-0.9.111.dmg'],
                            installedPath='/Applications/Verba.app',
                            checks={name: dict(status='passed', observation='synthetic test observation')
                                    for name in promotion.CHECKS})
        self.receipt_path = self.folder / 'receipt.json'
        self.save_receipt()

    def refresh_manifest(self):
        self.manifest['assets'] = {name: promotion.sha(self.folder / name)
                                  for name in ('Verba-0.9.111.dmg', 'appcast.xml')}
        (self.folder / 'candidate.json').write_text(json.dumps(self.manifest))

    def save_receipt(self):
        self.receipt_path.write_text(json.dumps(self.receipt))

    def test_complete_matching_evidence_passes_metadata_gate(self):
        self.assertEqual(promotion.validate(self.folder, self.receipt_path)['version'], '0.9.111')

    def test_unexercised_fn_cannot_be_promoted(self):
        self.receipt['checks']['fnRecordingAndPaste']['status'] = 'unverified'
        self.save_receipt()
        with self.assertRaisesRegex(ValueError, 'fnRecordingAndPaste'):
            promotion.validate(self.folder, self.receipt_path)

    def test_empty_observation_cannot_be_promoted(self):
        self.receipt['checks']['rewrite']['observation'] = ''
        self.save_receipt()
        with self.assertRaisesRegex(ValueError, 'rewrite'):
            promotion.validate(self.folder, self.receipt_path)

    def test_rebuilt_candidate_invalidates_native_acceptance(self):
        (self.folder / 'Verba-0.9.111.dmg').write_bytes(b'a different candidate now')
        self.refresh_manifest()
        with self.assertRaisesRegex(ValueError, 'another DMG'):
            promotion.validate(self.folder, self.receipt_path)

    def test_modified_asset_is_rejected(self):
        (self.folder / 'Verba-0.9.111.dmg').write_bytes(b'corrupted')
        with self.assertRaisesRegex(ValueError, 'asset changed'):
            promotion.validate(self.folder, self.receipt_path)

    def test_wrong_version_feed_is_rejected_even_if_hashed(self):
        path = self.folder / 'appcast.xml'
        path.write_text(path.read_text().replace('>0.9.111<', '>0.9.110<'))
        self.refresh_manifest()
        with self.assertRaisesRegex(ValueError, 'Feed version'):
            promotion.validate(self.folder, self.receipt_path)

    def test_wrong_download_is_rejected_even_if_hashed(self):
        path = self.folder / 'appcast.xml'
        path.write_text(path.read_text().replace('/Verba-0.9.111.dmg', '/Verba-0.9.110.dmg'))
        self.refresh_manifest()
        with self.assertRaisesRegex(ValueError, 'different artifact'):
            promotion.validate(self.folder, self.receipt_path)

    def test_wrong_running_copy_is_rejected(self):
        self.receipt['installedPath'] = '/tmp/Verba.app'
        self.save_receipt()
        with self.assertRaisesRegex(ValueError, 'installation'):
            promotion.validate(self.folder, self.receipt_path)


if __name__ == '__main__':
    unittest.main()
