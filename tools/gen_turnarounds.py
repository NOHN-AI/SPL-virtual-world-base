#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""天翼星辰 MaaS 文生图 —— 角色三视图设定图生成器

接口口径（2026-12-05 从天翼云官方文档抄录，非推测）：
  · 文生图  POST /aipaas/lm/v1/text/picture
      body: seq_id(str,必填) task_id(int,固定 10001) prompt(str,必填)
            resolution_ratio([1,1]|[9,16]|[16,9]|[4,3]) style(int) batch_size(<=4)
            return_mode(0=push 需 callback_url, 1=pull)
      style 字典：0通用 1写实 **2卡通** 3 3D 4素描 5中国画 6油画 7水彩 8彩铅 9像素
      resp: {code,msg,requestId}
  · 回查    GET /aipaas/lm/v1/asyncResult/query?requestId=xxx
  · 图生图  POST /aipaas/lm/v1/picture/picture task_id=20001
      —— 它的 style 是固定滤镜主题（冬日暖阳/薰衣草/宇航员/梅花汉服/圣诞/街景机甲/
         龙年大吉/东北往事/时代风华…），**不是"按参考图生成"**，
         所以做不了"照立绘出三视图"，本脚本因此只用文生图。

能力限制（重要，别自欺）：
  1. 文生图没有图片输入参数 → 角色长相只能靠 prompt 文字复刻，无法以立绘为条件；
  2. 没有 seed 参数 → 同一 prompt 两次结果不保证一致；
     所以把正/侧/背压在**一张图里一次生成**，一致性由单次生成保证，再本地切三张。

2026-12-05 账号权限实测（两条独立路径一致，别重复探测）：
  · GET /v1/models 只有 6 个模型，无任何图像模型；
  · 按名直调 POST /v1/chat/completions {model:"Xing-Image2.0"}
    → 403 code 10011029「当前套餐不支持model:[Xing-Image2.0]」；
    对照 Xing-Video2.1 报的是 400 code 10011048「当前套餐模型[Xing-Video2.1]
    不支持该协议:OPENAI」——视频在套餐内，只是不走 OPENAI；xing-vl2.0 走 OPENAI 直接 200。
    → 套餐是按模型逐个放开的，卡点是套餐绑定，不是路由找不到。
  · 星辰MaaS 老网关 POST /aipaas/lm/v1/text/picture
    → 403 code 10011013「该appid无访问权限」（算法 2202007）；图生图 2202001 同样。
  → 结论：Xing-Image2.0 在平台上确实存在，但要先在控制台把这个 API Key 所属
    套餐/应用加上该模型，脚本才跑得通。开通后先 `--only guard` 出一张验收。

密钥只走环境变量 SR_TELEAI_KEY，不写进任何文件、不打进日志。

用法：
  SR_TELEAI_KEY=*** python tools/gen_turnarounds.py --only guard --dry-run
  SR_TELEAI_KEY=*** python tools/gen_turnarounds.py --only guard
