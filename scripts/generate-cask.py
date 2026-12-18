"""Generate a Cask from the exact packaged archive, never from a placeholder SHA."""
import argparse
import hashlib
import json
import pathlib
import re

parser = argparse.ArgumentParser()
parser.add_argument('--manifest', type=pathlib.Path, required=True)
parser.add_argument('--output', type=pathlib.Path, required=True)
parser.add_argument('--repository', default='sonokr/screenbar-releases')
mode = parser.add_mutually_exclusive_group()
mode.add_argument('--draft', action='store_true')
mode.add_argument('--allow-unnotarized', action='store_true')
args = parser.parse_args()
manifest = json.loads(args.manifest.read_text())
version = manifest['version']
if not re.fullmatch(r'\d+\.\d+\.\d+(?:-[A-Za-z0-9.-]+)?', version):
    raise SystemExit('Invalid release version')
if not re.fullmatch(r'[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+', args.repository):
    raise SystemExit('Invalid GitHub repository')
expected_name = f'Rim-{version}-universal.zip'
if manifest['archive'] != expected_name or manifest['architectures'] != ['arm64', 'x86_64']:
    raise SystemExit('Expected the Universal Binary release archive')
archive = args.manifest.parent / expected_name
digest = hashlib.sha256(archive.read_bytes()).hexdigest()
if digest != manifest['sha256']:
    raise SystemExit('Archive does not match the release manifest')
unnotarized = manifest.get('notarized') is not True
if unnotarized and not (args.draft or args.allow_unnotarized):
    raise SystemExit('Choose --draft for local review or --allow-unnotarized for an explicitly disclosed test release.')
header = '# DRAFT: local preview, not a published or notarized release.\n' if args.draft else ''
if unnotarized and args.allow_unnotarized:
    header = '# Ad-hoc signed test release; not notarized by Apple.\n'
notice = '''
  caveats <<~EOS
    Rim is ad-hoc signed and has not been notarized by Apple.
    macOS may require you to approve its first launch in Privacy & Security.
    Dismiss the warning with Done, then open Privacy & Security and choose Open Anyway.
    If Rim is not listed, quit and reopen System Settings to refresh it.
    https://support.apple.com/102445
  EOS
''' if unnotarized else ''
content = header + f'''cask "rim" do
  version "{version}"
  sha256 "{digest}"

  url "https://github.com/{args.repository}/releases/download/v#{{version}}/Rim-#{{version}}-universal.zip"
  name "Rim"
  desc "Control menu bar visibility per display"
  homepage "https://github.com/{args.repository}"

  depends_on macos: :tahoe

  app "Rim.app"

  uninstall quit: ["io.github.sonokr.rim", "local.screenbar.app"]
{notice}end
'''
# Quit also lists the pre-0.1.8 identifier (local.screenbar.app) so a copy
# installed before the rename is still asked to quit and restore.
# No zap stanza: removing the recovery journal before restoration can strand
# native settings. Keep the small user-state directory on uninstall.
args.output.parent.mkdir(parents=True, exist_ok=True)
args.output.write_text(content)
print(args.output)
