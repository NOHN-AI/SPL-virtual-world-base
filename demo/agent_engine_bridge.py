# -*- coding: utf-8 -*-
"""agent-engine 桥（2026-11-29 长链任务）：让 demo 的 NPC 拥有跨会话的持久灵魂。
====================================================================

把 demo 仿真的社交事件（交易/切磋/婚育/生死/创作）镜像进
system/agent_engine.py 的 MemoryVault——SQLite 落盘 + HMAC 封存
（MemoryGuardian），NPC 的记忆因此**跨会话存续**：
  本次会话赠过食物的居民，下次启动仍记得——并经由 GoalGenerator
  的 npc_memory_echo 触发器把旧记忆变成新任务（涌现，无剧本）。

纪律（与 persona/goal 层同一豁免口径，2026-11-29 审查确认）：
  - 桥是旁路：绝不写入世界账本态/state_hash；绝不消费 world._rng；
  - 节流：同一 (aid,kind) 至少间隔 min_gap tick，防长会话灌爆；
  - 旁路安全：任何引擎侧故障（缺库/缺表/磁盘）只降级为"没有记忆"，
    不允许波及仿真主循环。
"""
import hashlib
import os
import sys

_HERE = os.path.dirname(os.path.abspath(__file__))
_ROOT = os.path.dirname(_HERE)
if _ROOT not in sys.path:
    sys.path.insert(0, _ROOT)          # system/ 是仓库根下的包

_SOUL_PREFIX = "demo-npc:"


def soul_of(aid: str) -> str:
    """aid → 稳定 soul_hash（引擎按灵魂索引记忆；demo 用 aid 派生确定性灵魂）。"""
    return hashlib.sha256((_SOUL_PREFIX + aid).encode("utf-8")).hexdigest()


class AgentEngineBridge:
    """demo ↔ system/agent_engine 的记忆镜像桥。"""

    def __init__(self, data_dir: str = None):
        self.ok = False                 # 引擎可用性（导入/建库失败 → False，全接口降级）
        self._vault = None
        self._recent = {}               # aid -> [(tick,kind,text)...] 运行期索引（最近 8 条）
        self._last = {}                 # (aid,kind) -> tick（节流）
        self._count = {}                # aid -> 累计条数（含跨会话）
        try:
            from system.agent_engine import MemoryVault   # 延迟导入：失败不致命
            data_dir = data_dir or os.path.join(_HERE, ".world_data", "agent_engine")
            os.makedirs(data_dir, exist_ok=True)
            self._vault = MemoryVault(data_dir=data_dir)
            self.ok = True
        except Exception as _e:
            self._err = str(_e)

    def record(self, aid, tick, kind, text, tags=None, min_gap: int = 30) -> bool:
        """把一条社交事件写入该 NPC 的持久灵魂。返回是否真正落库（节流/故障为 False）。"""
        if not self.ok:
            return False
        if tick - self._last.get((aid, kind), -(10 ** 12)) < min_gap:
            return False
        self._last[(aid, kind)] = tick
        mem = {"kind": kind, "text": text, "tick": tick, "tags": list(tags or [])}
        try:
            self._vault.store_memory(soul_of(aid), mem)
        except Exception:
            return False
        self._recent.setdefault(aid, []).append((tick, kind, text))
        self._recent[aid] = self._recent[aid][-8:]
        self._count[aid] = self._count.get(aid, 0) + 1
        return True

    def recall(self, aid, limit: int = 6):
        """按灵魂取最近记忆（跨会话；含本会话）。故障降级为空。"""
        out = []
        if not self.ok:
            return out
        try:
            for r in self._vault.recall_memory(soul_of(aid)):
                out.append(r["memory"])
        except Exception:
            pass
        return out[-limit:]

    def count(self, aid) -> int:
        """该灵魂的记忆总条数（跨会话累计）。"""
        if aid in self._count:
            return self._count[aid]
        n = 0
        if self.ok:
            try:
                n = len(self._vault.recall_memory(soul_of(aid)))
            except Exception:
                n = 0
        self._count[aid] = n
        return n

    def verify(self, aid) -> bool:
        """封存校验：该灵魂的全部记忆未被篡改。"""
        if not self.ok:
            return False
        try:
            return self._vault.verify_all(soul_of(aid))
        except Exception:
            return False
