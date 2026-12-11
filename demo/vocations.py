# -*- coding: utf-8 -*-
"""职阶库与魔力特性库（登录抽签的唯一权威源）
====================================================================

世界观锚点（恩利尔大陆世界观 · 职阶与魔力特性 / 阿尔法纪元人物录）：
  - 职阶仅本人降生时自动知晓；普通职阶加成约 10%，一辈子只能做对应职业；
    特殊职阶稀有，特殊个体可有两个或三个；特殊职阶通常被天神教招揽培养。
  - 魔力特性非常稀有，法师中出现的概率也只有十分之一，高级特性更少。
  - 职阶加成在基础能力上叠加；魔力特性与职阶能影响万物一生。
  - 元素亲和属魔兽/龙族/魔族（几乎都有）；其他种族没有（2026-11-17 口径修订）。
    它是固有属性，**不是**魔力特性，不进玩家抽签（见 ELEMENT_* 常量）。

本库三条硬规则（可复核，tools/goal_system_smoke.py 逐条断言）：
  1) **始祖不入抽卡池**。始祖为伊莉斯专属职阶（真神），不出现在降生抽签中。
  2) **魔力特性不分级**。世界观原文只说「稀有 / 更稀有」，未给分档体系；
     本库不设 tier，亦不引入时空、星辰、命运一类越出世界观的概念型特性。
  3) **每个条目可溯源**。凡世界观点名者，text 内注明出处；凡按物理链推导者，
     注明「推导」二字，不与原文混淆。

效果键语义与唯一接线点（公示即执行：库里不允许出现未出现的键，
tools/goal_system_smoke.py 以 KNOWN_EFFECTS 断言完整性）：

  键               语义                        接线点
  gather_bonus     采集产量 ×(1+v)             PlayerAgent.gather
  herb_bonus       草药采集额外 ×(1+v)          PlayerAgent.gather
  regen_bonus      进食回复 ×(1+v)             PlayerAgent.gather
  energy_cost      精力消耗 ×(1−v)             PlayerAgent.gather / tick
  build_bonus      建造费用 ×(1−v)             PlayerAgent.build
  trade_bonus      买入价 ×(1−v)               PlayerAgent.trade
  trade_radius     交互半径 ×(1+v)（基准 2.5 格） GUI _nearest_trade_npc
  give_bonus       赠予强度 ×(1+v)             GUI _do_give
  magic_xp         魔力吸收 ×(1+v) → 魔核强度   PlayerAgent.gain_xp
  body_xp          体能条累积 ×(1+v)（锁定，经淬体转主轨）  PlayerAgent.gain_xp
  sword_power      剑法威力 ×(1+v)             PlayerAgent（切磋结算·战斗 v1）
  spell_power      法术威力 ×(1+v)             PlayerAgent（切磋结算；禀赋元素另+5% 风味）
  all              上列行为加成通用叠加          PlayerAgent._vocal
  growth           成长全局加速（叠加）          PlayerAgent._vocal
  speed_bonus      移速 ×(1+v)                 PlayerAgent.birth_draw（重设 speed）
  needs_resist     需求衰减 ×(1−v)             PlayerAgent.tick
  rest_bonus       休息回复 ×(1+v)             PlayerAgent.rest
  wealth_start     初始财富 ×(1+v)             NohnWorld.add_player（创世划转）
  deadline_bonus   涌现目标期限 ×(1+v)          GoalGenerator.check
  blood_drain      吸血：受伤/战斗后回复生命体质    PlayerAgent.rest（推导接线）

纯数据模块：只依赖标准库；同 rng 调用序列必得同抽签（确定性纪律）。
"""

import random

# ------------------------------------------------------------
# 稀有度（职阶用；魔力特性不分级，故不适用）
# ------------------------------------------------------------
# 稀有度（职阶只有稀有度之分，没有等级/阶位之分——用户口径 2026-11-17）：
# 名称与配色沿用原神式稀有度：普通 / 精良 / 稀有 / 史诗 / 传说（星级 = 档位+1）。
RARITY_NAMES = {0: "普通", 1: "精良", 2: "稀有", 3: "史诗", 4: "传说"}
RARITY_COLORS = {0: (198, 204, 216), 1: (96, 200, 116), 2: (86, 154, 242),
                 3: (168, 104, 242), 4: (236, 164, 72)}
RARITY_STARS = {0: "★", 1: "★★", 2: "★★★", 3: "★★★★", 4: "★★★★★"}

KNOWN_EFFECTS = frozenset({
    "gather_bonus", "herb_bonus", "regen_bonus", "energy_cost", "build_bonus",
    "trade_bonus", "trade_radius", "give_bonus", "magic_xp", "body_xp",
    "all", "growth", "speed_bonus", "needs_resist", "rest_bonus",
    "wealth_start", "deadline_bonus", "blood_drain",
    "sword_power", "spell_power",
    "affinity_bonus", "cleanse_bonus",   # 元素亲和加成 / 净化回复加成（2026-11-17 新增）
})


def _e(name, tier, w, effects, text):
    return {"name": name, "tier": tier, "w": w,
            "effects": effects, "text": text}


# ------------------------------------------------------------
# 八元素（2026-11-17 口径修订）：元素亲和属魔兽/龙族/魔族——它们几乎都有；
# 其他种族（人类玩家/居民）没有，故玩家与居民降生不再抽元素。
# draw_element 保留给未来的魔兽/龙族/魔族实体。
# 权威来源：世界观【元素生存法则】——生存梯度位次 水>光>木>雷>暗>地>风>火
# 日月属至尊大道，非八元素之列，不在本表内。
# ------------------------------------------------------------
ELEMENT_ORDER = ["水", "光", "木", "雷", "暗", "地", "风", "火"]
ELEMENT_NOTES = {
    "水": "第1位，八系唯一「治愈、续航、隐匿、感知、规避」五项俱全",
    "光": "第2位，照明/波动/聚焦/光电/光学迷彩/光压/光疗，缺控场",
    "木": "第3位，生机/光合/生长增殖/腐朽循环/演化控制，缺机动",
    "雷": "第4位，静电力场/蓄电感应/磁感索敌/以电御体/电疗，缺隐匿",
    "暗": "第5位，隐蔽/声学静默/辐射屏蔽/遮蔽剥夺视野，无治愈无硬防",
    "地": "第6位，物质壁垒/晶体硬度/摩擦压实，缺机动与治愈",
    "风": "第7位，伯努利升力/湍流伪装/声学扰乱/气压控场，无治愈无硬防",
    "火": "第8位，生存函数为无，须仰外部可燃介质，五缺",
}
# 元素权重：等权。世界观只给序数梯度，未给数值，故不臆造加权。
ELEMENT_WEIGHTS = {k: 1 for k in ELEMENT_ORDER}


