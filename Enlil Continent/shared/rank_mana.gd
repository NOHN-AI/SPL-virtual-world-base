class_name RankMana
## 位阶 / 魔力池 / 奥能 —— 从 Python 引擎搬过来的规则
## =====================================================================
## 权威源仍是 Python（demo/virtual_world.py 的 PlayerAgent）：桥接快照里的
## `player` 段优先，本文件用于离线兜底与本地推导。**两边口径必须一致**——
## 改这里就要同步改 Python，反之亦然。
##
## 口径锚点（2026-12-05 用户口径）：
##   · 三线并行：魔核强度（魔法）/ 魔力环（剑法）/ 体能（精血炼化），各自 1-10 阶。
##   · 位阶称谓取本世界自己的三张表（见下方常量），与《红尘泪》那个世界的
##     九品→仙绝阶梯**无关**，不得混用。
##   · 奥能：任一线 ≥ 8 阶后替代魔力的上位能量（本世界 8 阶称谓＝剑圣 / 圣者）。
##     容量 = 240 + 40×(最高线阶位-8)，8 阶处与旧公式 100+20×(魔核阶-1) 刚好衔接；
##     冥想回复减半（奥能靠累积，不靠打坐猛灌）。

const MAGIC_TITLES := {1: "学徒", 2: "术士", 3: "术士", 4: "术师", 5: "术师",
	6: "术师", 7: "贤者", 8: "圣者", 9: "魔法帝", 10: "半神"}
const SWORD_TITLES := {1: "剑士", 2: "剑士", 3: "剑士", 4: "剑士", 5: "剑士",
	6: "大师", 7: "剑尊", 8: "剑圣", 9: "剑帝", 10: "半神"}
const BODY_TITLES := {1: "凡躯", 2: "壮士", 3: "劲士", 4: "武者", 5: "武师",
	6: "宗师", 7: "大宗师", 8: "金刚", 9: "不灭", 10: "半神"}

## 升阶阶梯：RANK_XP[i] 是从 i 阶升到 i+1 阶所需的累计 XP（与 Python 同表）
const RANK_XP := [0, 250, 800, 2000, 4500, 9000, 16000, 28000, 48000, 80000]

const AONENG_RANK := 8
const MEDITATE_MANA := 8.0        # 冥想每 tick 回魔（奥能池减半）

# 基础剑术熟练度（与 Python 侧 vocations.SWORD_PROF_MAX / SWORD_PROF_FLOOR 同口径）：
# 剑法无位阶，熟练度决定"能发挥出几成"——0 只发挥 15%，100 全力。
const SWORD_PROF_MAX := 100.0
const SWORD_PROF_FLOOR := 0.15


static func sword_power_scale(prof: float) -> float:
	var p := clampf(prof, 0.0, SWORD_PROF_MAX)
	return SWORD_PROF_FLOOR + (1.0 - SWORD_PROF_FLOOR) * (p / SWORD_PROF_MAX)


static func is_aoneng(magic_rank: int, sword_rank: int) -> bool:
	return maxi(magic_rank, sword_rank) >= AONENG_RANK


static func mana_max(magic_rank: int, sword_rank: int) -> float:
	if is_aoneng(magic_rank, sword_rank):
		return 240.0 + 40.0 * float(maxi(magic_rank, sword_rank) - AONENG_RANK)
	return 100.0 + 20.0 * float(magic_rank - 1)


static func mana_label(magic_rank: int, sword_rank: int) -> String:
	return "奥能" if is_aoneng(magic_rank, sword_rank) else "魔力"


static func meditate_mana(magic_rank: int, sword_rank: int) -> float:
	return MEDITATE_MANA * (0.5 if is_aoneng(magic_rank, sword_rank) else 1.0)


static func rank_title(magic_rank: int, sword_rank: int, body_rank: int) -> String:
	return "魔核%d阶%s · 魔力环%d阶%s · 体能%d阶%s" % [
		magic_rank, MAGIC_TITLES.get(magic_rank, ""),
		sword_rank, SWORD_TITLES.get(sword_rank, ""),
		body_rank, BODY_TITLES.get(body_rank, "")]


static func rank_for_xp(xp: float) -> int:
	## 由累计 XP 推阶位（1-10），供离线兜底显示
	var r := 1
	for i in range(1, RANK_XP.size()):
		if xp >= float(RANK_XP[i]):
			r = i + 1
	return mini(r, 10)


static func hud_line(p: Dictionary) -> String:
	## 优先用桥接给的权威值；缺字段时本地按同口径推导
	var mr := int(p.get("magic_rank", 1))
	var sr := int(p.get("sword_rank", 1))
	var br := int(p.get("body_rank", 1))
	var label: String = p.get("mana_label", mana_label(mr, sr))
	var mx: float = float(p.get("mana_max", mana_max(mr, sr)))
	var cur: float = float(p.get("mana", mx))
	var prof: float = float(p.get("sword_prof", 0.0))
	return "%s\n%s %.0f / %.0f    基础剑术熟练度 %.0f" % [
		rank_title(mr, sr, br), label, cur, mx, prof]