"""
import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

BASE = "https://api-maas.teleai.com.cn"
SUBMIT = "/aipaas/lm/v1/text/picture"
QUERY = "/aipaas/lm/v1/asyncResult/query?requestId=%s"
TASK_ID = 10001
STYLE_CARTOON = 2
RATIO = [16, 9]          # 三视图横排

# 8 个 NPC 原型的外观口径，逐条对着 assets-2d/art/npc_*.png 目视核对后写成文字。
# 每条 = (文件名短名, 立绘路径, 外观描述)
ROSTER = [
    ("guard", "Enlil Continent/assets-2d/art/npc_guard.png",
     "年轻男性卫兵，深藏蓝色双排扣军装与金色纽扣肩章，同色长裤与黑靴，"
     "左肩披深蓝色长披风，头戴藏蓝军帽（帽徽为金色星形），右手握一柄长枪"
     "（枪头为银白刃、枪身木色、枪头下系蓝色水晶饰），深棕短发"),
    ("smith", "Enlil Continent/assets-2d/art/npc_smith.png",
     "中年铁匠，粗壮体格，短褐无袖皮围裙与护臂，腰系皮带挂铁锤，"
     "卷边长裤与厚底靴，深棕短发与络腮胡，肩头搭一条毛巾"),
    ("farmer", "Enlil Continent/assets-2d/art/npc_farmer.png",
     "老年农夫，粗布短褂与麻绳腰带， patched 长裤，草编斗笠与布鞋，"
     "手持木锄，灰白短发与皱纹面孔"),
    ("merchant", "Enlil Continent/assets-2d/art/npc_merchant.png",
     "中年商人，深色长袍外罩绣花马甲与钱袋腰带，头巾或软帽，"
     "手持账簿与算珠，圆脸微胖"),
    ("scholar", "Enlil Continent/assets-2d/art/npc_scholar.png",
     "学者，灰蓝长衫与白色交领内衬，腰悬玉佩与书卷，束发木簪，"
     "手持竹简，清瘦长者"),
    ("elder", "Enlil Continent/assets-2d/art/npc_elder.png",
     "村落长者，深褐宽袖长袍与披肩，白发白须，拄木杖，布鞋"),
    ("villager", "Enlil Continent/assets-2d/art/npc_villager.png",
     "普通村民，米色粗麻衬衫与深棕背带裤，草帽，卷袖，布鞋"),
    ("boy", "Enlil Continent/assets-2d/art/npc_boy.png",
     "少年，短打青布衣与腰带，短裤与草鞋，短发，身形瘦小，手拎木桶"),
]

SHEET = ("角色设定三视图：同一个角色的正面、侧面、背面三个全身立绘水平并排，"
         "严格同一人物、同一服装、同一配色、同一身高比例，"
         "标准 A-pose 站姿（双臂自然微张），正面朝向观众，"
         "日式动画卡通风格，干净利落的深色线稿，两段式平涂阴影，明亮高饱和配色，"
         "全身完整入画不裁切，脚底在同一水平线上，"
         "纯色浅灰背景，画面无任何文字、标注、数字、logo、水印、边框，无第二个人物")

NEG = "写实照片风, 3D 渲染, 厚涂, 多个人物, 文字, 标注, 数字, 水印, logo, 边框, 裁切, 半身"


def _req(url, method="GET", headers=None, body=None, timeout=60):
    data = json.dumps(body, ensure_ascii=False).encode("utf-8") if body is not None else None
    req = urllib.request.Request(url, data=data, method=method, headers=headers or {})
    if data is not None:
        req.add_header("Content-Type", "application/json;charset=UTF-8")
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.status, r.read().decode("utf-8", "replace")


def _hdr(key, extra_app_id=None):
    h = {"Authorization": "Bearer " + key}
    if extra_app_id:
        h["X-APP-ID"] = extra_app_id
    return h


def submit(key, prompt, app_id=None, dry=False):
    seq = "sr-%d" % int(time.time() * 1000)
    body = {"seq_id": seq, "task_id": TASK_ID, "prompt": prompt,
            "resolution_ratio": RATIO, "style": STYLE_CARTOON,
            "batch_size": 1, "return_mode": 1}
    if dry:
        print("DRY seq_id=%s body=%s" % (seq, json.dumps(body, ensure_ascii=False)[:400]))
        return None
    st, txt = _req(BASE + SUBMIT, "POST", _hdr(key, app_id), body)
    print("SUBMIT %s -> %s %s" % (SUBMIT, st, txt[:300]))
    try:
        j = json.loads(txt)
    except Exception:
        return None
    rid = j.get("requestId") or (j.get("data") or {}).get("requestId")
    if str(j.get("code")) not in ("10000", "0") or not rid:
        print("SUBMIT_FAILED code=%s msg=%s" % (j.get("code"), j.get("msg")))
        return None
    return rid


def poll(key, rid, app_id=None, budget=300):
    t0 = time.time()
    while time.time() - t0 < budget:
        st, txt = _req(BASE + (QUERY % urllib.parse.quote(rid)), "GET", _hdr(key, app_id))
        j = {}
        try:
            j = json.loads(txt)
        except Exception:
            pass
        blob = json.dumps(j, ensure_ascii=False)
        done = any(k in blob for k in ("http", "image_url", "picUrl", "imageUrl"))
        print("POLL %.0fs %s -> %s" % (time.time() - t0, st, blob[:400]))
        if done:
            return j
        time.sleep(6)
    return None


def urls_of(obj):
    out = []

    def walk(x):
        if isinstance(x, dict):
            for v in x.values():
                walk(v)
        elif isinstance(x, list):
            for v in x:
                walk(v)
        elif isinstance(x, str) and x.startswith("http"):
            out.append(x)
    walk(obj)
    return out


def download(url, path):
    req = urllib.request.Request(url)
    try:
        with urllib.request.urlopen(req, timeout=120) as r:
            data = r.read()
    except urllib.error.HTTPError as e:
        print("DL %s -> HTTP %s（再试免鉴权）" % (url[:90], e.code))
        with urllib.request.urlopen(urllib.request.Request(url), timeout=120) as r:
            data = r.read()
    with open(path, "wb") as f:
        f.write(data)
    print("DL %s -> %s (%d bytes)" % (url[:90], path, len(data)))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", default="", help="只跑某个短名，如 guard")
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--app-id", default=os.environ.get("SR_TELEAI_APP_ID", ""))
    ap.add_argument("--outdir", default="Enlil Continent/assets-src/turnaround")
    args = ap.parse_args()

    key = os.environ.get("SR_TELEAI_KEY", "")
    if not key and not args.dry_run:
        print("NO_KEY: 设置环境变量 SR_TELEAI_KEY")
        sys.exit(2)
    if not args.dry_run:
        os.makedirs(args.outdir, exist_ok=True)

    for short, ref, look in ROSTER:
        if args.only and args.only != short:
            continue
        prompt = "%s。外观：%s。避免出现：%s" % (SHEET, look, NEG)
        rid = submit(key, prompt, args.app_id or None, args.dry_run)
        if args.dry_run or not rid:
            continue
        res = poll(key, rid, args.app_id or None)
        if not res:
            print("TIMEOUT %s" % short)
            continue
        us = urls_of(res)
        if not us:
            print("NO_URL %s raw=%s" % (short, json.dumps(res, ensure_ascii=False)[:400]))
            continue
        download(us[0], os.path.join(args.outdir, "%s_sheet.png" % short))
        break          # 试产：一次只出一张，确认风格与鉴权后再批跑


if __name__ == "__main__":
    main()