def draw_element(rng):
    """降生抽元素（人人有，八系之一）。"""
    return rng.choices(ELEMENT_ORDER, weights=[ELEMENT_WEIGHTS[k] for k in ELEMENT_ORDER])[0]


# ------------------------------------------------------------
# 职阶池
# 结构（稀有度分档，不是等级阶梯）：普通 = 谋生职业（约 10% 加成，一辈子一种）；
#       精/珍/稀 = 有技艺或身份门槛的进阶职（世界观未逐一点名，
#                 但与之相符的称谓出现在教廷、学院、军队体系中）；
#       传说 = 世界观**点名**的特殊职阶，效果数值原样照录。
# 始祖不在池内（伊莉斯专属，真神级，不进降生抽签）。
# 权重和恰为 1000。
# ------------------------------------------------------------
VOCATION_POOL = [
    # ================= 普通（约 10%，谋生之道）=================
    _e("农民",     0, 21, {"gather_bonus": 0.10}, "作物+10%"),
    _e("铁匠",     0, 19, {"build_bonus": 0.10}, "建造-10%"),
    _e("矿工",     0, 17, {"gather_bonus": 0.08, "body_xp": 0.05}, "采集+8% 体炼+5%"),
    _e("樵夫",     0, 14, {"gather_bonus": 0.08, "energy_cost": 0.05}, "采集+8% 省力"),
    _e("渔夫",     0, 14, {"regen_bonus": 0.10}, "进食回复+10%"),
    _e("牧人",     0, 13, {"needs_resist": 0.05}, "需求衰减-5%"),
    _e("厨师",     0, 14, {"regen_bonus": 0.12}, "进食回复+12%"),
    _e("裁缝",     0, 12, {"needs_resist": 0.06}, "需求衰减-6%"),
    _e("木匠",     0, 13, {"build_bonus": 0.08, "body_xp": 0.04}, "建造-8%"),
    _e("战士",     0, 19, {"body_xp": 0.10}, "体炼+10%"),
    _e("弓手",     0, 12, {"speed_bonus": 0.05}, "移速+5%"),
    _e("枪兵",     0, 12, {"body_xp": 0.06, "needs_resist": 0.04}, "体炼+6%"),
    _e("刺客",     0, 8, {"speed_bonus": 0.08, "energy_cost": 0.05}, "疾行 省力"),
    _e("见习法师", 0, 17, {"magic_xp": 0.10}, "魔力+10%"),
    _e("抄写员",   0, 10, {"trade_bonus": 0.08, "deadline_bonus": 0.05}, "代写誊抄：交易+8% 期限+5%"),
    _e("书记官",   0, 10, {"trade_bonus": 0.06, "deadline_bonus": 0.08}, "官署文书：交易+6% 期限+8%"),
    _e("商人",     0, 17, {"trade_bonus": 0.10}, "买入-10%"),
    _e("行商",     0, 12, {"trade_bonus": 0.06, "trade_radius": 0.40}, "交易+6% 范围+40%"),
    _e("车夫",     0, 11, {"speed_bonus": 0.06}, "移速+6%"),
    _e("码头工",   0, 11, {"body_xp": 0.08, "gather_bonus": 0.04}, "负重"),
    _e("信使",     0, 10, {"speed_bonus": 0.10}, "移速+10%"),
    _e("向导",     0, 11, {"trade_radius": 0.40, "speed_bonus": 0.04}, "识途：范围+40% 移速+4%"),
    _e("猎户",     0, 15, {"gather_bonus": 0.10}, "狩猎+10%"),
    _e("守林人",   0, 10, {"needs_resist": 0.08}, "需求衰减-8%"),
    _e("药圃工",   0, 10, {"herb_bonus": 0.20}, "草药+20%"),
    _e("医者",     0, 11, {"cleanse_bonus": 0.10, "herb_bonus": 0.10}, "医治：净化+10% 草药+10%"),
    _e("酒保",     0, 10, {"give_bonus": 0.08}, "善言"),
    _e("吟游诗人", 0, 10, {"magic_xp": 0.08, "give_bonus": 0.05}, "主轨+8%"),
    _e("织匠",     0, 11, {"trade_bonus": 0.05, "needs_resist": 0.05}, "勤俭"),
    _e("陶工",     0, 11, {"build_bonus": 0.06, "gather_bonus": 0.05}, "制坯"),
    _e("驯兽师",   0, 10, {"body_xp": 0.05}, "通灵（兽 → 炼体；不涉魔力吸收）"),
    _e("巡夜人",   0, 10, {"energy_cost": 0.10}, "夜警 省力"),
    _e("拾荒者",   0, 9, {"gather_bonus": 0.12}, "搜寻+12%"),
    _e("教堂杂役", 0, 10, {"energy_cost": 0.08, "body_xp": 0.05}, "洒扫服侍：省力8% 体能+5%"),
    _e("学徒",     0, 11, {"magic_xp": 0.06, "body_xp": 0.06}, "初学乍练"),

    # ================= 精良（15-20%，需技艺/资格门槛）=================
    _e("骑士",     1, 27, {"body_xp": 0.15, "build_bonus": 0.10}, "体炼+15%"),
    _e("宫廷学士", 1, 23, {"magic_xp": 0.18}, "魔力+18%"),
    _e("行会商人", 1, 23, {"trade_bonus": 0.15, "wealth_start": 0.20}, "家资+20%"),
    _e("战地医官", 1, 22, {"cleanse_bonus": 0.15, "give_bonus": 0.10}, "战地救护：净化+15% 鼓劲+10%"),
    _e("游侠队长", 1, 22, {"speed_bonus": 0.10, "body_xp": 0.10}, "矫健"),
    _e("符文匠",   1, 22, {"magic_xp": 0.12, "build_bonus": 0.12}, "镌纹（矮人符文天赋）"),
    _e("魔药师",   1, 22, {"herb_bonus": 0.25, "trade_bonus": 0.08}, "魔药（学院魔药科）"),
    _e("法师",     1, 23, {"magic_xp": 0.23}, "冥想凝核（主轨+23%）"),
    _e("剑士",     1, 23, {"body_xp": 0.18}, "呼吸法淬体"),
    _e("城卫长",   1, 20, {"body_xp": 0.12, "needs_resist": 0.05}, "守备"),
    _e("教区祭司", 1, 20, {"cleanse_bonus": 0.15, "give_bonus": 0.08}, "圣事（教廷基层）：净化+15% 布道+8%"),
    _e("营造师",   1, 21, {"build_bonus": 0.18}, "工程"),
    _e("宫廷法师", 1, 23, {"magic_xp": 0.23}, "宫廷直属（帝室顾问，主轨+23%）"),

    # ================= 稀有（22-30%，有明确编制/稀缺技艺）=================
    _e("圣殿骑士", 2, 21, {"body_xp": 0.20}, "誓约（教廷武备；原灵魂 0.10 不并入主轨——并入即引学院资格，破坏 M2.7 教廷/骑士团双资格分叉设计）"),
    _e("冰晶技师", 2, 19, {"magic_xp": 0.15, "trade_bonus": 0.15}, "冰晶网络（学院学科）"),
    _e("御风船员", 2, 19, {"speed_bonus": 0.15, "energy_cost": 0.10}, "御风（飞空艇）"),
    _e("教区主教", 2, 19, {"cleanse_bonus": 0.20, "give_bonus": 0.12}, "教省教务：净化+20% 牧养+12%"),
    _e("教授",     2, 19, {"magic_xp": 0.30}, "六阶起任（学院，主轨+30%）"),
    _e("大商人",   2, 19, {"trade_bonus": 0.22, "wealth_start": 0.30}, "商路贯通"),
    _e("魔工师",   2, 19, {"build_bonus": 0.20, "magic_xp": 0.10}, "魔晶动力（魔法工业）"),
    _e("剑术大师", 2, 17, {"body_xp": 0.22, "speed_bonus": 0.06}, "六阶剑术"),
    # 魔法学院教授已移除（用户口径 2026-11-27：与「教授」效果重复）

    # ================= 史诗（30-40%，一域之望）=================
    _e("贤者",     3, 14, {"magic_xp": 0.40, "deadline_bonus": 0.30},
       "主轨+40% 智力+30%（艾尔菲亚·推导；原精神力加成并入主轨）"),
    _e("剑尊",     3, 14, {"body_xp": 0.25, "speed_bonus": 0.10}, "七阶剑术（推导）"),
    _e("圣者",     3, 11, {"magic_xp": 0.40}, "八阶圣者（推导，主轨+40%）"),
    _e("大主教",   3, 10, {"cleanse_bonus": 0.25, "give_bonus": 0.15}, "十位大主教皆八阶圣者：净化+25% 布道+15%"),
    _e("探界者",   3, 11, {"trade_radius": 1.20, "speed_bonus": 0.10},
       "方向感+50% 路径记忆+30%（菲莉亚·妖精；范围+120% 移速+10%）"),
    _e("剑帝",     3, 8, {"body_xp": 0.30, "sword_power": 0.30, "deadline_bonus": 0.20},
       "剑术伤害+30% 悟性+50% 剑术精通+30%（盖特）"),
    _e("魔法帝",   3, 8, {"magic_xp": 0.50}, "九阶魔法帝（推导，主轨+50%）"),
    # 魔法学院主任已移除（用户口径 2026-11-27：职阶=职业/称号/概念，通常≤4字；职务不是职阶，更不当挂史诗档）

    # ================= 传说（世界观点名的特殊职阶）=================
    # 始祖不在此处：伊莉斯专属、真神级，不入降生抽签。
    _e("解构者",   4, 2, {"magic_xp": 0.60},
       "分析+30% 悟性+30%（塔·明伊尔；两轨加成并入主轨 +60%）"),
    _e("毒药师",   4, 2, {"herb_bonus": 0.50, "cleanse_bonus": 0.20},
       "毒与草药理解+50% 解毒净化+20%（艾德里克）"),
    _e("慈悲者",   4, 3, {"give_bonus": 0.30, "cleanse_bonus": 0.15},
       "善良+20% 信任+30% 共情+15% 布施+30% 治愈+15%（阿亚斯·DE）"),
    _e("勇者",     4, 2, {"all": 0.15, "growth": 0.20, "needs_resist": 0.25},
       "全属性+15% 高位威压抗性+25% 守护意志+20% 成长+20%"),
    _e("魔王",     4, 2, {"all": 0.20, "body_xp": 0.20, "blood_drain": 0.15},
       "核心属性+20% 威压+25% 战斗直觉+20% 生命汲取+15%"),
    _e("皇帝",     4, 2, {"all": 0.20, "trade_bonus": 0.30, "deadline_bonus": 0.30},
       "威压+20% 商贸+30% 诏令期限+30%（马尔杜克）"),
    _e("光辉",     4, 2, {"spell_power": 0.20, "magic_xp": 0.10, "affinity_bonus": 0.30,
                           "cleanse_bonus": 0.25},
       "光系+20% 凝聚+10% 光元素亲和+30% 净化+25%（卡尔修斯）"),
]


