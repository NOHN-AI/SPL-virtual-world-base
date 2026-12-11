#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""天翼 TeleAI 生图路由探针（只读探测，不提交计费任务）。

判定办法：对候选路由发一个**故意缺参数**的 POST——
  · 404 / 路由不存在   → 该路径不对
  · 400 + 参数校验错误 → 路由存在，参数名可从报错里反推
密钥只走环境变量 SR_TELEAI_KEY，不写进任何文件、不打进日志。

用法： SR_TELEAI_KEY=... python tools/probe_teleai_image.py
"""
import json
import os
import sys
import urllib.error
import urllib.request

BASE = "https://api-maas.teleai.com.cn"
KEY = os.environ.get("SR_TELEAI_KEY", "")
if not KEY:
    print("NO_KEY: 请先设置环境变量 SR_TELEAI_KEY")
    sys.exit(2)

HDRS = {"Authorization": "Bearer " + KEY, "Content-Type": "application/json;charset=UTF-8"}

CANDIDATES = [
    ("POST", "/v1/images/generations", {"model": "xing2-image", "prompt": "probe"}),
    ("POST", "/v1/images/generations", {"model": "Xing-Image2.0", "prompt": "probe"}),
    ("POST", "/aipaas/mllm/v1/xingchenImageGen/image-synthesis", {}),
    ("POST", "/aipaas/mllm/v1/xingchenImageGen/text2image", {}),
    ("POST", "/aipaas/mllm/v1/xingchenImageGen/create", {}),
    ("POST", "/v1/services/aigc/text2image/image-synthesis", {}),
    ("POST", "/aipaas/mllm/v1/xingchenVideoGen/video-synthesis", {}),  # 已知存在，做对照
]


def call(method, path, body, timeout=45):
    url = BASE + path
    data = json.dumps(body, ensure_ascii=False).encode("utf-8")
    req = urllib.request.Request(url, data=data, method=method, headers=HDRS)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.status, r.read().decode("utf-8", "replace")[:400]
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", "replace")[:400]
    except Exception as e:
        return "EXC", repr(e)[:300]


print("== GET /v1/models ==")
st, txt = call("GET", "/v1/models", None)
print(st, txt[:1200])

for method, path, body in CANDIDATES:
    st, txt = call(method, path, body)
    print("PROBE %s %s -> %s | %s" % (method, path, st, txt.replace("\n", " ")[:300]))
