#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
LLM 人设生成器 —— 按 agent-engine 的六个自设模块生成 NPC 人设并落为可注入种子
================================================================================
设计边界（与 demo/persona/__init__.py 的三条铁律对齐）：

1. 本脚本不在世界运行时里，不触碰 world._rng，也不进 state_hash。
   它产出的是一份**静态数据文件**；世界按同一 seed + 同一 presets 文件重放，
   结果逐字节相同——LLM 只负责"造数据"，不负责"造随机"。

2. 数值表不全靠 LLM 编。LLM 只给它擅长的事：姓名、年龄、背景、五维特质、
   技能分布、身份节点、目标、语言档位，以及少量**显著**的价值观/偏见/世界信念。
   完整的 values(12)/biases(14)/world_beliefs(8) 与 baseline_affect 仍由
   demo.persona 的派生函数算出，再用 LLM 的显著项做定点覆盖。
   这样既保留"角色全在外部自设"的引擎哲学，又不会让 34 个浮点数全靠脑补。

3. 键名受控：values/biases/world_beliefs 的键名直接 import 自
   demo.persona（VALUE_KEYS / BIAS_KEYS / WORLD_KEYS / LANGUAGE_MODES），
   不手抄清单，仓库枚举一改这里自动跟随。

用法：
    set SR_LLM_KEY=...                     # 密钥只走环境变量，不写进文件
    python tools/gen_llm_personas.py --dry-run          # 只打 prompt，不发请求
    python tools/gen_llm_personas.py --count 30         # 生成并落盘
    python tools/gen_llm_personas.py --count 15 --batch-offset 0 --out demo/seed/_part0.json
"""

import argparse
import json
import os
import sys
import urllib.request
import urllib.error

_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _ROOT not in sys.path:
    sys.path.insert(0, _ROOT)

from demo.persona import (  # noqa: E402
    VALUE_KEYS, BIAS_KEYS, WORLD_KEYS, LANGUAGE_MODES,
    SKILL_IDENTITY, VALUE_GOAL, NEED_GOAL,
    build_persona,
)

TRAIT_KEYS = ("openness", "conscientiousness", "extraversion",
              "agreeableness", "neuroticism")
SKILL_KEYS = ("gathering", "crafting", "social", "trading", "learning", "creating")
GOAL_VOCAB = sorted(set(list(VALUE_GOAL.values()) + list(NEED_GOAL.values())))

SYSTEM_PROMPT = (
    "你是虚拟世界的 NPC 人设生成器。你为一个低魔中世纪奇幻世界（历法称「阿尔法历」，"
    "居民从事采集、锻造、耕种、商贸、抄写、守卫等生计，世界里有魔兽、集市、行会、婚育与生死）"
    "批量生成有血有肉的平民角色。\n"
    "硬性要求：\n"
    "1. 只输出 JSON，不输出任何解释、markdown 代码块标记或前后缀文字。\n"
    "2. 所有数值一律 0.00–1.00，保留两位小数；年龄是 16–60 的整数。\n"
    "3. 键名必须逐字照抄给定的枚举，不得自造键、不得改大小写、不得加下划线变体。\n"
    "4. 反玛丽苏：这些人都是普通人，有短板、有私心、有说不出口的想法。"
    "不要出现天选之子、隐藏血脉、容貌绝世、全能天才这类设定。\n"
    "5. 姓名：2–4 个汉字的音译奇幻名，全批不重复，不用现实名人、不用已有作品角色名。\n"
    "6. background 是 25–45 个汉字的一句话，写「他现在靠什么过活 + 一件压在他心里的事」，"
    "不要写成履历表。\n"
)


def build_user_prompt(count: int, exclude_names=None) -> str:
    exclude_names = list(exclude_names or [])
    if count >= 10:
        dist_rule = (
            "5. 分布要求（%d 人整体满足，个体不必）：职业至少覆盖 10 类；年龄覆盖 16–60，"
            "其中 50 岁以上不少于 4 人、18 岁以下不少于 3 人；宜人性低于 0.35 的不少于 6 人；"
            "外向性高于 0.75 的不少于 6 人；神经质高于 0.70 的不少于 5 人；"
            "语言档位 5 档都要出现，且没有哪一档超过 9 人。\n" % count)
    else:
        dist_rule = (
            "5. 本批只补少量角色：与已有人设不撞型（职业、年龄段、性情尽量错开），"
            "姓名绝不与已占用名单重复。\n")
    prompt = """生成交给 world 的 NPC 人设。