# ------------------------------------------------------------
# 魔力特性池
# 世界观：非常稀有，法师中亦只十分之一，高级特性更少。
# **不分级**：世界观点明「稀有/更稀有」的层次差异，但未给分档体系；
#   本库不设 tier，改用「权重」表达稀有度（数值越小越罕见）。
# **不含**时空、星辰、命运、灵魂共鸣等越出世界观的概念型特性
#   （旧版此类条目为自创，已移除）。
# 结构：八元素类（每系 3-4 项）+ 功能类（吸血等）。
# 凡世界观点名者注明出处；凡按元素物理链推导者标「推导」。
# ------------------------------------------------------------
AWAKEN_RATE = 0.02   # 见下方说明：法师中 1/10，法师占总人口少数 ⇒ 总人口远低于 1/10

AFFINITY_POOL = [
    # ============ 水系（生存梯度第 1 位，五项俱全）============
    _e("流水", None, 12, {"regen_bonus": 0.12, "energy_cost": 0.20, "magic_xp": 0.10},
       "水系威力+10% 消耗-20% 自愈+10% 水系精通+10%（塔·明伊尔）"),
    _e("净化", None, 10, {"regen_bonus": 0.15, "needs_resist": 0.06},
       "生命链·净化治愈（推导）"),
    _e("冰晶", None, 10, {"needs_resist": 0.10, "trade_radius": 0.40},
       "相变潜热·蓄能、冰晶折射·光学隐形（推导）"),
    _e("潮息", None, 9, {"energy_cost": 0.12, "rest_bonus": 0.15},
       "三态循环·再生不竭（推导）"),

    # ============ 光系（第 2 位）============
    _e("威光", None, 10, {"magic_xp": 0.38},
       "光系魔法加成+38%（马尔杜克·神耀大帝；原灵魂加成并入主轨）"),
    _e("辉疗", None, 10, {"regen_bonus": 0.18, "give_bonus": 0.10},
       "光疗·治愈、光压·护盾（推导）"),
    _e("迷彩", None, 9, {"energy_cost": 0.10, "speed_bonus": 0.05},
       "光学迷彩·隐匿，折射偏转视线（推导）"),

    # ============ 木系（第 3 位）============
    _e("木灵亲和", None, 10, {"herb_bonus": 0.10, "magic_xp": 0.10},
       "木系威力+10% 精通+10%，森林感知（菲莉亚·妖精）"),
    _e("生机", None, 11, {"regen_bonus": 0.14, "give_bonus": 0.08},
       "生机链·生命恢复与生机灌注（推导）"),
    _e("缠藤", None, 9, {"gather_bonus": 0.12, "needs_resist": 0.05},
       "演化链·控制：毒藤缠绕、麻痹花粉（推导）"),
    _e("腐朽再生", None, 8, {"rest_bonus": 0.20, "herb_bonus": 0.15},
       "腐朽循环·再生（推导）"),

    # ============ 雷系（第 4 位）============
    _e("疾雷", None, 10, {"speed_bonus": 0.12, "magic_xp": 0.08},
       "以电御体·自强化（推导）"),
    _e("电磁护盾", None, 9, {"needs_resist": 0.10, "body_xp": 0.08},
       "静电力场链·电磁护盾（推导）"),
    _e("磁感", None, 9, {"trade_radius": 0.80, "magic_xp": 0.06},
       "磁感索敌·感知（推导；主轨+6%）"),
    _e("电疗", None, 8, {"regen_bonus": 0.12, "rest_bonus": 0.12},
       "电疗·愈，电刺激生机、除颤复苏（推导）"),

    # ============ 暗系（第 5 位）============
    _e("匿影", None, 10, {"energy_cost": 0.10, "magic_xp": 0.06},
       "隐蔽链·藏身形掩气息（推导；主轨+6%）"),
    _e("静默", None, 9, {"needs_resist": 0.08, "speed_bonus": 0.05},
       "声学静默链、辐射屏蔽·反感知（推导）"),
    _e("遮蔽", None, 8, {"trade_bonus": 0.10, "gather_bonus": 0.08},
       "遮蔽链·剥夺视野（推导）"),

    # ============ 地系（第 6 位）============
    _e("磐固", None, 10, {"build_bonus": 0.15, "needs_resist": 0.06},
       "物质链·防御壁垒、晶体链·硬度（推导）"),
    _e("土障", None, 9, {"build_bonus": 0.10, "body_xp": 0.10},
       "摩擦压实链·土障（推导）"),
    _e("矿感", None, 9, {"gather_bonus": 0.15, "trade_radius": 0.40},
       "感知依赖大地（推导）"),

    # ============ 风系（第 7 位）============
    _e("轻身", None, 10, {"speed_bonus": 0.10, "energy_cost": 0.06},
       "伯努利链·升力与侧向规避（推导）"),
    _e("湍流", None, 9, {"speed_bonus": 0.06, "needs_resist": 0.06},
       "湍流链·干扰伪装（推导）"),
    _e("气压场", None, 8, {"trade_radius": 0.40, "give_bonus": 0.10},
       "气压链·控场（推导）"),

    # ============ 火系（第 8 位，须仰外部可燃介质）============
    _e("灼炼", None, 9, {"magic_xp": 0.12, "body_xp": 0.06},
       "须仰外部可燃介质（推导）"),
    _e("爆燃", None, 8, {"body_xp": 0.12, "energy_cost": 0.08},
       "纯粹破坏与爆发（推导）"),
    _e("引燃", None, 8, {"gather_bonus": 0.10, "build_bonus": 0.08},
       "以外部介质续燃（推导）"),

    # ============ 功能类（非元素，世界观点名）============
    _e("吸血", None, 10, {"blood_drain": 0.20, "regen_bonus": 0.10},
       "吸收附近血液/生命力回复（盖特·剑皇公）"),
    _e("元素", None, 5, {"magic_xp": 0.10, "growth": 0.10},
       "能使用所有元素魔法，元素魔法加成+10%（艾尔菲亚）"),
]

