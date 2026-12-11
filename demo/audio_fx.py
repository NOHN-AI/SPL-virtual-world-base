#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""音效播放层（SFX Playback）

资产：demo/assets/sfx/*.wav —— 由阿里云百炼 qwen-audio-3.1-tts-next 生成，
      再经裁静音/限长/归一化/淡入淡出后落盘（见 tools 侧生成脚本）。

设计要点
  - 只做播放，不改仿真状态；mixer 不可用时静默降级，绝不抛异常中断游戏。
  - 同名音效限流（默认 55ms），避免一帧内多次 spawn_fx 叠加成噪音。
  - 与 visual_world 的 spawn_fx 符号表一一对应，一处挂钩覆盖全游戏反馈。

符号映射（对应 virtual_world.spawn_fx 的 txt）
  "+1 ..." 拾取      "-N"/数字 命中      "✧" 挥空
  "✗"/"…" 失败       "$" 交易           "✦"/"❦" 成功
  "♥" 好感           "❂" 炼化升阶       "!" 违规
"""
import os

import pygame

SOUND_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                        "Enlil Continent", "assets-py", "sfx")

NAMES = ("swing", "hit", "pickup", "error", "coin",
         "success", "charm", "levelup", "click", "footstep")

_sounds = {}
_enabled = True
_master = 0.7
_last = {}
_ready = False

# spawn_fx 文本 -> 音效名
_SYMBOL_MAP = {
    "✧": "swing",
    "✗": "error",
    "$": "coin",
    "✦": "success",
    "❦": "success",
    "♥": "charm",
    "❂": "levelup",
    "!": "error",
    "…": "error",
    "?": "click",
    "+": "pickup",
}

# 感知响度分层：所有 wav 都已归一化到同一峰值(-1 dBFS)，
# 但等峰值≠等响度——短促音与高频重复音在同等峰值下会更"扎"，
# 长音则容易盖住环境。这里按用途给基准增益，避免玩家手动调音量。
_BASE_GAIN = {
    "hit": 1.00,       # 核心战斗反馈，最响
    "pickup": 0.95,
    "swing": 0.85,
    "levelup": 0.85,
    "success": 0.80,
    "coin": 0.70,      # 交易频繁，压低
    "charm": 0.60,     # 好感提示要柔
    "error": 0.55,     # 失败/警告压低，避免刺耳
    "click": 0.45,     # UI 点击不该抢戏
    "footstep": 0.28,  # 移动中持续触发，最轻
}

# 独立限流（ms）：高频重复音拉长间隔，避免连击成噪声
_THROTTLE = {
    "footstep": 200,
    "click": 90,
    "swing": 60,
    "hit": 45,
}
_THROTTLE_DEFAULT = 55


def init(enabled=True, volume=0.7):
    """加载全部音效。返回是否成功装载了至少一个。"""
    global _enabled, _master, _ready
    _enabled = bool(enabled)
    _master = max(0.0, min(1.0, float(volume)))
    if not pygame.get_init():
        return False
    try:
        if pygame.mixer.get_init() is None:
            pygame.mixer.init(frequency=44100, size=-16, channels=2, buffer=512)
        pygame.mixer.set_num_channels(16)
    except Exception:
        return False

    for n in NAMES:
        p = os.path.join(SOUND_DIR, n + ".wav")
        if not os.path.exists(p):
            continue
        try:
            s = pygame.mixer.Sound(p)
            s.set_volume(_master)
            _sounds[n] = s
        except Exception:
            continue
    _ready = bool(_sounds)
    return _ready


def is_ready():
    return _ready


def play(name, vol=None, throttle_ms=None):
    if not (_ready and _enabled):
        return
    now = pygame.time.get_ticks()
    if throttle_ms is None:
        throttle_ms = _THROTTLE.get(name, _THROTTLE_DEFAULT)
    if now - _last.get(name, -99999) < throttle_ms:
        return
    _last[name] = now
    s = _sounds.get(name)
    if s is None:
        return
    if vol is None:
        vol = _BASE_GAIN.get(name, 1.0)
    try:
        s.set_volume(max(0.0, min(1.0, _master * float(vol))))
        s.play()
    except Exception:
        pass


def play_for_text(txt):
    """按 spawn_fx 的浮字内容派发音效。"""
    if not txt:
        return
    t = str(txt).strip()
    if not t:
        return
    # 伤害 / 拾取：以 +/- 开头或纯数字
    if t[0] in "+-":
        play("pickup" if t[0] == "+" else "hit")
        return
    if t.isdigit():
        play("hit")
        return
    name = _SYMBOL_MAP.get(t[0])
    if name:
        # 增益由 _BASE_GAIN 统一管理（error 已是 0.55），此处不再重复压低
        play(name)


def toggle():
    """静音开关，返回切换后的状态。"""
    global _enabled
    _enabled = not _enabled
    if not _enabled:
        try:
            pygame.mixer.stop()
        except Exception:
            pass
    return _enabled


def enabled():
    return _enabled and _ready


def set_volume(v):
    global _master
    _master = max(0.0, min(1.0, float(v)))
    for s in _sounds.values():
        try:
            s.set_volume(_master)
        except Exception:
            pass


def loaded_names():
    return sorted(_sounds.keys())
