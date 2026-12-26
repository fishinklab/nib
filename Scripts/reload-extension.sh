#!/bin/bash
set -euo pipefail
exec python3 - <<'PY'
import json, os, pathlib, socket, struct, sys, uuid

path = os.environ.get("NIB_TEST_SOCKET") or pathlib.Path.home() / "Library/Application Support/dev.fishink.nib/bridge.sock"
request = dict(v=1, requestId=str(uuid.uuid4()), profileId="", message={"reload": {}})
body = json.dumps(request).encode()
try:
    with socket.socket(socket.AF_UNIX) as client:
        client.settimeout(3)
        client.connect(str(path))
        client.sendall(struct.pack("<I", len(body)) + body)
        with client.makefile("rb") as stream:
            size, = struct.unpack("<I", stream.read(4))
            if not 0 < size <= 1048576:
                sys.exit("控制帧长度异常")
            reply = json.loads(stream.read(size))
except (OSError, ValueError, struct.error) as error:
    sys.exit(f"请确认落笔 rc5 或更新版本已启动（{error}）")
if reply != request:
    sys.exit(reply.get("message", {}).get("error", {}).get("_0", "刷新请求未获确认"))
print("已向连接中的扩展发送刷新指令")
PY
