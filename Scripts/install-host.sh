#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
id=fdpoalagnkkkjlcknbdipkapdihcdobg
id=${NIB_EXTENSION_ID:-$id}
name=${NIB_HOST_NAME:-dev.fishink.nib}
host="${NIB_APP_DIR:-$HOME/Applications}/Nib.app/Contents/Helpers/NibHost"
dir="${NIB_HOST_DIR:-$HOME/Library/Application Support/Google/Chrome/NativeMessagingHosts}"
[[ -x "$host" ]] || { echo "找不到可执行文件 $host" >&2; exit 1; }
umask 077
python3 - "$name" "$id" "$host" "$dir" <<'PY'
import json, pathlib, re, shutil, sys
name, ext_id, host, directory = sys.argv[1:]
if not re.fullmatch(r'[a-z0-9_]+(?:\.[a-z0-9_]+)*', name) or not re.fullmatch('[a-p]{32}', ext_id):
    sys.exit('Native Host 名称或扩展 ID 无效')
extension = pathlib.Path('ChromeExtension').resolve()
if name != 'dev.fishink.nib':
    # 自定义通信名称只写入安装副本，保留源目录。
    dest = pathlib.Path(host).resolve().parents[3] / ('ChromeExtension-' + name)
    shutil.copytree(extension, dest, dirs_exist_ok=True, ignore=shutil.ignore_patterns('_metadata'))
    worker = dest / 'background.js'
    worker.write_text(worker.read_text().replace('"dev.fishink.nib"', json.dumps(name)))
    extension = dest
manifest = dict(name=name, description='Nib', type='stdio', path=str(pathlib.Path(host).resolve()),
                allowed_origins=['chrome-extension://' + ext_id + '/'])
target = pathlib.Path(directory) / (name + '.json')
target.parent.mkdir(parents=True, exist_ok=True)
target.write_text(json.dumps(manifest, indent=2) + '\n')
print('扩展 ID  ' + ext_id)
print('扩展目录  ' + str(extension))
PY