# 觉醒率推导（不臆造）：
#   世界观：魔力特性「法师中十分之一」；法师占总人口为少数（学院入学 8-10 岁、
#   须先识字会算术，凡人普遍无位阶）。取法师占比 1/5 作演示层假设，
#   则总人口觉醒率 ≈ 0.10 × 0.2 = 0.02。该 0.2 为**演示层参数**，非世界观数值。
MAGE_POPULATION_SHARE = 0.20
AWAKEN_RATE = 0.10 * MAGE_POPULATION_SHARE


# ------------------------------------------------------------
# 技能双轨（用户口径 2026-12-05 修订）
#   魔法：八元素 × 九阶，每阶每系至少一条（72 条）+ 一条非元素基础技。
#         element = 该法术所属元素系；effect = 战斗扩展通道（见 EFFECT_RULES）。
#         阶位由魔核强度线解锁，耗魔力。
#   剑法：**无位阶**。全部从开局可用，威力差异只来自技法本身与
#         「基础剑术熟练度」（player.sword_prof，任务可练）。耗精力。
# 纯数据零 RNG；power 为基准威力，结算层再乘 位阶/职阶/熟练度加成。
#
# 元素口径锚点见本文件 ELEMENT_NOTES：光系缺控场、暗系无硬防、地系缺机动、
# 风系无硬防、水系不设控场；**治愈类主动技一个都不设**（水/光/木/雷的治愈
# 功能只留在被动侧 regen_bonus / 草药 / 治愈师）。
# 火系每条都依赖外部可燃介质（ELEMENT_NOTES["火"]），世界侧尚无"介质"概念，
# 落地时按 FUEL_ELEMENTS 标注，待战斗扩展第二期补介质判定。
# ------------------------------------------------------------
FUEL_ELEMENTS = ("火",)

