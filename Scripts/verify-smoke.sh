#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 - <<'PYID'
import base64, hashlib, json, pathlib, sys
# 在触发任何浏览器测试前检查两个启动入口，避免临时 HOME 触发系统钥匙串提示。
for script in ('dom.mjs', 'e2e.mjs'):
    source = (pathlib.Path('Tests/Chrome') / script).read_text()
    for launch in source.split('spawn(')[1:]:
        args = launch.split(']', 1)[0]
        for flag in ('--headless=new', '--use-mock-keychain', '--no-first-run', '--no-default-browser-check'):
            if '"' + flag + '"' not in args:
                sys.exit(f'{script} 缺少 {flag}')
print('PASS Chrome 无头模式与模拟钥匙串参数')
root = pathlib.Path('ChromeExtension')
manifest = json.loads((root / 'manifest.json').read_text())
if manifest['default_locale'] != 'zh_CN' or manifest['name'] != '__MSG_extName__':
    sys.exit('扩展显示名未使用本地化消息')
for locale, name in [('zh_CN', '落笔'), ('en', 'Nib')]:
    messages = json.loads((root / '_locales' / locale / 'messages.json').read_text(encoding='utf-8'))
    if messages['extName']['message'] != name:
        sys.exit('扩展显示名错误 ' + locale)
print('PASS Chrome 中英文显示名')
key = base64.b64decode(manifest['key'], validate=True)
ext_id = hashlib.sha256(key).hexdigest()[:32].translate(str.maketrans('0123456789abcdef', 'abcdefghijklmnop'))
if f'id={ext_id}\n' not in pathlib.Path('Scripts/install-host.sh').read_text():
    sys.exit('Native Host 扩展 ID 与公钥不符')
print('PASS 固定扩展 ID', ext_id)
PYID
# 所有写操作限于临时目录，验收不重装应用、不改日用 Chrome 清单。
stage=$(mktemp -d "${TMPDIR:-/tmp}/nib-release-XXXXXX")
app="$stage/Nib.app"
dir="$stage/验收"
mkdir "$dir"
NIB_APP_DIR="$stage" Scripts/build-app.sh
codesign --verify --deep --strict "$app"
python3 - "$app/Contents" <<'PYAPP'
import json, pathlib, plistlib, subprocess, sys
contents = pathlib.Path(sys.argv[1])
info = plistlib.loads((contents / 'Info.plist').read_bytes())
keys = ('CFBundleName', 'CFBundleDisplayName')
if (info['LSHasLocalizedDisplayName'] is not True or info['CFBundleDevelopmentRegion'] != 'en'
        or info['CFBundleLocalizations'] != ['en', 'zh-Hans'] or any(info[k] != 'Nib' for k in keys)):
    sys.exit('应用显示名配置错误')
if info['CFBundleShortVersionString'] != json.loads(pathlib.Path('ChromeExtension/manifest.json').read_text())['version']:
    sys.exit('应用与扩展版本不一致')
for locale, name in [('zh-Hans', '落笔'), ('en', 'Nib')]:
    path = contents / 'Resources' / (locale + '.lproj') / 'InfoPlist.strings'
    path.read_text(encoding='utf-8')
    values = json.loads(subprocess.check_output(['plutil', '-convert', 'json', '-o', '-', path]))
    if any(values[k] != name for k in keys):
        sys.exit('应用显示名错误 ' + locale)
print('PASS macOS 中英文显示名')
PYAPP
NIB_E2E_HOST="$app/Contents/Helpers/NibHost" Scripts/test.sh
node Tests/Chrome/worker.mjs
node Tests/Chrome/dom.mjs
"$app/Contents/MacOS/Nib" --benchmark
start=$(python3 -c 'import time; print(time.time_ns())')
"$app/Contents/MacOS/Nib" --render-ui-snapshots "$dir"
python3 - "$dir" "$start" <<'PY'
import pathlib,sys,struct
for name,width in zip(('01-float-web','02-float-video','03-float-desktop','04-toast','05-drawer','05-drawer-empty','05-drawer-drafts','06-settings','01-float-dark','05-drawer-search'),(1240,1240,1240,None,760,760,760,840,1240,760)):
    file=pathlib.Path(sys.argv[1])/(name+'.png')
    data=file.read_bytes()
    if file.stat().st_mtime_ns < int(sys.argv[2]) or len(data)<1024 or not data.startswith(b'\x89PNG\r\n\x1a\n') or data[-8:-4]!=b'IEND':
        sys.exit('PNG 无效或未更新 '+name)
    w,h=struct.unpack('>II',data[16:24])
    if (name=='05-drawer-empty' and h!=400) or (name=="05-drawer-drafts" and h!=644) or not w or not h or (width and w!=width) or (not width and h!=72):
        sys.exit('截图尺寸异常 '+name)
print('PASS 十张 2x 实机截图')
PY
echo "验收产物 $stage"
