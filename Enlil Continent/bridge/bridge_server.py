#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Second Reality 3D bridge —— 把 demo 的仿真世界广播给 Godot 客户端。

为什么是 WebSocket 而不是 gRPC：
    Godot 4 没有官方 gRPC 绑定，需要自己编译 C++ 扩展（godot-grpc）。
    WebSocket 是 Godot 内置能力（WebSocketPeer），协议不同、能力等价：
    单向推送世界快照，客户端只读渲染，不回写状态。

用法：
    python bridge_server.py                    # 默认 ws://127.0.0.1:8766
    python bridge_server.py --port 9000 --tick-hz 4  # 每秒推送 4 次快照

设计约束：
    - 只读：绝不回写 world 状态，客户端是纯观察者。
    - 快照是派生态：不参与 state_hash，不影响世界可复现性。
    - 世界仍由 (config, seed) 唯一确定；断开重连不会改变轨迹。
"""
import argparse
import asyncio
import json
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
# 本文件现居 Enlil Continent/bridge/，仓库根在其上两级：<repo>/Enlil Continent/bridge → <repo>
_REPO_ROOT = os.path.dirname(os.path.dirname(HERE))
DEMO_DIR = os.path.join(_REPO_ROOT, "demo")
if DEMO_DIR not in sys.path:
    sys.path.insert(0, DEMO_DIR)

import virtual_world as vw

try:
    from websockets.asyncio.server import serve
except Exception:  # 兼容旧版 websockets
    from websockets import serve

# 阿尔法历每年 360 天，与 2D 和 3D 客户端的历法一致。
TIME_SCALE = 2.0
YEAR_SECONDS = 360 * 86400
START_SECONDS = 6 * 3600.0   # 阿尔法历 1247-01-01 06:00 开局，正好日出


def advance_world(world, clock_started_at, initial_tick):
    """推进已进入的游戏年，返回同一次采样的世界时间。"""
    world_time = START_SECONDS + (time.monotonic() - clock_started_at) * TIME_SCALE
    target_tick = initial_tick + int(world_time // YEAR_SECONDS)
    while world._tick < target_tick:
        world.tick()
    return world_time


def snapshot(world, world_time):
    """把世界压成客户端要的最小视图。字段用短名，减少带宽。"""
    agents = []
    for a in world.agents:
        if not a.alive:
            continue
        agents.append({
            "id": a.aid,
            "n": a.name,
            "x": a.pos.x,
            "y": a.pos.y,
            "s": a.state.value if hasattr(a.state, "value") else str(a.state),
            "hp": round(float(a.hp), 1),
            "v": a.vocation or "",
            "e": a.element or "",
            "w": round(float(a.wealth), 0),
            "g": a.generation,
        })

    try:
        st = world.get_stats()
        stats = {
            "alive": st.get("alive", len(agents)),
            "dead": st.get("dead", 0),
            "births": st.get("births", 0),
            "avg_wealth": round(float(st.get("avg_wealth", 0.0)), 1),
            "violations": st.get("violations", 0),
        }
    except Exception:
        stats = {"alive": len(agents)}

    out = {
        "tick": getattr(world, "_tick", 0),
        "wt": world_time,
        "ts": TIME_SCALE,
        "agents": agents,
        "stats": stats,
        # 建筑权威表。world.buildings 本来就在 export_state() 里（因此也已在
        # state_hash 的哈希输入中），这里只是**透传**，不新增采集、不动仿真、
        # 不消耗 RNG —— 所以世界指纹不会因此改变。
        # 初版漏了这条，导致 3D 客户端只能自己硬编码 5 栋，于是"看到的房子"
        # 和"世界里登记的房子"变成两套 —— 正是 shared/ground.gdshader 文件头
        # 点名要消灭的那类 bug。
        # 每项：[type, gx, gy, owner]，owner 缺省为 -1（初始建筑没有归属者）。
        "b": [
            [bt["type"], bt["pos"][0], bt["pos"][1], bt.get("owner", -1)]
            for bt in getattr(world, "buildings", [])
        ],
    }
    p = getattr(world, "player", None)
    if p is not None:
        out["player"] = player_block(p)
    return out


def player_block(p):
    """玩家位阶 / 魔力池 / 奥能（Godot 客户端显示用；仍是只读派生态，不回写世界）。"""
    return {
        "pid": p.pid,
        "magic_rank": p.magic_rank, "sword_rank": p.sword_rank, "body_rank": p.body_rank,
        "magic_title": p.MAGIC_TITLES.get(p.magic_rank, ""),
        "sword_title": p.SWORD_TITLES.get(p.sword_rank, ""),
        "body_title": p.BODY_TITLES.get(p.body_rank, ""),
        "mana": round(float(p.mana), 1), "mana_max": round(float(p.mana_max()), 1),
        "aoneng": bool(p.is_aoneng()), "mana_label": p.mana_label(),
        "sword_prof": round(float(getattr(p, "sword_prof", 0.0) or 0.0), 1),
        "rank_title": p.rank_title(),
    }


async def run(args):
    cfg = vw.WorldConfig(
        world_size=args.world_size,
        initial_agents=args.agents,
        initial_resources=80,
        initial_buildings=8,
        seed=args.seed,
        ticks_per_year=1,
    )
    world = vw.NohnWorld(cfg)
    if getattr(args, "with_player", True):
        # 玩家位阶/魔力池/奥能要经快照推给 3D 客户端，故世界需带一个 PlayerAgent。
        # 桥是只读的：没有任何客户端驱动它，它只占一份创世划转的财富（守恒式仍成立）。
        world.add_player()

    warmup_started_at = time.monotonic()
    for _ in range(args.warmup):
        world.tick()
    print("[bridge] 预热 %d tick，用时 %.1fs，存活 %d"
          % (args.warmup, time.monotonic() - warmup_started_at,
             sum(1 for a in world.agents if a.alive)), flush=True)
    clock_started_at = time.monotonic()
    initial_tick = world._tick

    clients = set()

    async def handler(ws):
        clients.add(ws)
        addr = getattr(ws, "remote_address", "?")
        print("[bridge] 客户端接入 %s（在线 %d）" % (addr, len(clients)), flush=True)
        try:
            world_time = advance_world(world, clock_started_at, initial_tick)
            await ws.send(json.dumps(snapshot(world, world_time), ensure_ascii=False))
            async for _ in ws:
                pass          # 客户端是只读观察者，收到的消息直接忽略
        except Exception:
            pass
        finally:
            clients.discard(ws)
            print("[bridge] 客户端断开（在线 %d）" % len(clients), flush=True)

    async def pump():
        interval = 1.0 / max(args.tick_hz, 0.1)
        while True:
            world_time = advance_world(world, clock_started_at, initial_tick)
            if clients:
                msg = json.dumps(snapshot(world, world_time), ensure_ascii=False)
                dead = []
                for ws in list(clients):
                    try:
                        await ws.send(msg)
                    except Exception:
                        dead.append(ws)
                for d in dead:
                    clients.discard(d)
            await asyncio.sleep(interval)

    print("[bridge] 监听 ws://%s:%d （世界时间 %.1f 倍，快照 %.1f 帧/秒）"
          % (args.host, args.port, TIME_SCALE, args.tick_hz), flush=True)
    async with serve(handler, args.host, args.port, ping_interval=20):
        await pump()


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--host", default="127.0.0.1")
    p.add_argument("--port", type=int, default=8766)
    p.add_argument("--seed", type=int, default=42)
    p.add_argument("--agents", type=int, default=30)
    p.add_argument("--world-size", dest="world_size", type=int, default=60)
    p.add_argument("--warmup", type=int, default=1200, help="开服前快进的 tick 数")
    p.add_argument("--tick-hz", dest="tick_hz", type=float, default=2.0, help="快照推送频率")
    p.add_argument("--ticks-per-frame", type=int, help="旧版参数，年度 tick 现在由世界时钟决定")
    p.add_argument("--with-player", dest="with_player", action="store_true", default=True,
                   help="世界带一个 PlayerAgent，并经快照推送位阶/魔力池/奥能（默认开）")
    p.add_argument("--no-player", dest="with_player", action="store_false",
                   help="不带玩家（2D 客户端只画居民时可关）")
    args = p.parse_args()
    if args.ticks_per_frame is not None:
        print("[bridge] --ticks-per-frame 已停用，按阿尔法历跨年推进 tick", file=sys.stderr)
    try:
        asyncio.run(run(args))
    except KeyboardInterrupt:
        print("\n[bridge] 收到中断，退出", flush=True)


if __name__ == "__main__":
    main()