# effect → (自身伤害倍率, 自身承伤倍率, 耗能返还比例, 备注)
# 全部确定性，零 RNG：效果只改倍率，不掷骰子。
EFFECT_RULES = {
    "伤": (1.00, 1.00, 0.00, "纯伤害"),
    "盾": (0.60, 0.40, 0.00, "自身减伤"),
    "控": (0.80, 0.30, 0.00, "压制对手还击"),
    "隐": (0.70, 0.00, 0.00, "不挨还击"),
    "感": (0.90, 0.50, 0.00, "先手索敌，还击减半"),
    "机": (0.70, 0.50, 0.00, "机动规避"),
    "续": (0.80, 1.00, 0.50, "耗能返还一半"),
    "增": (0.50, 1.00, 0.00, "本次减半，下一次施放伤害 +50%"),
    "屏": (0.60, 0.20, 0.00, "屏蔽：大幅减伤"),
}

# ---- 魔法：72 条（八系 × 九阶）+ 非元素基础技 ----
MAGIC_SPELLS = [
    # 阶 1
    {"name": "魔力弹",   "element": "",   "rank": 1, "power": 9,  "cost": 5,  "effect": "伤"},
    {"name": "水弹",     "element": "水", "rank": 1, "power": 8,  "cost": 5,  "effect": "伤"},
    {"name": "照明弹",   "element": "光", "rank": 1, "power": 8,  "cost": 5,  "effect": "感"},
    {"name": "缠藤",     "element": "木", "rank": 1, "power": 8,  "cost": 5,  "effect": "控"},
    {"name": "静电触",   "element": "雷", "rank": 1, "power": 8,  "cost": 5,  "effect": "伤"},
    {"name": "匿影",     "element": "暗", "rank": 1, "power": 8,  "cost": 5,  "effect": "隐"},
    {"name": "碎石",     "element": "地", "rank": 1, "power": 8,  "cost": 5,  "effect": "伤"},
    {"name": "升力场",   "element": "风", "rank": 1, "power": 8,  "cost": 5,  "effect": "机"},
    {"name": "引火",     "element": "火", "rank": 1, "power": 8,  "cost": 5,  "effect": "伤"},
    # 阶 2
    {"name": "水幕",     "element": "水", "rank": 2, "power": 13, "cost": 8,  "effect": "盾"},
    {"name": "光刃",     "element": "光", "rank": 2, "power": 13, "cost": 8,  "effect": "伤"},
    {"name": "催生",     "element": "木", "rank": 2, "power": 13, "cost": 8,  "effect": "续"},
    {"name": "蓄电",     "element": "雷", "rank": 2, "power": 13, "cost": 8,  "effect": "续"},
    {"name": "声学静默", "element": "暗", "rank": 2, "power": 13, "cost": 8,  "effect": "隐"},
    {"name": "土刺",     "element": "地", "rank": 2, "power": 13, "cost": 8,  "effect": "伤"},
    {"name": "风刃",     "element": "风", "rank": 2, "power": 13, "cost": 8,  "effect": "伤"},
    {"name": "火星",     "element": "火", "rank": 2, "power": 13, "cost": 8,  "effect": "伤"},
    # 阶 3
    {"name": "雾隐",     "element": "水", "rank": 3, "power": 18, "cost": 10, "effect": "隐"},
    {"name": "魔光束",   "element": "光", "rank": 3, "power": 18, "cost": 10, "effect": "伤"},
    {"name": "麻痹花粉", "element": "木", "rank": 3, "power": 18, "cost": 10, "effect": "控"},
    {"name": "磁感索敌", "element": "雷", "rank": 3, "power": 18, "cost": 10, "effect": "感"},
    {"name": "遮蔽",     "element": "暗", "rank": 3, "power": 18, "cost": 10, "effect": "控"},
    {"name": "土壁",     "element": "地", "rank": 3, "power": 18, "cost": 10, "effect": "盾"},
    {"name": "湍流伪装", "element": "风", "rank": 3, "power": 18, "cost": 10, "effect": "隐"},
    {"name": "引燃",     "element": "火", "rank": 3, "power": 18, "cost": 10, "effect": "伤"},
    # 阶 4
    {"name": "冰针",     "element": "水", "rank": 4, "power": 23, "cost": 12, "effect": "伤"},
    {"name": "光电脉冲", "element": "光", "rank": 4, "power": 23, "cost": 12, "effect": "伤"},
    {"name": "毒藤",     "element": "木", "rank": 4, "power": 23, "cost": 12, "effect": "伤"},
    {"name": "雷击",     "element": "雷", "rank": 4, "power": 23, "cost": 12, "effect": "伤"},
    {"name": "暗幕",     "element": "暗", "rank": 4, "power": 23, "cost": 12, "effect": "控"},
    {"name": "陷足",     "element": "地", "rank": 4, "power": 23, "cost": 12, "effect": "控"},
    {"name": "声学扰乱", "element": "风", "rank": 4, "power": 23, "cost": 12, "effect": "控"},
    {"name": "助燃",     "element": "火", "rank": 4, "power": 23, "cost": 12, "effect": "增"},
    # 阶 5
    {"name": "水压刃",   "element": "水", "rank": 5, "power": 28, "cost": 15, "effect": "伤"},
    {"name": "光学迷彩", "element": "光", "rank": 5, "power": 28, "cost": 15, "effect": "隐"},
    {"name": "生长缠绕", "element": "木", "rank": 5, "power": 28, "cost": 15, "effect": "控"},
    {"name": "电磁护盾", "element": "雷", "rank": 5, "power": 28, "cost": 15, "effect": "盾"},
    {"name": "辐射屏蔽", "element": "暗", "rank": 5, "power": 28, "cost": 15, "effect": "屏"},
    {"name": "晶刺",     "element": "地", "rank": 5, "power": 28, "cost": 15, "effect": "伤"},
    {"name": "气压场",   "element": "风", "rank": 5, "power": 28, "cost": 15, "effect": "控"},
    {"name": "火焰鞭",   "element": "火", "rank": 5, "power": 28, "cost": 15, "effect": "伤"},
    # 阶 6
    {"name": "潜流",     "element": "水", "rank": 6, "power": 34, "cost": 18, "effect": "隐"},
    {"name": "聚能炮",   "element": "光", "rank": 6, "power": 34, "cost": 18, "effect": "伤"},
    {"name": "腐朽侵蚀", "element": "木", "rank": 6, "power": 34, "cost": 18, "effect": "伤"},
    {"name": "连锁咒",   "element": "雷", "rank": 6, "power": 34, "cost": 18, "effect": "伤"},
    {"name": "视野剥夺", "element": "暗", "rank": 6, "power": 34, "cost": 18, "effect": "控"},
    {"name": "岩障",     "element": "地", "rank": 6, "power": 34, "cost": 18, "effect": "盾"},
    {"name": "压差刃",   "element": "风", "rank": 6, "power": 34, "cost": 18, "effect": "伤"},
    {"name": "爆燃",     "element": "火", "rank": 6, "power": 34, "cost": 18, "effect": "伤"},
    # 阶 7
    {"name": "水镜",     "element": "水", "rank": 7, "power": 40, "cost": 21, "effect": "感"},
    {"name": "光压壁",   "element": "光", "rank": 7, "power": 40, "cost": 21, "effect": "盾"},
    {"name": "菌毯",     "element": "木", "rank": 7, "power": 40, "cost": 21, "effect": "控"},
    {"name": "静电力场", "element": "雷", "rank": 7, "power": 40, "cost": 21, "effect": "控"},
    {"name": "静默域",   "element": "暗", "rank": 7, "power": 40, "cost": 21, "effect": "控"},
    {"name": "晶壁",     "element": "地", "rank": 7, "power": 40, "cost": 21, "effect": "盾"},
    {"name": "飓风",     "element": "风", "rank": 7, "power": 40, "cost": 21, "effect": "伤"},
    {"name": "燎原",     "element": "火", "rank": 7, "power": 40, "cost": 21, "effect": "控"},
    # 阶 8
    {"name": "高压射流", "element": "水", "rank": 8, "power": 46, "cost": 25, "effect": "伤"},
    {"name": "波动冲击", "element": "光", "rank": 8, "power": 46, "cost": 25, "effect": "伤"},
    {"name": "形态干预", "element": "木", "rank": 8, "power": 46, "cost": 25, "effect": "控"},
    {"name": "雷暴",     "element": "雷", "rank": 8, "power": 46, "cost": 25, "effect": "伤"},
    {"name": "深层遮蔽", "element": "暗", "rank": 8, "power": 46, "cost": 25, "effect": "隐"},
    {"name": "地脉抬升", "element": "地", "rank": 8, "power": 46, "cost": 25, "effect": "控"},
    {"name": "气旋",     "element": "风", "rank": 8, "power": 46, "cost": 25, "effect": "控"},
    {"name": "熔流",     "element": "火", "rank": 8, "power": 46, "cost": 25, "effect": "伤"},
    # 阶 9
    {"name": "寒潮",     "element": "水", "rank": 9, "power": 55, "cost": 30, "effect": "伤"},
    {"name": "天光",     "element": "光", "rank": 9, "power": 55, "cost": 30, "effect": "伤"},
    {"name": "林域",     "element": "木", "rank": 9, "power": 55, "cost": 30, "effect": "控"},
    {"name": "天雷",     "element": "雷", "rank": 9, "power": 55, "cost": 30, "effect": "伤"},
    {"name": "无光域",   "element": "暗", "rank": 9, "power": 55, "cost": 30, "effect": "控"},
    {"name": "星陨",     "element": "地", "rank": 9, "power": 55, "cost": 30, "effect": "伤"},
    {"name": "大气坍缩", "element": "风", "rank": 9, "power": 55, "cost": 30, "effect": "伤"},
    {"name": "焚野",     "element": "火", "rank": 9, "power": 55, "cost": 30, "effect": "伤"},
]

