#!/bin/bash
set -euo pipefail
exec python3 - <<'PY'
import json, os, pathlib, socket, struct, sys, uuid
path = os.environ.get("NIB_TEST_SOCKET") or str(pathlib.Path.home() / "Library/Application Support/dev.fishink.nib/bridge.sock")
req = dict(v=1, requestId=str(uuid.uuid4()), profileId="", message={"status": {}})
body = json.dumps(req).encode()
try:
    with socket.socket(socket.AF_UNIX) as client:
        client.settimeout(3)
        client.connect(path)
        client.sendall(struct.pack("<I", len(body)) + body)
        with client.makefile("rb") as stream:
            size, = struct.unpack("<I", stream.read(4))
            if not 0 < size <= 1048576:
                sys.exit("状态帧长度异常")
            reply = json.loads(stream.read(size))
            if any(reply[k] != req[k] for k in ("v","requestId","profileId")):
                sys.exit("状态帧不匹配")
            print(json.dumps((reply["message"].get("statusResult") or reply["message"]["snapshot"])["_0"], ensure_ascii=False, indent=2))
except (OSError, ValueError, KeyError, struct.error) as error:
    sys.exit(f"无法查询桥接状态，请确认落笔 rc7 或更新版本已启动（{error}）")
PY
