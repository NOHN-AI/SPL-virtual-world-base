#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""天翼 AI 生图客户端 —— Xing-Image2.0（实测跑通的完整三步链路）

2026-12-05 实测口径（全部为实际调用得到的事实，不是文档转述）：

  ① 提交   POST https://api-maas.teleai.com.cn/aipaas/mllm/v1/aiGeneratedImage/multimodal
      body: seq_id(str,必填,自己生成的唯一串)
            model="Xing-Image2.0"
            task_id=10001                      ← 必填；20001 在此口报 "task_id is not valid"，
                                                  即这个网关只开水生图，没开图生图
            prompt(str,必填，必须在**顶层**)    ← 包进 input 里会报
                                                  Field '('body','prompt')' error: Field required
            return_mode=1                      ← 缺省是 0=push，会报"大模型结果推送模式下回告字段必传"
            resolution_ratio=[1,1]             ← [1,1]/[9,16]/[16,9]/[4,3]
            style=2                            ← 0通用 1写实 2卡通 3 3D 4素描 5中国画 6油画 7水彩 8彩铅 9像素
            batch_size=1
      resp: {"msg":"调用成功","code":"10000","requestId":"<就是上面那个 seq_id>",
             "resultUrl":"https://openapi.teleagi.cn/aipaas/lm/v1/asyncResult/query"}

  ② 回查   GET https://openapi.teleagi.cn/aipaas/lm/v1/asyncResult/query?requestId=<seq_id>
      注意域名是 **openapi.teleagi.cn**，不是 api-maas.teleai.com.cn。带同一个 Bearer key。
      处理中：{"code":"990003","message":"任务处理中"}
      完成后：code 10000, flag 1,
              data.task_result.out_text[]   改写后的提示词
              data.task_result.out_image[]  **只有路径没有域名**，形如
                  /xinghe-model/aipaas/algo_temp/<uuid>_<ts>_0_output.jpg?X-Amz-...（7200 秒有效）
              data.task_result.out_extra_message[]  num_images / width

  ③ 下载   https://api-maas.teleai.com.cn/aipaas-file/lm + out_image[0]
      **不能带 Authorization**（同视频那套）。实测只有 /aipaas-file/lm 这个前缀通：
        host+rel → nginx 404；/aipaas-file+rel → 404；/aipaas-file/lm+rel → 200 image/jpeg

为什么之前判定"这个 key 出不了图"（记录错误，别再犯）：
  · /v1/chat/completions 报 10011029「当前套餐不支持model:[Xing-Image2.0]」
    —— 那只说明 **OPENAI 协议口**不服务图像模型，不代表套餐没这个模型；
  · /aipaas/lm/v1/text/picture 报 10011013「该appid无访问权限」
    —— 那是天翼云星辰MaaS **另一个网关**，公开文档写的是它，而这个 key 的图像能力
       挂在 aiGeneratedImage 口上。
  把协议层/网关层的拒绝当成账号权限结论，是这次判断失误的根因。

密钥只走环境变量 SR_TELEAI_KEY，不写进任何文件、不打进日志。

用法：
  SR_TELEAI_KEY=*** python tools/gen_teleai_image.py --prompt "一只白猫" --style 2
"""
import argparse
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

SUBMIT = "https://api-maas.teleai.com.cn/aipaas/mllm/v1/aiGeneratedImage/multimodal"
QUERY = "https://openapi.teleagi.cn/aipaas/lm/v1/asyncResult/query?requestId=%s"
FILE_PREFIX = "https://api-maas.teleai.com.cn/aipaas-file/lm"
MODEL = "Xing-Image2.0"
TASK_ID = 10001


def _post(url, body, key=None, timeout=90):
    h = {"Content-Type": "application/json;charset=UTF-8"}
    if key:
        h["Authorization"] = "Bearer " + key
    data = json.dumps(body, ensure_ascii=False).encode("utf-8")
    req = urllib.request.Request(url, data=data, method="POST", headers=h)
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read().decode("utf-8", "replace"))


def _get(url, key=None, timeout=60):
    h = {}
    if key:
        h["Authorization"] = "Bearer " + key
    with urllib.request.urlopen(urllib.request.Request(url, headers=h), timeout=timeout) as r:
        return r.read()


def submit(key, prompt, ratio, style, batch=1):
    seq = "sr-%d" % int(time.time() * 1000)
    body = {"seq_id": seq, "model": MODEL, "task_id": TASK_ID, "prompt": prompt,
            "return_mode": 1, "resolution_ratio": ratio, "style": style,
            "batch_size": batch}
    j = _post(SUBMIT, body, key)
    if str(j.get("code")) != "10000":
        raise RuntimeError("提交失败：%s" % json.dumps(j, ensure_ascii=False)[:300])
    return seq


def wait(key, seq, budget=300):
    t0 = time.time()
    while time.time() - t0 < budget:
        raw = _get(QUERY % urllib.parse.quote(seq), key)
        j = json.loads(raw.decode("utf-8", "replace"))
        code = str(j.get("code"))
        if code == "990003":
            time.sleep(6)
            continue
        if code != "10000":
            raise RuntimeError("回查失败：%s" % raw.decode("utf-8", "replace")[:300])
        tr = (j.get("data") or {}).get("task_result") or {}
        if tr.get("out_image"):
            return tr
        time.sleep(6)
    raise TimeoutError("回查超时（%ds）" % budget)


def download(tr, out):
    rel = tr["out_image"][0]
    url = FILE_PREFIX + rel
    data = _get(url, None, timeout=180)          # 不能带 Authorization
    with open(out, "wb") as f:
        f.write(data)
    extra = {d["key"]: d["value"] for d in tr.get("out_extra_message", []) if isinstance(d, dict)}
    print("SAVED %s (%d bytes) width=%s num=%s" % (
        out, len(data), extra.get("width"), extra.get("num_images")))
    if tr.get("out_text"):
        print("REWRITE %s" % tr["out_text"][0][:200])


RATIOS = {"1:1": [1, 1], "9:16": [9, 16], "16:9": [16, 9], "4:3": [4, 3]}
STYLES = {"通用": 0, "写实": 1, "卡通": 2, "3D": 3, "素描": 4,
          "中国画": 5, "油画": 6, "水彩": 7, "彩铅": 8, "像素": 9}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--prompt", required=True)
    ap.add_argument("--ratio", default="1:1", choices=list(RATIOS))
    ap.add_argument("--style", default="卡通", choices=list(STYLES))
    ap.add_argument("--n", type=int, default=1)
    ap.add_argument("--out", default="logs/teleai_%s.jpg")
    args = ap.parse_args()

    key = os.environ.get("SR_TELEAI_KEY", "")
    if not key:
        print("NO_KEY: 设置环境变量 SR_TELEAI_KEY")
        sys.exit(2)

    seq = submit(key, args.prompt, RATIOS[args.ratio], STYLES[args.style], args.n)
    print("SUBMIT seq_id=%s" % seq)
    tr = wait(key, seq)
    out = args.out
    if "%s" in out:
        out = out % time.strftime("%H%M%S")
    os.makedirs(os.path.dirname(out) or ".", exist_ok=True)
    download(tr, out)


if __name__ == "__main__":
    main()
