#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
技能演出片段生成器 —— 天翼 Xing-Video2.1 文生视频
================================================================================
实测口径（2026-12-05 探测结论，全部为实际调用得到的事实）：
  · 模型 id：Xing-Video2.1（产品名 Xing-Video2.0，算法版本号 2.1）
  · 提交：POST /aipaas/mllm/v1/xingchenVideoGen/video-synthesis
          （文档写的 /v1/services/aigc/... 会报 input.media 不能为空，文生视频走不通）
  · 轮询：GET /v1/tasks/{task_id} → output.task_status
  · 下载：/aipaas-file/lm + output.video_url，**不能带 Authorization 头**（带了报 S3 InvalidArgument）
  · 硬约束：duration ∈ [5.0, 15.0]（做不了 2–4 秒）；resolution ∈ {720P, 480P}
  · 签名 URL 有效期 7200 秒，必须及时落盘

密钥只走环境变量 SR_TELEAI_KEY，不写进任何文件、不打进日志。

用法：
    set SR_TELEAI_KEY=...
    python tools/gen_skill_fx_videos.py --dry-run          # 只打印提示词
    python tools/gen_skill_fx_videos.py --only 星陨 终式    # 只跑指定技能
"""

import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.request

BASE = "https://api-maas.teleai.com.cn"
SUBMIT_PATH = "/aipaas/mllm/v1/xingchenVideoGen/video-synthesis"
TASK_PATH = "/v1/tasks/%s"
FILE_PREFIX = "/aipaas-file/lm"
MODEL = "Xing-Video2.1"

# 统一的画面口径：斜 45° 等距俯视、赛璐璐、单角色、收势回到待机（便于抽帧与循环）
STYLE = ("日式动画赛璐璐风格，干净线稿，两段式平涂阴影，明亮高饱和，"
         "斜 45 度俯视等距视角的低魔中世纪奇幻世界，石板广场，"
         "镜头固定不动，单一角色居中施法，画面无任何文字与字幕，"
         "起手—释放—收势回到待机姿态")

SKILLS = [
    ("starfall", "星陨",
     "一名灰袍施法者高举法杖，夜空裂开，一颗拖着白金色尾焰的陨石垂直坠落，"
     "砸在石板广场上炸起环形尘土与碎光，地面裂纹向外蔓延，随后烟尘散去施法者放下手臂"),
    ("atm_collapse", "大气坍缩",
     "一名青袍施法者双手向内合拢，周围的空气肉眼可见地向一个点挤压塌陷，"
     "形成旋转的透明气旋，地面上的碎石与草屑被吸向中心，随后气旋溃散、尘埃落地"),
    ("chain_hex", "连锁咒",
     "一名黑袍施法者向前推出双掌，蓝白色电弧从指尖窜出，在广场上竖立的三根石柱之间"
     "来回跳跃串联，每次跳转都迸出细小电火花，最后电弧熄灭、石柱表面留下焦痕"),
    ("final_form", "终式",
     "一名皮甲剑士压低长剑蓄势，向前踏出一步做直线突进，剑身划出一道冷白色弧形剑光，"
     "收剑时剑尖轻颤，脚下的尘土被气流掀起一圈，随后回到待机站姿"),
    ("armor_break", "裂甲斩",
     "一名重甲剑士双手握剑高举过头，自上而下重劈在一面木盾上，木盾裂开飞散出木屑，"
     "剑势压得对手后退半步，收剑时盾片继续落地弹跳"),
    ("gale_flurry", "疾风连斩",
     "一名轻装剑士化作数道残影向前连续横斩四剑，每一剑都带出一缕淡绿色风痕，"
     "最后收剑站定，风痕在空气中逐渐消散"),
]


def _req(url, method="GET", headers=None, body=None, timeout=90):
    data = json.dumps(body, ensure_ascii=False).encode("utf-8") if body is not None else None
    req = urllib.request.Request(url, data=data, method=method, headers=headers or {})
    if data is not None:
        req.add_header("Content-Type", "application/json;charset=UTF-8")
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read().decode("utf-8"))


def submit(key, prompt, duration, resolution, ratio):
    body = {"model": MODEL,
            "input": {"prompt": prompt},
            "parameters": {"resolution": resolution, "ratio": ratio,
                           "duration": duration, "watermark": False}}
    return _req(BASE + SUBMIT_PATH, "POST",
                {"Authorization": "Bearer " + key}, body)


def poll(key, task_id, budget, interval):
    waited = 0
    while waited < budget:
        d = _req(BASE + (TASK_PATH % task_id), "GET", {"Authorization": "Bearer " + key})
        st = ((d.get("output") or {}).get("task_status") or "UNKNOWN")
        if st in ("SUCCEEDED", "FAILED"):
            return st, d
        time.sleep(interval)
        waited += interval
    return "TIMEOUT", {}


def download(url_suffix, path):
    # 下载必须不带 Authorization
    req = urllib.request.Request(BASE + FILE_PREFIX + url_suffix)
    with urllib.request.urlopen(req, timeout=300) as r, open(path, "wb") as f:
        while True:
            chunk = r.read(1 << 20)
            if not chunk:
                break
            f.write(chunk)
    return os.path.getsize(path)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default="Enlil Continent/assets-py/skill_fx")
    ap.add_argument("--duration", type=float, default=5.0)
    ap.add_argument("--resolution", default="720P", choices=["720P", "480P"])
    ap.add_argument("--ratio", default="16:9")
    ap.add_argument("--only", nargs="*", default=[], help="按中文技能名筛选")
    ap.add_argument("--budget", type=int, default=900, help="单条轮询上限（秒）")
    ap.add_argument("--interval", type=int, default=10)
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()

    try:
        sys.stdout.reconfigure(encoding="utf-8")
    except Exception:
        pass

    picked = [s for s in SKILLS if not args.only or s[1] in args.only]
    if not picked:
        print("没有匹配的技能，可用：%s" % "、".join(s[1] for s in SKILLS))
        return 2

    if args.dry_run:
        for _code, cn, desc in picked:
            print("=== %s ===\n%s。%s\n" % (cn, desc, STYLE))
        return 0

    key = os.environ.get("SR_TELEAI_KEY", "").strip()
    if not key:
        print("[err] 环境变量 SR_TELEAI_KEY 未设置（密钥不落盘）")
        return 2

    out_dir = os.path.join(os.getcwd(), args.out)
    os.makedirs(out_dir, exist_ok=True)

    jobs = []
    for code, cn, desc in picked:
        prompt = "%s。%s" % (desc, STYLE)
        try:
            d = submit(key, prompt, args.duration, args.resolution, args.ratio)
        except urllib.error.HTTPError as e:
            print("[submit失败] %s → HTTP %s %s" % (cn, e.code, e.read()[:300]))
            continue
        out = d.get("output") or {}
        tid = out.get("task_id")
        print("[提交] %s → task_id=%s status=%s request_id=%s"
              % (cn, tid, out.get("task_status"), d.get("request_id")))
        jobs.append((code, cn, tid))
        time.sleep(2)

    ok, bad = [], []
    for code, cn, tid in jobs:
        if not tid:
            bad.append((cn, "无 task_id"))
            continue
        t0 = time.time()
        st, d = poll(key, tid, args.budget, args.interval)
        out = d.get("output") or {}
        if st != "SUCCEEDED":
            bad.append((cn, "%s %s" % (st, (d.get("message") or out.get("code") or ""))))
            continue
        vurl = out.get("video_url") or ""
        path = os.path.join(out_dir, "%s.mp4" % code)
        try:
            size = download(vurl, path)
        except Exception as e:
            bad.append((cn, "下载失败 %s" % e))
            continue
        u = d.get("usage") or {}
        ok.append((cn, path, size, u))
        print("[完成] %s → %s (%.2f MB, %ss, %sfps, %s×%s) 耗时 %.0fs"
              % (cn, os.path.relpath(path, os.getcwd()), size / 1048576.0,
                 u.get("duration"), u.get("fps"),
                 u.get("output_width"), u.get("output_height"), time.time() - t0))

    print("\n=== 汇总：%d 成功 / %d 失败 ===" % (len(ok), len(bad)))
    for cn, why in bad:
        print("  [失败] %s：%s" % (cn, why))
    return 0 if ok else 3


if __name__ == "__main__":
    raise SystemExit(main())
