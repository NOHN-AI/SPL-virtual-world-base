#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""百炼 qwen-image 图生图 —— 按 NPC 立绘出「角色三视图设定图」

接口口径（2026-12-05 实测，非抄文档）：
  POST https://<workspace>.cn-beijing.maas.aliyuncs.com/api/v1/services/aigc/multimodal-generation/generation
  同步接口，直接返回图片 URL（无需异步回查）。
  body: {"model":"qwen-image-3.0-pro",
         "input":{"messages":[{"role":"user","content":[{"image":"<url|data uri>"},{"text":"..."}]}]},
         "parameters":{"size":"宽*高","n":1}}
  resp: output.choices[0].message.content[] 里 {type:"image", image:"<签名OSS url>"}
        usage 带 output_width/output_height/input_image_count
  另一条 /api/v1/services/aigc/image-generation/generation 是异步口，
  本 key 报 403「current user api does not support synchronous calls」，不用它。

产物用途：给图生 3D（Rodin 多视图）当输入，所以一张图里放同一角色的
正面 / 侧面 / 背面，一致性靠单次生成保证，之后用 --slice 本地切成三张。

密钥只走环境变量 SR_BAILIAN_KEY，不写进任何文件、不打进日志。

用法：
  SR_BAILIAN_KEY=*** python tools/gen_turnarounds_qwen.py --only guard
  SR_BAILIAN_KEY=*** python tools/gen_turnarounds_qwen.py --all --slice