# ---- 剑法：25 式，一套一个名字（用户口径 2026-12-05）----
# kind 三类，决定准入门槛（门槛用本世界自己的魔力环位阶称谓，见 virtual_world.SWORD_TITLES：
#   1-5 阶=剑士，6 阶=大师，7 阶=剑尊，8 阶=剑圣，9 阶=剑帝，10 阶=半神）：
#   贴身：无门槛，人人可练。
#   投射：门槛 6 阶「大师」，且须本人元素系与剑法同系，**或已凝奥能**（任一线 ≥8 阶）。
#   意境：门槛 8 阶「剑圣」，无元素要求，属领悟而非练习。
# 注意：《红尘泪》(红尘泪/hongchenlei.py) 的九品→仙绝是**另一个世界**（大央帝朝）的武道阶梯，
#       不得拿来解释本世界的「大师/剑圣」。
SWORD_ARTS = [
    # 基础（贴身，无门槛）
    {"name": "木剑式",   "element": "",   "kind": "贴身", "power": 10, "cost": 6,  "hits": 1, "threshold": 0,
     "desc": "入门架势，谁都练过"},
    # 水
    {"name": "波涛剑",   "element": "水", "kind": "贴身", "power": 44, "cost": 16, "hits": 3, "threshold": 0,
     "desc": "借腰力连出三斩，斩斩相衔"},
    {"name": "潮回剑",   "element": "水", "kind": "贴身", "power": 34, "cost": 12, "hits": 1, "threshold": 0,
     "desc": "退步卸开一击，顺势反撩"},
    {"name": "雾隐剑",   "element": "水", "kind": "贴身", "power": 30, "cost": 11, "hits": 1, "threshold": 0,
     "desc": "贴身短刺，借水雾遮形"},
    # 光
    {"name": "闪光剑法", "element": "光", "kind": "投射", "power": 50, "cost": 18, "hits": 8, "threshold": 6,
     "desc": "极短时间内连出满手光剑，化作密集光线射向对手"},
    {"name": "曦线剑",   "element": "光", "kind": "贴身", "power": 40, "cost": 14, "hits": 1, "threshold": 0,
     "desc": "蓄于剑尖的单点突刺"},
    {"name": "折光剑",   "element": "光", "kind": "贴身", "power": 28, "cost": 10, "hits": 1, "threshold": 0,
     "desc": "虚晃半步骗开重心再斩"},
    # 木
    {"name": "枯荣剑",   "element": "木", "kind": "贴身", "power": 46, "cost": 16, "hits": 2, "threshold": 0,
     "desc": "先守满一拍，再全力一击"},
    {"name": "荆棘剑",   "element": "木", "kind": "贴身", "power": 36, "cost": 13, "hits": 1, "threshold": 0,
     "desc": "带倒钩的划斩，伤口难合"},
    {"name": "缠藤剑",   "element": "木", "kind": "贴身", "power": 32, "cost": 12, "hits": 1, "threshold": 0,
     "desc": "以剑脊贴住对方兵器锁拿"},
    # 雷
    {"name": "雷光剑",   "element": "雷", "kind": "投射", "power": 48, "cost": 17, "hits": 3, "threshold": 6,
     "desc": "剑光随身形射出，三度贯穿"},
    {"name": "蓄雷剑",   "element": "雷", "kind": "贴身", "power": 56, "cost": 20, "hits": 1, "threshold": 0,
     "desc": "举剑过顶蓄力重劈"},
    {"name": "连雷剑",   "element": "雷", "kind": "贴身", "power": 42, "cost": 15, "hits": 3, "threshold": 0,
     "desc": "三度短促连刺"},
    # 暗
    {"name": "无声剑",   "element": "暗", "kind": "贴身", "power": 38, "cost": 14, "hits": 1, "threshold": 0,
     "desc": "收尽势音的暗杀直刺"},
    {"name": "夜障剑",   "element": "暗", "kind": "贴身", "power": 34, "cost": 12, "hits": 1, "threshold": 0,
     "desc": "扬灰遮目后撩斩"},
    {"name": "掩影剑",   "element": "暗", "kind": "贴身", "power": 30, "cost": 11, "hits": 1, "threshold": 0,
     "desc": "借影位移的侧身斩"},
    # 地
    {"name": "裂地剑",   "element": "地", "kind": "投射", "power": 54, "cost": 19, "hits": 2, "threshold": 6,
     "desc": "下劈震出的地浪沿地面扑向对手"},
    {"name": "崩岩剑",   "element": "地", "kind": "贴身", "power": 48, "cost": 18, "hits": 1, "threshold": 0,
     "desc": "以剑脊砸击甲面"},
    {"name": "磐剑",     "element": "地", "kind": "贴身", "power": 26, "cost": 10, "hits": 1, "threshold": 0,
     "desc": "压稳下盘硬接，反震对方虎口"},
    # 风
    {"name": "涡风剑",   "element": "风", "kind": "贴身", "power": 52, "cost": 18, "hits": 4, "threshold": 0,
     "desc": "连续旋身扫斩"},
    {"name": "轻身剑",   "element": "风", "kind": "贴身", "power": 36, "cost": 13, "hits": 1, "threshold": 0,
     "desc": "借升力的跃起下斩"},
    {"name": "湍流剑",   "element": "风", "kind": "贴身", "power": 30, "cost": 11, "hits": 1, "threshold": 0,
     "desc": "步迹乱其节奏的近身换向"},
    # 火
    {"name": "飞焰剑",   "element": "火", "kind": "投射", "power": 46, "cost": 17, "hits": 4, "threshold": 6,
     "desc": "泼出灯油点燃，火点散射向对手"},
    {"name": "燎刃剑",   "element": "火", "kind": "贴身", "power": 40, "cost": 15, "hits": 1, "threshold": 0,
     "desc": "剑身贴油布引燃再挥"},
    {"name": "灼骨剑",   "element": "火", "kind": "贴身", "power": 34, "cost": 13, "hits": 1, "threshold": 0,
     "desc": "贴身短刺，创口灼痛难用力"},
    # 意境（无元素，领悟）
    {"name": "裂空斩",   "element": "",   "kind": "意境", "power": 60, "cost": 21, "hits": 1, "threshold": 8,
     "desc": "字面意义的切裂空间；剑圣以上才能领悟，练是练不出来的"},
]

