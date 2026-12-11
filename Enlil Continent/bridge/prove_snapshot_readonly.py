#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""证明 `snapshot()` 是纯观察者：加读端字段不改世界轨迹。

为什么要跑这个：bridge_server.py 文件头写着"快照是派生态：不参与 state_hash，
不影响世界可复现性"，这只是一句注释。本轮我往 `snapshot()` 里加了 `"b"` 字段
（透出 `world.buildings`），并在里面调用了 `world.get_stats()`。这两处**有没有副作用**，
不能靠读代码认定 —— `getattr` / `round` 没有，但 `get_stats()` 内部会不会顺手记账，
读不出来。所以做两次完全相同的世界演化，一次穿插调 snapshot、一次不调，比最终哈希。

判据（三条，缺一不可）：
  1. 同一个 world 上反复 snapshot() 前后，state_hash() 不变 —— 观测不改当下状态。
  2. "穿插观测"与"纯净演化"跑完同样步数后哈希相等 —— 观测不改后续轨迹。
  3. 换进程重跑（不同 PYTHONHASHSEED）哈希仍相等 —— 结论不是内存偶然性。

用法：
    python Enlil Continent/bridge/prove_snapshot_readonly.py [--warmup 300] [--steps 60]
退出码 0 = 三条全过；1 = 有副作用（这次改动不能上）。
"""
import argparse
import json
import os
import subprocess
import sys

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

HERE = os.path.dirname(os.path.abspath(__file__))
_REPO_ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(_REPO_ROOT, "demo"))
sys.path.insert(0, HERE)

import bridge_server as bs          # noqa: E402
import virtual_world as vw          # noqa: E402


def build(warmup: int, seed: int):
    cfg = vw.WorldConfig(
        world_size=60, initial_agents=30, initial_resources=80,
        initial_buildings=8, seed=seed, ticks_per_year=1,
    )
    w = vw.NohnWorld(cfg)
    w.add_player()
    for _ in range(warmup):
        w.tick()
    return w


def evolve(warmup: int, steps: int, observe: bool, seed: int = 42):
    """跑 steps 个 tick；observe=True 时每个 tick 之后采一次快照。"""
    w = build(warmup, seed)
    h_before = w.state_hash()
    n_obs = 0
    for i in range(steps):
        w.tick()
        if observe:
            bs.snapshot(w, 6 * 3600.0 + i * 100.0)
            n_obs += 1
    return h_before, w.state_hash(), n_obs, len(getattr(w, "buildings", []))


def same_object(warmup: int, seed: int = 42) -> bool:
    """判据 1：同一对象上反复 snapshot 前后哈希不动。"""
    w = build(warmup, seed)
    h0 = w.state_hash()
    for k in range(50):
        bs.snapshot(w, 6 * 3600.0 + k * 7.0)
    h1 = w.state_hash()
    if h0 != h1:
        print("[FAIL] 判据1 snapshot() 改了当下状态 %s -> %s" % (h0[:16], h1[:16]))
        return False
    print("[ok ] 判据1 同一对象 50 次 snapshot 前后哈希不动  %s" % h0[:16])
    return True


def child_run(warmup: int, steps: int, observe: bool, seed_val: str) -> str:
    """子进程重跑，换 PYTHONHASHSEED，证明结论不依赖本进程的哈希随机化。"""
    argv = [sys.executable, os.path.abspath(__file__),
            "--warmup", str(warmup), "--steps", str(steps), "--seed", "42"]
    if observe:
        argv.append("--observe")
    env = dict(os.environ, PYTHONHASHSEED=seed_val, PYTHONIOENCODING="utf-8")
    try:
        r = subprocess.run(argv, capture_output=True, text=True, env=env,
                           encoding="utf-8", errors="replace",
                           cwd=HERE, timeout=900)
    except Exception as e:
        print("[FAIL] 子进程启动失败 %r" % (e,))
        return ""
    for line in (r.stdout or "").splitlines():
        if line.startswith("__FINAL__"):
            return line.split()[1]
    print("[FAIL] 子进程没给出终态哈希：\n%s\n%s"
          % ((r.stdout or "")[-600:], (r.stderr or "")[-600:]))
    return ""


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--warmup", type=int, default=300)
    ap.add_argument("--steps", type=int, default=40)
    ap.add_argument("--seed", type=int, default=42)
    ap.add_argument("--observe", action="store_true")   # 子进程模式：只打印终态哈希
    ap.add_argument("--cross-process", action="store_true", default=True)
    args = ap.parse_args()

    if args.observe:
        _, h, _, _ = evolve(args.warmup, args.steps, True, args.seed)
        print("__FINAL__ %s" % h)
        return 0

    ok = True
    print("[info ] warmup=%d steps=%d seed=%d" % (args.warmup, args.steps, args.seed))

    hb_a, ha_a, nobs, nb = evolve(args.warmup, args.steps, True, args.seed)
    hb_b, ha_b, _, _ = evolve(args.warmup, args.steps, False, args.seed)
    print("[info ] 服务端建筑数 buildings=%d，本轮 snapshot 调用 %d 次" % (nb, nobs))
    print("[info ] 观测轨迹   start=%s end=%s" % (hb_a[:16], ha_a[:16]))
    print("[info ] 纯净轨迹   start=%s end=%s" % (hb_b[:16], ha_b[:16]))

    if hb_a != hb_b:
        print("[FAIL] 判据2 前置不成立：同参数两次起局哈希就不同，仿真本身不确定")
        return 1
    if ha_a != ha_b:
        print("[FAIL] 判据2 观测改变了后续轨迹")
        ok = False
    else:
        print("[ok ] 判据2 穿插 %d 次 snapshot 的轨迹与纯净演化终态哈希相等" % nobs)

    if not same_object(args.warmup, args.seed):
        ok = False

    if args.cross_process:
        h_p1 = child_run(args.warmup, args.steps, True, "0")
        h_p2 = child_run(args.warmup, args.steps, True, "1")
        if h_p1 and h_p1 == h_p2 == ha_a:
            print("[ok ] 判据3 三个进程（PYTHONHASHSEED 默认/0/1）终态哈希一致 %s" % h_p1[:16])
        else:
            print("[FAIL] 判据3 跨进程不一致 本进程=%s p0=%s p1=%s"
                  % (ha_a[:16], h_p1[:16], h_p2[:16]))
            ok = False

    # 顺手把快照 payload 打出来，确认 b 字段真的在、形状是 [[type,gx,gy,owner],...]
    w = build(args.warmup, args.seed)
    snap = bs.snapshot(w, 6 * 3600.0)
    b = snap.get("b")
    print("[info ] snapshot 键 = %s" % ",".join(sorted(snap.keys())))
    print("[info ] b 字段 = %s" % json.dumps(b, ensure_ascii=False))
    if not isinstance(b, list) or not b or not isinstance(b[0], list) or len(b[0]) != 4:
        print("[WARN] b 字段形状不是 [[type,gx,gy,owner],...]，客户端按这个形状解")
        ok = False

    print("\n[RESULT] %s" % ("快照是纯观察者，本次改动不动世界语义"
                             if ok else "存在副作用，改动不能上"))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
