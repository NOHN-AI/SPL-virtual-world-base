"""程序合成 Demo 所需的脚步与环境音，不依赖外部音效库。

设计取向：短、干、低存在感。脚步是给"走起来有反馈"，不是给"听音乐"。
"""
import sys
import wave
from pathlib import Path

import numpy as np

SR = 44100


def save(path: Path, data: np.ndarray) -> None:
    data = np.clip(data, -1.0, 1.0)
    pcm = (data * 32767).astype("<i2")
    with wave.open(str(path), "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(SR)
        f.writeframes(pcm.tobytes())
    print(f"{path.name} {len(data) / SR:.2f}s")


def env(n: int, attack: float, decay: float) -> np.ndarray:
    a = max(1, int(SR * attack))
    d = max(1, int(SR * decay))
    e = np.ones(n)
    e[:a] = np.linspace(0, 1, a)
    tail = np.linspace(1, 0, d) ** 2.2
    e[-d:] = np.minimum(e[-d:], tail)
    return e


def band(x: np.ndarray, lo: float, hi: float) -> np.ndarray:
    """极简二阶带通：两级一阶高通 + 一级一阶低通，够用且不引依赖。"""
    dt = 1.0 / SR
    rc_hi = 1.0 / (2 * np.pi * lo)
    a_hi = rc_hi / (rc_hi + dt)
    y = np.copy(x)
    for _ in range(2):
        out = np.empty_like(y)
        prev_x = 0.0
        prev_y = 0.0
        for i, v in enumerate(y):
            out[i] = a_hi * (prev_y + v - prev_x)
            prev_x = v
            prev_y = out[i]
        y = out
    rc_lo = 1.0 / (2 * np.pi * hi)
    a_lo = dt / (rc_lo + dt)
    out = np.empty_like(y)
    prev = 0.0
    for i, v in enumerate(y):
        prev = prev + a_lo * (v - prev)
        out[i] = prev
    return out


def foot_grass() -> np.ndarray:
    n = int(SR * 0.13)
    noise = np.random.default_rng(11).normal(0, 1, n)
    body = band(noise, 700, 3600)
    body *= env(n, 0.004, 0.11)
    body /= np.max(np.abs(body)) + 1e-9
    return body * 0.42


def foot_stone() -> np.ndarray:
    n = int(SR * 0.09)
    rng = np.random.default_rng(22)
    noise = band(rng.normal(0, 1, n), 1200, 6000)
    noise *= env(n, 0.002, 0.07)
    t = np.arange(n) / SR
    click = np.sin(2 * np.pi * 168 * t) * np.exp(-t * 55) * 0.5
    out = noise / (np.max(np.abs(noise)) + 1e-9) * 0.35 + click
    return out * 0.55


def foot_water() -> np.ndarray:
    n = int(SR * 0.22)
    rng = np.random.default_rng(33)
    noise = band(rng.normal(0, 1, n), 250, 2200)
    t = np.arange(n) / SR
    wob = 0.6 + 0.4 * np.sin(2 * np.pi * 9 * t)
    out = noise * wob * env(n, 0.01, 0.20)
    out /= np.max(np.abs(out)) + 1e-9
    return out * 0.38


def ambient_wind(seconds: float = 6.0) -> np.ndarray:
    n = int(SR * seconds)
    rng = np.random.default_rng(44)
    base = band(rng.normal(0, 1, n), 90, 700)
    t = np.arange(n) / SR
    gust = 0.55 + 0.30 * np.sin(2 * np.pi * 0.11 * t) + 0.15 * np.sin(2 * np.pi * 0.037 * t)
    out = base * gust
    out /= np.max(np.abs(out)) + 1e-9
    # 首尾交叉淡化，循环时不咔
    fade = int(SR * 0.6)
    out[:fade] *= np.linspace(0, 1, fade)
    out[-fade:] *= np.linspace(1, 0, fade)
    return out * 0.26


def main() -> None:
    out = Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    save(out / "foot_grass.wav", foot_grass())
    save(out / "foot_stone.wav", foot_stone())
    save(out / "foot_water.wav", foot_water())
    save(out / "ambient_day.wav", ambient_wind(6.0))


if __name__ == "__main__":
    main()