# 基础剑术熟练度：0-100。剑法无位阶，所以威力由熟练度决定能"发挥出几成"：
#   熟练度 0 → 只发挥 15%（再好的招式也打不出威力），100 → 100% 全力。
SWORD_PROF_MAX = 100.0
SWORD_PROF_FLOOR = 0.15

# 奥能：任一线达到 8 阶后替代魔力的上位能量（用户口径 2026-12-05）。
# 本世界 8 阶的称谓正是「剑圣」（魔力环线）/「圣者」（魔核线），与此吻合。
AONENG_RANK = 8


def current_spell(rank, element=None):
    """该魔核阶可用的最高阶法术。element 给定时，同阶优先取本人元素系。"""
    best = None
    for s in MAGIC_SPELLS:
        if s["rank"] > rank:
            continue
        if best is None:
            best = s
            continue
        if s["rank"] > best["rank"]:
            best = s
        elif s["rank"] == best["rank"] and element and s["element"] == element:
            best = s
    return best


def sword_available(form, sword_rank, element=None, aoneng=False):
    """该式剑法此人能否用：贴身无门槛；投射需 6 阶 + 同元素或奥能；意境需 8 阶。"""
    if sword_rank < form["threshold"]:
        return False
    if form["kind"] == "投射":
        return bool(form["element"]) and (element == form["element"] or aoneng)
    return True