【人设卡片字段与约束】
{{
 "population": [
  {{
   "name": "2-4汉字姓名",
   "age": 整数16-60,
   "sex": "male 或 female",
   "background": "25-45汉字一句话",
   "traits": {{"openness":0.##,"conscientiousness":0.##,"extraversion":0.##,"agreeableness":0.##,"neuroticism":0.##}},
   "skills": {{"gathering":0.##,"crafting":0.##,"social":0.##,"trading":0.##,"learning":0.##,"creating":0.##}},
   "identity": [
     {{"name":"身份名（如 铁匠/母亲/行会账房/流民）","strength":0.##,"priority":0.##,"satisfaction":0.##}}
   ],
   "goal": {{"name":"目标短语（6-10汉字，优先取自下方目标词表；不在表内也可自拟）","importance":0.##,"urgency":0.##,"difficulty":0.##}},
   "language_mode": "direct|restrained|confrontational|evasive|intimate 五选一",
   "style": {{"base_verbosity":0.##,"formality":0.##,"sarcasm_tendency":0.##}},
   "values": {{"<键>":0.##, ...}}   // 只给该角色最看重的 3 条
   "biases": {{"<键>":0.##, ...}}   // 只给最显著的 2 条
   "world_beliefs": {{"<键>":0.##, ...}}  // 只给最坚定的 2 条
  }}
 ]
}}

identity 数组给 1–2 个节点。有身份冲突的人（比如"守卫"和"父亲"）就给 2 个。

【可选键名，只能从这里选】
values 的键（共 {nv} 个）：{vals}
biases 的键（共 {nb} 个）：{biases}
world_beliefs 的键（共 {nw} 个）：{worlds}

【目标词表（建议优先使用，也可自拟 6-10 汉字的同类短语）】
{goals}

【技能键的含义】gathering 采集 / crafting 制造 / social 社交 / trading 交易 / learning 学习 / creating 创造。
技能分布要与 identity 自洽：铁匠的 crafting 应当高，商人的 trading 应当高。

【特质含义，供你把握分寸】
openness 开放（好奇/守旧）、conscientiousness 尽责（自律/散漫）、
extraversion 外向（爱热闹/喜独处）、agreeableness 宜人性（好相处/难相处）、
neuroticism 神经质（情绪波动/稳定）。

{exclude_block}{dist_rule}
现在生成 {count} 个人设，只输出 JSON。""".format(
        nv=len(VALUE_KEYS), vals=", ".join(VALUE_KEYS),
        nb=len(BIAS_KEYS), biases=", ".join(BIAS_KEYS),
        nw=len(WORLD_KEYS), worlds=", ".join(WORLD_KEYS),
        goals=" / ".join(GOAL_VOCAB), count=count, dist_rule=dist_rule,
        exclude_block=("【已占用姓名，禁止再用】" + "、".join(exclude_names) + "\n\n")
        if exclude_names else "")
    return prompt


# --------------------------------------------------------------------------- 调用

def call_api(base: str, key: str, model: str, user_prompt: str,
             max_tokens: int, temperature: float, timeout: int,
             json_mode: bool = True) -> dict:
    body = {
        "model": model,
        "messages": [
            {"role": "system", "content": SYSTEM_PROMPT},
            {"role": "user", "content": user_prompt},
        ],
        "temperature": temperature,
        "top_p": 0.95,
        "max_tokens": max_tokens,
        "stream": False,
    }
    # 部分中转网关对 response_format 支持不全，会拖到 504；留开关便于定位
    if json_mode:
        body["response_format"] = {"type": "json_object"}
    req = urllib.request.Request(
        base.rstrip("/") + "/chat/completions",
        data=json.dumps(body, ensure_ascii=False).encode("utf-8"),
        headers={"Authorization": "Bearer " + key,
                 "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))


def extract_json(payload: dict) -> dict:
    txt = payload["choices"][0]["message"]["content"]
    txt = txt.strip()
    if txt.startswith("```"):                      # 兜底：个别中转会包代码块
        txt = txt.split("```")[1]
        if txt.startswith("json"):
            txt = txt[4:]
    data = json.loads(txt)
    if isinstance(data, list):
        data = {"population": data}
    return data


# --------------------------------------------------------------------------- 校验

def _num(v, lo=0.0, hi=1.0, default=0.5):
    try:
        x = float(v)
    except (TypeError, ValueError):
        return default
    return max(lo, min(hi, round(x, 6)))


def validate(cards: list, seen_names: set) -> tuple:
    """逐条体检。返回 (合格卡片, 问题列表)。不合格条目直接丢弃并记录，不猜着补。"""
    ok, problems = [], []
    for i, c in enumerate(cards):
        tag = " #%d" % i
        name = str(c.get("name", "")).strip()
        if not name or name in seen_names:
            problems.append("%s 姓名缺失或重复: %r" % (tag, name))
            continue
        seen_names.add(name)
        tr = c.get("traits") or {}
        if any(k not in tr for k in TRAIT_KEYS):
            problems.append("%s %s 五维特质缺键" % (tag, name))
            continue
        sk = c.get("skills") or {}
        if any(k not in sk for k in SKILL_KEYS):
            problems.append("%s %s 技能缺键" % (tag, name))
            continue
        if c.get("language_mode") not in LANGUAGE_MODES:
            problems.append("%s %s 语言档越界: %r（已回退 direct）"
                            % (tag, name, c.get("language_mode")))
            c["language_mode"] = "direct"

        clean = {
            "name": name,
            "age": int(max(16, min(60, _num(c.get("age"), 16, 60, 25)))),
            "sex": "female" if str(c.get("sex", "")).lower().startswith("f") else "male",
            "background": str(c.get("background", ""))[:60],
            "traits": {k: _num(tr[k]) for k in TRAIT_KEYS},
            "skills": {k: _num(sk[k]) for k in SKILL_KEYS},
            "identity": [],
            "goal": {},
            "language_mode": c["language_mode"],
            "style": {k: _num((c.get("style") or {}).get(k))
                      for k in ("base_verbosity", "formality", "sarcasm_tendency")},
            "values": {}, "biases": {}, "world_beliefs": {},
        }
        for node in (c.get("identity") or [])[:2]:
            if isinstance(node, dict) and str(node.get("name", "")).strip():
                clean["identity"].append({
                    "name": str(node["name"]).strip()[:16],
                    "strength": _num(node.get("strength")),
                    "priority": _num(node.get("priority")),
                    "satisfaction": _num(node.get("satisfaction"))})
        if not clean["identity"]:
            top = max(SKILL_KEYS, key=lambda k: (clean["skills"][k], k))
            clean["identity"] = [{"name": SKILL_IDENTITY[top][0],
                                  "strength": 0.6, "priority": 0.5, "satisfaction": 0.5}]
        g = c.get("goal") or {}
        gname = str(g.get("name", "")).strip()[:16]
        clean["goal"] = {"name": gname or "走得更远",
                         "importance": _num(g.get("importance")),
                         "urgency": _num(g.get("urgency")),
                         "difficulty": _num(g.get("difficulty"))}
        # 显著项：只接受枚举内的键，越界键记问题并丢弃
        for src_key, dst_key, allowed in (("values", "values", VALUE_KEYS),
                                         ("biases", "biases", BIAS_KEYS),
                                         ("world_beliefs", "world_beliefs", WORLD_KEYS)):
            for k, v in (c.get(src_key) or {}).items():
                if k in allowed:
                    clean[dst_key][k] = _num(v)
                else:
                    problems.append("%s %s 自设键 %r 不在枚举内，已丢弃" % (tag, name, k))
        ok.append(clean)
    return ok, problems


def expand(ok: list, world_seed: int) -> list:
    """把「LLM 显著项」补全成与 demo/seed 转储同构的完整记录。

    完整数值表先由 demo.persona 的派生函数给出（口径与实跑世界一致），
    再用 LLM 点名的显著项做定点覆盖。baseline_affect 走 build_persona，
    与 _spawn_agent 挂载人格层时用的是同一个函数、同一套参数。
    """
    from demo.persona import _trait_values, _derive, _VALUE_SPEC, _BIAS_SPEC, _WORLD_SPEC
    out = []
    for idx, c in enumerate(ok):
        aid = "A%04d" % idx
        tv = _trait_values(c["traits"])
        values = _derive(_VALUE_SPEC, tv, world_seed, aid)
        biases = _derive(_BIAS_SPEC, tv, world_seed, aid)
        beliefs = _derive(_WORLD_SPEC, tv, world_seed, aid)
        values.update(c["values"])
        biases.update(c["biases"])
        beliefs.update(c["world_beliefs"])
        layer = build_persona(aid=aid, world_seed=world_seed, traits=c["traits"])
        out.append({
            "aid": aid, "name": c["name"], "age": c["age"], "sex": c["sex"],
            "background": c["background"],
            "traits": c["traits"], "skills": c["skills"],
            "identity": c["identity"], "goal": c["goal"],
            "language_mode": c["language_mode"], "style": c["style"],
            "identity_role": c["identity"][0]["name"],
            "values": values, "biases": biases, "world_beliefs": beliefs,
            "baseline_affect": layer.affect,
        })
    return out


def distribution(pop: list) -> str:
    import collections
    modes = collections.Counter(p["language_mode"] for p in pop)
    roles = collections.Counter(p["identity_role"] for p in pop)
    ages = [p["age"] for p in pop]
    lines = ["人数 %d" % len(pop),
             "姓名唯一 %d" % len({p["name"] for p in pop}),
             "年龄 %d–%d（均值 %.1f）" % (min(ages), max(ages), sum(ages) / len(ages)),
             "语言档 " + ", ".join("%s=%d" % kv for kv in sorted(modes.items())),
             "身份 %d 类" % len(roles),
             "低宜人性(<0.35) %d" % sum(1 for p in pop if p["traits"]["agreeableness"] < 0.35),
             "高外向(>0.75) %d" % sum(1 for p in pop if p["traits"]["extraversion"] > 0.75),
             "高神经质(>0.70) %d" % sum(1 for p in pop if p["traits"]["neuroticism"] > 0.70)]
    return "\n  ".join(lines)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", default="https://ai-api.minekuai.cn/v1")
    ap.add_argument("--model", default="deepseek-v4.1-flash-1017")
    ap.add_argument("--count", type=int, default=30)
    ap.add_argument("--seed", type=int, default=0, help="派生数值表用的 world_seed")
    ap.add_argument("--out", default="demo/seed/agents-30-persona.json")
    ap.add_argument("--max-tokens", type=int, default=12000)
    ap.add_argument("--temperature", type=float, default=1.0)
    ap.add_argument("--timeout", type=int, default=300)
    ap.add_argument("--raw", default="", help="把模型原始返回另存一份，便于复核")
    ap.add_argument("--from-file", nargs="+", default=[],
                    help="跳过请求，直接读一份或多份已有返回 JSON 合并生成")
    ap.add_argument("--no-response-format", dest="json_mode", action="store_false",
                    default=True, help="不发 response_format（部分网关会因此 504）")
    ap.add_argument("--exclude-from", default="",
                    help="从已有 seed JSON 读取姓名，生成时禁止重名（补少量角色时用）")
    ap.add_argument("--dry-run", action="store_true", help="只打印 prompt，不发请求")
    args = ap.parse_args()

    try:
        sys.stdout.reconfigure(encoding="utf-8")
    except Exception:
        pass

    exclude = []
    if args.exclude_from:
        with open(args.exclude_from, "r", encoding="utf-8") as f:
            prev = json.load(f)
        exclude = [str(x.get("name", "")).strip()
                   for x in (prev.get("population") or []) if str(x.get("name", "")).strip()]
    prompt = build_user_prompt(args.count, exclude)
    if args.dry_run:
        print(SYSTEM_PROMPT)
        print("\n=== USER ===\n")
        print(prompt)
        return 0

    if args.from_file:
        payload = {"population": []}
        for path in args.from_file:
            with open(path, "r", encoding="utf-8") as f:
                one = extract_json(json.load(f))
            got = one.get("population") or one.get("agents") or []
            print("  %s → %d 条" % (os.path.basename(path), len(got)))
            payload["population"].extend(got)
    else:
        key = os.environ.get("SR_LLM_KEY", "").strip()
        if not key:
            print("[err] 环境变量 SR_LLM_KEY 未设置（密钥不落盘，请 set SR_LLM_KEY=...）")
            return 2
        payload = call_api(args.base, key, args.model, prompt, args.max_tokens,
                           args.temperature, args.timeout, args.json_mode)
        if args.raw:
            with open(args.raw, "w", encoding="utf-8") as f:
                json.dump(payload, f, ensure_ascii=False, indent=1)
        usage = payload.get("usage") or {}
        print("token 用量: prompt=%s completion=%s total=%s"
              % (usage.get("prompt_tokens"), usage.get("completion_tokens"),
                 usage.get("total_tokens")))

    data = payload if args.from_file else extract_json(payload)
    cards = data.get("population") or data.get("agents") or []
    print("模型返回条数: %d" % len(cards))
    pop, problems = validate(cards, set())
    for p in problems:
        print("  [问题]" + p)
    if not pop:
        print("[err] 全部卡片未通过校验，未落盘")
        return 3

    full = expand(pop, args.seed)
    out_path = os.path.join(_ROOT, args.out) if not os.path.isabs(args.out) else args.out
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "w", encoding="utf-8") as f:
        json.dump({
            "generator": "tools/gen_llm_personas.py (%s) + demo.persona 派生补全" % args.model,
            "count": len(full),
            "seed": args.seed,
            "population": full,
        }, f, ensure_ascii=False, indent=1)

    print("\n=== 分布 ===\n  " + distribution(full))
    print("\n已写出 %s (%.1f KB)" % (out_path, os.path.getsize(out_path) / 1024.0))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