"""
import argparse
import base64
import json
import os
import sys
import urllib.error
import urllib.request

HOST = "https://llm-rxf9opj3jj9cp9p6.cn-beijing.maas.aliyuncs.com"
PATH = "/api/v1/services/aigc/multimodal-generation/generation"
MODEL = "qwen-image-3.0-pro"

# (短名, 参考立绘, 一句话身份, 随身物品清单) —— 外观细节交给参考图，
# 但"手上/身上到底有什么"必须逐角色点名：2026-12-05 实测，上一版 prompt 里
# 举了"长枪、剑、盾牌"当例子，结果给没有武器的农夫和商人硬塞了武器。
ROSTER = [
    ("guard", "Enlil Continent/assets-2d/art/npc_guard.png", "城门卫兵",
     "右手一杆长枪（银白枪头、木色枪杆、枪头下系蓝色穗饰）"),
    ("smith", "Enlil Continent/assets-2d/art/npc_smith.png", "铁匠",
     "右手一把长木柄铁锤；除此之外没有武器，不要给他剑或盾"),
    ("farmer", "Enlil Continent/assets-2d/art/npc_farmer.png", "农妇",
     "右手一只装满胡萝卜与绿叶菜的藤编菜篮；她没有武器，不要给她长枪、剑或盾"),
    ("merchant", "Enlil Continent/assets-2d/art/npc_merchant.png", "行商",
     "左肩背一只米白色大布囊（袋口扎紧）；他只有随身行囊，不要给他长枪、剑或盾"),
    ("scholar", "Enlil Continent/assets-2d/art/npc_scholar.png", "学者",
     "双手展开一幅画卷/卷轴；不要给他武器"),
    ("elder", "Enlil Continent/assets-2d/art/npc_elder.png", "长者",
     "右手一根弯曲的木拐杖；不要给她武器"),
    ("villager", "Enlil Continent/assets-2d/art/npc_villager.png", "村民",
     "左手一根直立的长木杖；不要给他武器"),
    ("boy", "Enlil Continent/assets-2d/art/npc_boy.png", "少年",
     "手上没有任何器具（双手叉腰），不要给他任何道具"),
]

SHEET = (
    "把参考图里的角色做成一张角色设定三视图：同一个角色的正面、侧面、背面三个全身像"
    "水平并排，严格保持参考图人物的脸型、发色发型、服装款式、配色、配饰、身高比例完全一致，"
    "三个人像是同一个人，只是朝向不同。统一标准 A-pose 站姿（双臂自然微张、双腿并拢直立），"
    "脚底在同一条水平线上，全身完整入画不裁切，头身比例一致。"
    "随身物品规则：参考图里角色手上或身上**确实存在**的物品，必须在三个视图中都完整保留、"
    "形态一致、携带方式符合该朝向的物理逻辑；"
    "参考图中**没有**的物品一律不许添加——角色没有武器就不要给他任何武器、盾牌或额外装备。"
    "本角色的随身物品清单（仅此这些，不得增删）：{props}。"
    "日式动画赛璐璐风格，干净深色线稿，两段式平涂阴影，明亮高饱和配色。"
    "纯色浅灰背景，画面中不要出现任何文字、标注、数字、箭头、logo、水印、边框，"
    "不要出现第二个人物。"
)

SLICE_W = 3  # 一张 sheet 切三份


def data_uri(path):
    with open(path, "rb") as f:
        raw = f.read()
    return "data:image/png;base64," + base64.b64encode(raw).decode("ascii")


def gen(key, ref_path, prompt, size, n=1, attempts=3):
    body = {
        "model": MODEL,
        "input": {"messages": [{"role": "user", "content": [
            {"image": data_uri(ref_path)}, {"text": prompt}]}]},
        "parameters": {"n": n},
    }
    if size:
        body["parameters"]["size"] = size
    data = json.dumps(body, ensure_ascii=False).encode("utf-8")
    last = ("EXC", {"error": "not attempted"})
    for i in range(attempts):
        req = urllib.request.Request(
            HOST + PATH,
            data=data,
            method="POST",
            headers={"Authorization": "Bearer " + key, "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=420) as r:
                return r.status, json.loads(r.read().decode("utf-8", "replace"))
        except urllib.error.HTTPError as e:
            return e.code, json.loads(e.read().decode("utf-8", "replace") or "{}")
        except Exception as e:
            # 读超时/连接中断：重试，且不能让一张把整批带崩（2026-12-05 villager 就是这样崩的）
            last = ("EXC", {"error": repr(e)[:200]})
            print("RETRY %d/%d %s" % (i + 1, attempts, repr(e)[:120]), flush=True)
    return last


def urls_of(j):
    out = []
    for ch in (j.get("output") or {}).get("choices", []):
        for item in ((ch.get("message") or {}).get("content") or []):
            if isinstance(item, dict) and item.get("image"):
                out.append(item["image"])
    return out


def download(url, path):
    with urllib.request.urlopen(urllib.request.Request(url), timeout=180) as r:
        data = r.read()
    with open(path, "wb") as f:
        f.write(data)
    print("DL %s (%d bytes)" % (path, len(data)))


def slice_sheet(path, outdir, short):
    from PIL import Image
    im = Image.open(path)
    w, h = im.size
    pw = w // SLICE_W
    for i, name in enumerate(["front", "side", "back"]):
        box = (i * pw, 0, (i + 1) * pw if i < SLICE_W - 1 else w, h)
        p = os.path.join(outdir, "%s_%s.png" % (short, name))
        im.crop(box).save(p)
        print("SLICE %s (%dx%d)" % (p, box[2] - box[0], h))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", default="")
    ap.add_argument("--all", action="store_true")
    ap.add_argument("--slice", action="store_true")
    ap.add_argument("--size", default="2048*2048",
                    help="出图尺寸；写死 2048*2048 是为了三视图横向排布，"
                         "默认值放任模型自选会出竖构图（实测 smith/farmer/merchant 变 1616x2560）")
    ap.add_argument("--outdir", default="Enlil Continent/assets-src/turnaround")
    args = ap.parse_args()

    key = os.environ.get("SR_BAILIAN_KEY", "")
    if not key:
        print("NO_KEY: 设置环境变量 SR_BAILIAN_KEY")
        sys.exit(2)
    os.makedirs(args.outdir, exist_ok=True)

    want = [x.strip() for x in args.only.split(",") if x.strip()]
    todo = [r for r in ROSTER if (args.all or r[0] in want)]
    if not todo:
        print("NOTHING_TO_DO（--only 短名 或 --all）")
        sys.exit(2)

    for short, ref, role, props in todo:
        if not os.path.exists(ref):
            print("SKIP %s 参考图不存在 %s" % (short, ref))
            continue
        st, j = gen(key, ref, SHEET.format(props=props), args.size)
        us = urls_of(j)
        if st != 200 or not us:
            print("FAIL %s http=%s %s" % (short, st, json.dumps(j, ensure_ascii=False)[:400]))
            continue
        out = os.path.join(args.outdir, "%s_sheet.png" % short)
        download(us[0], out)
        u = j.get("usage") or {}
        print("OK %s role=%s %sx%s input_image_count=%s" % (
            short, role, u.get("output_width"), u.get("output_height"),
            u.get("input_image_count")))
        if args.slice:
            slice_sheet(out, args.outdir, short)


if __name__ == "__main__":
    main()