def best_sword(sword_rank=1, element=None, aoneng=False):
    """自动选招：可用式里取基准威力最高（熟练度加成在结算层乘）。"""
    pool = [s for s in SWORD_ARTS
            if sword_available(s, sword_rank, element, aoneng)]
    return max(pool, key=lambda s: (s["power"], s["name"])) if pool else None


def sword_power_scale(prof):
    """基础剑术熟练度 → 剑法威力倍率（0 熟练度只发挥 15%，满值 100%）。"""
    p = max(0.0, min(SWORD_PROF_MAX, float(prof or 0.0)))
    return SWORD_PROF_FLOOR + (1.0 - SWORD_PROF_FLOOR) * (p / SWORD_PROF_MAX)


def npc_sword_prof(sword_rank):
    """NPC 没有修炼任务：熟练度由魔力环阶位线性派生（1 阶=0，10 阶=100）。"""
    r = max(1, min(10, int(sword_rank or 1)))
    return SWORD_PROF_MAX * (r - 1) / 9.0


# ------------------------------------------------------------
# 抽签接口（确定性：只消费传入的 rng）
# ------------------------------------------------------------
def draw_vocation(rng):
    return rng.choices(VOCATION_POOL, weights=[e["w"] for e in VOCATION_POOL])[0]


def draw_common_vocation(rng):
    """NPC 普通职阶抽签（第二批）：只从凡阶 35 池抽（谋生职业），
    权重沿用池内原值；消费注入的 world._rng，同 seed 同抽签。"""
    _common=[e for e in VOCATION_POOL if e["tier"]==0]
    return rng.choices(_common, weights=[e["w"] for e in _common])[0]


# 元素亲和随魔力特性同得（2026-11-17 用户口径）：人族默认无亲和，
# 抽到带元素的特性才有（功能类「吸血/元素」不计入单一元素系）。
AFFINITY_ELEMENT = {
    "流水": "水", "净化": "水", "冰晶": "水", "潮息": "水",
    "威光": "光", "辉疗": "光", "迷彩": "光",
    "木灵亲和": "木", "生机": "木", "缠藤": "木", "腐朽再生": "木",
    "疾雷": "雷", "电磁护盾": "雷", "磁感": "雷", "电疗": "雷",
    "匿影": "暗", "静默": "暗", "遮蔽": "暗",
    "磐固": "地", "土障": "地", "矿感": "地",
    "轻身": "风", "湍流": "风", "气压场": "风",
    "灼炼": "火", "爆燃": "火", "引燃": "火",
}


def draw_affinity(rng):
    """先掷觉醒（AWAKEN_RATE），觉醒后按池内权重抽特性；未觉醒返回 None。"""
    if rng.random() >= AWAKEN_RATE:
        return None
    return rng.choices(AFFINITY_POOL, weights=[e["w"] for e in AFFINITY_POOL])[0]


def _normalize_pool_weights(pool, target=1000):
    """把权重和归一到 target（本库口径：恰为 1000，见上方注释）。

    池子扩编后和会漂（实测 70 条合计 969）。按比例缩放可保持各职阶的**相对抽取率不变**，
    残差补到权重最大的一条上，保证总和精确等于 target。纯确定性，不涉及随机。"""
    total = sum(e["w"] for e in pool)
    if total == target:
        return
    k = target / float(total)
    for e in pool:
        e["w"] = int(round(e["w"] * k))
    resid = target - sum(e["w"] for e in pool)
    if resid:
        max(pool, key=lambda e: e["w"])["w"] += resid


_normalize_pool_weights(VOCATION_POOL)


def vocation_weight_sum():
    return sum(e["w"] for e in VOCATION_POOL)


def affinity_weight_sum():
    return sum(e["w"] for e in AFFINITY_POOL)


def vocation_names():
    return [e["name"] for e in VOCATION_POOL]


def affinity_names():
    return [e["name"] for e in AFFINITY_POOL]


def tier_weights():
    """各稀有度权重份额（供分布检验复算）。"""
    out = {t: 0 for t in RARITY_NAMES}
    for e in VOCATION_POOL:
        out[e["tier"]] += e["w"]
    return out


def unwired_effects():
    """库完整性自检：返回所有未接线的效果键（应为空列表——公示即执行）。"""
    out = []
    for pool in (VOCATION_POOL, AFFINITY_POOL):
        for e in pool:
            for k in e["effects"]:
                if k not in KNOWN_EFFECTS and (id(pool), k) not in out:
                    out.append((id(pool), k))
    return out


def verify_pool():
    """库的自检清单（返回问题列表；空列表=通过）。"""
    problems = []
    # 1) 始祖不得入池
    if any(e["name"] == "始祖" for e in VOCATION_POOL):
        problems.append("始祖进入了抽签池（应为伊莉斯专属，不入抽签）")
    # 2) 职阶权重和
    if vocation_weight_sum() != 1000:
        problems.append("职阶权重和=%d（应为 1000）" % vocation_weight_sum())
    # 3) 魔力特性不分级
    if any(e["tier"] is not None for e in AFFINITY_POOL):
        problems.append("魔力特性出现了 tier 值（世界观未给分档体系）")
    # 4) 不得含概念型特性（时空/星辰/命运类）
    banned = {"空间", "时光", "星穹", "命运", "星辉", "时空双鉴", "灵魂共鸣", "创世之息"}
    hit = banned & {e["name"] for e in AFFINITY_POOL}
    if hit:
        problems.append("魔力特性含越出世界观的概念型条目：%s" % sorted(hit))
    # 5) 八元素不得作为魔力特性
    hit2 = set(ELEMENT_ORDER) & {e["name"] for e in AFFINITY_POOL}
    if hit2:
        problems.append("八元素被误列为魔力特性：%s（元素是固有属性）" % sorted(hit2))
    # 6) 未接线效果
    if unwired_effects():
        problems.append("存在未接线效果键：%s" % unwired_effects())
    # 7) 八元素完整
    if set(ELEMENT_ORDER) != {"水", "光", "木", "雷", "暗", "地", "风", "火"}:
        problems.append("八元素集合不正确")
    return problems
