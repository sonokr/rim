"""Release metadata tests. Never sign, notarize, install, or change a display."""
import hashlib
import json
import pathlib
import plistlib
import subprocess
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


class CaskGenerationTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = pathlib.Path(self.directory.name)
        self.archive = self.root / 'Rim-0.1.3-universal.zip'
        self.archive.write_bytes(b'release-archive-test-fixture')
        self.manifest = self.root / 'manifest.json'
        self.output = self.root / 'Casks/rim.rb'
        self.receipt = dict(version='0.1.3', archive=self.archive.name,
                            architectures=['arm64', 'x86_64'],
                            sha256=hashlib.sha256(self.archive.read_bytes()).hexdigest(), notarized=True)

    def generate(self, *options):
        self.manifest.write_text(json.dumps(self.receipt))
        return subprocess.run([sys.executable, str(ROOT / 'scripts/generate-cask.py'),
                               '--manifest', str(self.manifest), '--output', str(self.output),
                               *options], text=True, capture_output=True)

    def test_cask_matches_archive(self):
        result = self.generate()
        self.assertEqual(result.returncode, 0, result.stderr)
        content = self.output.read_text()
        self.assertIn(self.receipt['sha256'], content)
        self.assertIn('github.com/sonokr/screenbar-releases/', content)
        self.assertNotIn('github.com/sonokr/rim/', content)
        self.assertIn('releases/download/v#{version}/Rim-#{version}-universal.zip', content)
        self.assertIn('app "Rim.app"', content)
        self.assertNotIn('zap ', content)

    def test_cask_quits_current_and_legacy_identifier(self):
        with (ROOT / 'Resources/Info.plist').open('rb') as file:
            identifier = plistlib.load(file)['CFBundleIdentifier']
        self.assertEqual(identifier, 'io.github.sonokr.rim')
        self.assertEqual(self.generate().returncode, 0)
        self.assertIn(f'uninstall quit: ["{identifier}", "local.screenbar.app"]', self.output.read_text())

    def test_unsigned_requires_explicit_draft(self):
        self.receipt['notarized'] = False
        self.assertNotEqual(self.generate().returncode, 0)
        self.assertFalse(self.output.exists())
        self.assertEqual(self.generate('--draft').returncode, 0)
        self.assertTrue(self.output.read_text().startswith('# DRAFT:'))

    def test_string_cannot_claim_notarization(self):
        self.receipt['notarized'] = 'false'
        self.assertNotEqual(self.generate().returncode, 0)

    def test_unnotarized_release_has_explicit_notice(self):
        self.receipt['notarized'] = False
        self.assertEqual(self.generate('--allow-unnotarized').returncode, 0)
        content = self.output.read_text()
        self.assertIn('not notarized by Apple', content)
        self.assertIn('caveats <<~EOS', content)
        self.assertNotIn('# DRAFT:', content)
        for command in ['--no-quarantine', 'xattr', 'spctl', 'postflight', 'preflight']:
            self.assertNotIn(command, content)

    def test_notarized_release_does_not_show_unnotarized_notice(self):
        self.assertEqual(self.generate().returncode, 0)
        self.assertNotIn('not been notarized', self.output.read_text())

    def test_tampered_archive_rejected(self):
        self.archive.write_bytes(b'modified-after-receipt')
        self.assertNotEqual(self.generate().returncode, 0)
        self.assertFalse(self.output.exists())

    def test_architecture_and_filename_checked(self):
        self.receipt['architectures'] = ['arm64']
        self.assertNotEqual(self.generate().returncode, 0)
        self.receipt['architectures'] = ['arm64', 'x86_64']
        self.receipt['archive'] = '../unexpected.zip'
        self.assertNotEqual(self.generate().returncode, 0)

    def test_version_and_repository_cannot_inject_ruby(self):
        self.assertNotEqual(self.generate('--repository', 'owner/repo"; system("bad")').returncode, 0)
        self.receipt['version'] = '0.1.3"'
        self.assertNotEqual(self.generate().returncode, 0)

    def test_release_repository_override(self):
        self.assertEqual(self.generate('--repository', 'another-owner/screenbar-downloads').returncode, 0)
        self.assertIn('github.com/another-owner/screenbar-downloads/', self.output.read_text())


if __name__ == '__main__':
    unittest.main()
