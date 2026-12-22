#!/usr/bin/env python3
"""Build an isolated, preview-only app for the real window/SwiftUI animation check."""
from pathlib import Path
import argparse
import os
import plistlib
import shutil
import subprocess
import tempfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--menu-bar', action='store_true', help='Build a preview with the real menu status item instead of a standalone QA window')
parser.add_argument('--slow-fade', action='store_true', help='Slow the detail fade in this isolated copy for intermediate-frame visual checks')
args = parser.parse_args()

source = Path(__file__).resolve().parents[2]
fixture = Path(tempfile.mkdtemp(prefix='ovo-animation-regression-'))
for name in ('Package.swift', 'Sources', 'Tests', 'App'):
    item = source / name
    if item.is_dir():
        shutil.copytree(item, fixture / name)
    else:
        shutil.copy2(item, fixture / name)
(fixture / 'Tools').mkdir()
shutil.copy2(source / 'Tools/package-app.sh', fixture / 'Tools/package-app.sh')
shutil.copy2(Path(__file__).with_name('MenuAnimationProbe.swift'), fixture / 'Sources/Ovo/MenuAnimationProbe.swift')
view = fixture / 'Sources/Ovo/MenuPanelView.swift'
text = view.read_text()
if args.slow_fade:
    text = text.replace('.easeInOut(duration: 0.18)', '.easeInOut(duration: 3.0)')
for label, suffix in [('main', ''), ('detail', ', detail: true')]:
    needle = f'.modifier(MenuPanelSurface(width: session.panelWidth, height: session.panelHeight{suffix}))'
    if text.count(needle) != 1:
        raise SystemExit(f'Probe attachment changed: expected one {label} surface')
    text = text.replace(needle, needle + f'\n        .background(MenuAnimationProbe(label: "{label}", state: String(describing: session.selection), isExpanded: session.hasDetail))')
view.write_text(text)
if args.slow_fade:
    # Override only in the isolated fixture so shadow-on/off bundles share one binary.
    for filename, variable in [('OvoApp.swift', 'window'), ('MenuBarPanelController.swift', 'panel')]:
        path = fixture / 'Sources/Ovo' / filename
        code = path.read_text()
        import re
        code, count = re.subn(rf'{variable}\.hasShadow = (true|false)', rf'{variable}.hasShadow = Bundle.main.object(forInfoDictionaryKey: "OVOQAShadow") as? Bool ?? \1', code)
        if count != 1:
            raise SystemExit(f'Expected one window shadow setting in {filename}')
        path.write_text(code)
env = dict(os.environ)
env['CLANG_MODULE_CACHE_PATH'] = str(fixture / 'module-cache')
env['OVO_SCRATCH_DIR'] = str(fixture / '.build')
env['OVO_BUILD_CONFIGURATION'] = 'debug'
subprocess.run(['swift', 'build', '--disable-sandbox', '--package-path', str(fixture), '--scratch-path', env['OVO_SCRATCH_DIR']], env=env, check=True)
app = fixture / 'OVO-Animation-QA.app'
subprocess.run([str(fixture / 'Tools/package-app.sh'), str(app)], env=env, check=True)
info = app / 'Contents/Info.plist'
plist = plistlib.loads(info.read_bytes())
plist.update(OVOPreviewMode=True, OVOAnimationProbe=True, CFBundleIdentifier='dev.ovo.preview.animation.regression', CFBundleDisplayName='OVO Animation Regression')
plist['OVOPreviewMenuBar'] = args.menu_bar
if args.slow_fade:
    plist.update(CFBundleIdentifier='dev.ovo.preview.shadow.regression', CFBundleDisplayName='OVO Shadow Regression')
if args.menu_bar:
    plist.update(CFBundleIdentifier='dev.ovo.preview.animation.regression.menubar', CFBundleDisplayName='OVO Menu Animation Regression')
info.write_bytes(plistlib.dumps(plist))
subprocess.run(['/usr/bin/codesign', '--force', '--deep', '--sign', '-', str(app)], check=True)
print(f'QA_APP={app}')
if args.menu_bar:
    print('This QA app uses the real menu status item with isolated preview data. Open its status item through CUA before clicking a site.')
print('Launch this preview with CUA; click a site, switch sites, Escape, then rapidly Command-N / Escape / Command-N.')
print('Analyze /private/tmp/ovo-animation-trace.jsonl with analyze.py. No production source was changed.')
