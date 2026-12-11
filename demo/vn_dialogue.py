#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""立绘叙事对话层（Visual Novel Dialogue）— A 阶段切片 1

定位
    纯渲染层模块，不触碰仿真逻辑（demo/virtual_world.py 的世界 tick / 经济 / 战斗）。
    把「头顶像素气泡 + 数字菜单」的交互，升级为日式 RPG 的立绘对话场景：
    全屏暗场 + 高清立绘 + 逐字台词 + 底部对话窗。

素材来源（一一对应，非新生成）
    character-art/output/ 下的 9 张 1248×1872 风格B 立绘
    ↔ demo 的 CHAR_KEYS：iris/geat/marduk/elfia/filia/abraham/mingil/edric/ayas

两种用法
    1) 独立预览：   python demo/vn_dialogue.py
    2) 被主程序调用：import vn_dialogue; vn_dialogue.play(screen, scene_index)
    3) 无头出图（验证渲染，不弹窗）：
       python demo/vn_dialogue.py --shot out.png --scene 0 --at 2.4

按键
    SPACE / ENTER / 鼠标左键   推进（未打完则立即全显）
    ESC   退出本场景        F11  全屏        S  截图
    A / D  上一场景 / 下一场景（预览用）
"""
import math
import os
import sys

import pygame

# ---------------------------------------------------------------- 路径与常量

_HERE = os.path.dirname(os.path.abspath(__file__))
REPO_ROOT = os.path.dirname(_HERE)
_ART_DIR = os.path.join(REPO_ROOT, "Enlil Continent", "art", "output")

# 角色 key -> (显示名, 称号, 立绘文件名)
CAST = {
    "iris":    ("伊莉丝",  "神之帝女",   "01_伊莉丝_帝宫_白披风_无水印.png"),
    "geat":    ("盖特",    "剑皇公",     "02_盖特_风格B_殿堂_无水印.png"),
    "marduk":  ("马尔杜克", "神耀大帝",   "03_马尔杜克_风格B_无水印.png"),
    "elfia":   ("艾尔菲亚", "大贤者",     "04_艾尔菲亚_风格B_无水印.png"),
    "filia":   ("菲莉亚",  "第一任侦查科长", "05_菲莉亚_风格B_无水印.png"),
    "abraham": ("亚伯拉罕", "帝国荣誉骑士", "06_亚伯拉罕_风格B_无水印.png"),
    "mingil":  ("塔·明伊尔", "大贤者",    "07_塔_明伊尔_西式版_无水印.png"),
    "edric":   ("艾德里克", "治愈师",     "08_艾德里克_风格B_无水印.png"),
    "ayas":    ("阿亚斯",  "枢机主教",   "09_阿亚斯_风格B_无水印.png"),
}

# 玩家没有立绘，side="none" 时只出对话窗
YOU = ("你", "", None)

INK = (7, 8, 13)          # 暗场底色
GOLD = (198, 166, 98)     # 金线
GOLD_DIM = (120, 100, 62)
TEXT = (232, 232, 238)
TEXT_DIM = (150, 152, 168)

CPS = 26.0                # 每秒出字数
FADE_IN = 0.35            # 立绘淡入秒数
BREATH_AMP = 3.0          # 立绘呼吸位移（像素）
BREATH_HZ = 0.28


# ---------------------------------------------------------------- 场景数据
# 每行: (角色 key 或 "you", 站位 "left"/"right"/"none", 台词)

SCENES = [
    {
        "title": "阿尔法帝国 · 神耀大殿",
        "subtitle": "纪元 3213 年 · 第三夜",
        "lines": [
            ("marduk", "right", "你终于来了。"),
            ("marduk", "right", "三千二百年，朕签过十七万道诏书，没有一道，是写给一个无名者的。"),
            ("you", "none", "……"),
            ("marduk", "right", "抬起头。朕不看跪着的人。"),
            ("you", "none", "陛下召我来，是为了什么？"),
            ("marduk", "right", "恩利尔王冠昨夜响了一声。"),
            ("marduk", "right", "它上一次响，是开国大典那天——朕拒绝教皇加冕的那天。"),
            ("marduk", "right", "它不选血统，不选功勋。朕只想知道，它为什么选你。"),
        ],
    },
    {
        "title": "白塔 · 封印之间",
        "subtitle": "帝国历 · 第一千二百年",
        "lines": [
            ("iris", "left", "别跪。"),
            ("iris", "left", "我不是你的神。"),
            ("iris", "left", "……至少，现在不是。"),
            ("you", "none", "封印？"),
            ("iris", "left", "一千二百年。他们把我的神格锁进这座塔，然后叫我「帝女」。"),
            ("iris", "left", "你身上有火的味道。"),
            ("iris", "left", "九幽凛冰，认得它。"),
        ],
    },
    {
        "title": "天神教 · 白夜回廊",
        "subtitle": "清洗令颁布后的第七日",
        "lines": [
            ("ayas", "right", "慈悲不是宽恕。"),
            ("ayas", "right", "慈悲是把该做的事做完，然后独自承担。"),
            ("ayas", "right", "枢机主教这个位置，我坐了八百年。你知道最难的是什么吗？"),
            ("you", "none", "是什么？"),
            ("ayas", "right", "看着你爱的人走向你明知会毁掉他的路，而你只能递给他一盏灯。"),
            ("ayas", "right", "现在，轮到你了。"),
        ],
    },
]


# ---------------------------------------------------------------- 字体与绘制工具

_FONT_CACHE = {}


def load_font(size, bold=False):
    key = (size, bold)
    if key in _FONT_CACHE:
        return _FONT_CACHE[key]
    cands = (
        [r"C:\Windows\Fonts\msyhbd.ttc", r"C:\Windows\Fonts\msyh.ttc"]
        if bold
        else [r"C:\Windows\Fonts\msyh.ttc", r"C:\Windows\Fonts\msyhbd.ttc"]
    )
    font = None
    for p in cands:
        if os.path.exists(p):
            try:
                font = pygame.font.Font(p, size)
                break
            except Exception:
                font = None
    if font is None:
        font = pygame.font.SysFont("microsoftyahei,simhei,arial", size, bold=bold)
    _FONT_CACHE[key] = font
    return font


def wrap_cjk(text, font, max_w):
    """按像素宽断行；中文逐字断，英文按空格尽量不切断单词。"""
    lines, cur = [], ""
    for ch in text:
        if ch == "\n":
            lines.append(cur)
            cur = ""
            continue
        if font.size(cur + ch)[0] > max_w and cur:
            lines.append(cur)
            cur = ch
        else:
            cur += ch
    if cur:
        lines.append(cur)
    return lines


def make_backdrop(size):
    """垂直渐变暗场 + 四角暗角，一次性生成后缓存。"""
    w, h = size
    surf = pygame.Surface(size).convert()
    for y in range(h):
        t = y / max(1, h - 1)
        r = int(INK[0] + 6 * (1 - t))
        g = int(INK[1] + 7 * (1 - t))
        b = int(INK[2] + 13 * (1 - t))
        pygame.draw.line(surf, (r, g, b), (0, y), (w, y))
    vign = pygame.Surface(size, pygame.SRCALPHA)
    steps = 26
    for i in range(steps):
        a = int(46 * (1 - i / steps) ** 1.6)
        inset = int(min(w, h) * 0.006 * i)
        pygame.draw.rect(vign, (0, 0, 0, a),
                         (inset, inset, w - inset * 2, h - inset * 2), 8)
    surf.blit(vign, (0, 0))
    return surf


def _feather(pygame_img, edge_ratio=0.15, blur_ratio=0.055):
    """给立绘加左右/顶部柔边，消除矩形硬切。失败时原样返回。"""
    try:
        from PIL import Image, ImageDraw, ImageFilter
    except Exception:
        return pygame_img
    w, h = pygame_img.get_size()
    buf = pygame.image.tostring(pygame_img, "RGBA")
    pim = Image.frombytes("RGBA", (w, h), buf)
    mask = Image.new("L", (w, h), 0)
    d = ImageDraw.Draw(mask)
    e = int(w * edge_ratio)
    top = int(h * 0.10)
    d.rectangle([e, top, w - e, h], fill=255)
    mask = mask.filter(ImageFilter.GaussianBlur(max(2, int(w * blur_ratio))))
    pim.putalpha(mask)
    return pygame.image.frombuffer(pim.tobytes(), (w, h), "RGBA").convert_alpha()


_FOOT_GRAD_CACHE = {}


def _foot_gradient(size):
    """立绘底部→暗场的垂直渐变，让脚部融入地面而非被对话框硬切。"""
    if size in _FOOT_GRAD_CACHE:
        return _FOOT_GRAD_CACHE[size]
    w, h = size
    surf = pygame.Surface((w, h), pygame.SRCALPHA)
    for y in range(h):
        a = int(235 * (y / float(h - 1)) ** 1.7)
        pygame.draw.line(surf, (INK[0], INK[1], INK[2], a), (0, y), (w, y))
    _FOOT_GRAD_CACHE[size] = surf
    return surf


class Portrait(object):
    """一张已缩放、已柔化的立绘 + 淡入状态。"""

    def __init__(self, path, target_h):
        raw = pygame.image.load(path).convert()
        w, h = raw.get_size()
        nw = max(1, int(round(w * target_h / float(h))))
        scaled = pygame.transform.smoothscale(raw, (nw, int(target_h)))
        self.img = _feather(scaled)
        self.w, self.h = self.img.get_size()
        self.alpha = 0.0

    def step(self, dt):
        if self.alpha < 1.0:
            self.alpha = min(1.0, self.alpha + dt / FADE_IN)

    def blit_to(self, screen, anchor, bottom_y, t, dim=0):
        """anchor: 'left' 贴左缘 / 'right' 贴右缘；留 1.5% 边距。"""
        bob = math.sin(t * math.tau * BREATH_HZ) * BREATH_AMP
        margin = int(screen.get_width() * 0.015)
        if anchor == "left":
            x = margin - int(self.w * 0.06)
        else:
            x = screen.get_width() - self.w - margin + int(self.w * 0.06)
        y = int(bottom_y - self.h + bob)
        img = self.img
        if self.alpha < 1.0 or dim:
            img = img.copy()
            if self.alpha < 1.0:
                img.set_alpha(int(255 * self.alpha))
        screen.blit(img, (x, y))
        if dim:
            shade = pygame.Surface((self.w, self.h), pygame.SRCALPHA)
            shade.fill((0, 0, 0, dim))
            screen.blit(shade, (x, y))
        # 底部融入
        gh = int(self.h * 0.26)
        screen.blit(_foot_gradient((self.w, gh)), (x, y + self.h - gh))
        return pygame.Rect(x, y, self.w, self.h)


# ---------------------------------------------------------------- 播放器

class DialoguePlayer(object):
    def __init__(self, screen, scene_index=0):
        self.screen = screen
        self.scenes = SCENES
        self.si = max(0, min(len(self.scenes) - 1, int(scene_index)))
        self.li = 0
        self.t = 0.0
        self.shown = 0.0
        self.done = False
        self._portraits = {}
        self._bg_cache = {}
        self._title_a = 0.0
        self.load_scene(self.si)

    # -- 场景切换
    def load_scene(self, idx):
        self.si = idx % len(self.scenes)
        self.li = 0
        self.t = 0.0
        self.shown = 0.0
        self._title_a = 0.0
        self._portraits.clear()
        self._ensure_portrait(self.scenes[self.si]["lines"][0][0])

    def scene(self):
        return self.scenes[self.si]

    def line(self):
        return self.scene()["lines"][self.li]

    def _ensure_portrait(self, key):
        if key in ("you", None) or key in self._portraits:
            return
        info = CAST.get(key)
        if not info:
            return
        path = os.path.join(_ART_DIR, info[2])
        if not os.path.exists(path):
            return
        h = self.screen.get_height() * 0.97
        self._portraits[key] = Portrait(path, h)

    # -- 推进
    def advance(self):
        text = self.line()[2]
        n = len(text)
        if self.shown < n:            # 未打完 → 立即全显
            self.shown = float(n)
            return
        if self.li + 1 < len(self.scene()["lines"]):
            self.li += 1
            self.shown = 0.0
            self._ensure_portrait(self.line()[0])
        else:
            nxt = self.si + 1
            if nxt < len(self.scenes):
                self.load_scene(nxt)
            else:
                self.done = True

    def update(self, dt):
        self.t += dt
        self._title_a = min(1.0, self._title_a + dt / 0.8)
        self.shown = min(float(len(self.line()[2])), self.shown + CPS * dt)
        for p in self._portraits.values():
            p.step(dt)

    # -- 绘制
    def _backdrop(self):
        size = self.screen.get_size()
        if size not in self._bg_cache:
            self._bg_cache[size] = make_backdrop(size)
        return self._bg_cache[size]

    def _ambient(self):
        """用当前说话人的立绘生成一层模糊氛围底，填掉空白侧，避免画面半边纯黑。"""
        size = self.screen.get_size()
        key = ("amb", self.line()[0], size)
        if key in self._bg_cache:
            return self._bg_cache[key]
        info = CAST.get(self.line()[0])
        src = os.path.join(_ART_DIR, info[2]) if info else None
        surf = None
        if src and os.path.exists(src):
            try:
                from PIL import Image, ImageFilter
                raw = pygame.image.load(src).convert()
                w, h = raw.get_size()
                sw, sh = size
                scale = max(sw / float(w), sh / float(h))
                nw, nh = int(w * scale), int(h * scale)
                big = pygame.transform.smoothscale(raw, (nw, nh))
                pim = Image.frombytes("RGBA", (nw, nh), pygame.image.tostring(big, "RGBA"))
                pim = pim.filter(ImageFilter.GaussianBlur(max(8, int(min(nw, nh) * 0.035))))
                pim = pim.convert("RGB")
                surf = pygame.image.frombuffer(pim.tobytes(), (nw, nh), "RGB").convert()
                surf = surf.subsurface(((nw - sw) // 2, (nh - sh) // 2, sw, sh)).copy()
            except Exception:
                surf = None
        self._bg_cache[key] = surf
        return surf

    def _draw_title(self):
        sc = self.scene()
        f1 = load_font(max(20, int(self.screen.get_height() * 0.026)), bold=True)
        f2 = load_font(max(14, int(self.screen.get_height() * 0.016)))
        a = self._title_a * (1.0 if self.t < 3.2 else max(0.0, 1.0 - (self.t - 3.2) / 1.2))
        if a <= 0.01:
            return
        t1 = f1.render(sc["title"], True, GOLD)
        t2 = f2.render(sc.get("subtitle", ""), True, TEXT_DIM)
        W = self.screen.get_width()
        # 标题避开立绘：角色在左→标题靠右；角色在右→标题靠左
        if self.line()[1] == "left":
            x = W - int(W * 0.06) - max(t1.get_width(), t2.get_width())
        else:
            x = int(W * 0.06)
        top = int(self.screen.get_height() * 0.085)
        for surf, dy in ((t1, 0), (t2, t1.get_height() + 6)):
            surf = surf.copy()
            surf.set_alpha(int(255 * a))
            self.screen.blit(surf, (x, top + dy))
        # 标题旁的短金线
        lw = int(120 * a)
        ly = top + t1.get_height() + t2.get_height() + 14
        if self.line()[1] == "left":
            pygame.draw.line(self.screen, GOLD_DIM, (x + max(t1.get_width(), t2.get_width()) - lw, ly),
                             (x + max(t1.get_width(), t2.get_width()), ly))
        else:
            pygame.draw.line(self.screen, GOLD_DIM, (x, ly), (x + lw, ly))

    def _draw_portraits(self):
        W, H = self.screen.get_size()
        want = self.line()[0]
        side = self.line()[1]
        bottom = int(H * 1.005)
        for key, p in self._portraits.items():
            if key == want:
                p.blit_to(self.screen, side, bottom, self.t, dim=0)
            else:
                other = "right" if side == "left" else "left"
                p.blit_to(self.screen, other, bottom, self.t, dim=120)

    def _dialog_box(self):
        W, H = self.screen.get_size()
        bw = int(W * 0.74)
        bh = int(H * 0.245)
        bx = (W - bw) // 2
        by = H - bh - int(H * 0.055)
        box = pygame.Surface((bw, bh), pygame.SRCALPHA)
        box.fill((10, 12, 20, 208))
        self.screen.blit(box, (bx, by))
        pygame.draw.rect(self.screen, GOLD_DIM, (bx, by, bw, bh), 1)
        # 内描边
        pygame.draw.rect(self.screen, (58, 52, 40), (bx + 4, by + 4, bw - 8, bh - 8), 1)
        return bx, by, bw, bh

    def _name_plate(self, bx, by):
        key = self.line()[0]
        if key == "you":
            name, title = YOU[0], YOU[1]
        else:
            info = CAST.get(key)
            if not info:
                return
            name, title = info[0], info[1]
        fn = load_font(max(16, int(self.screen.get_height() * 0.022)), bold=True)
        ft = load_font(max(12, int(self.screen.get_height() * 0.0145)))
        nsurf = fn.render(name, True, GOLD)
        tsurf = ft.render(title, True, TEXT_DIM) if title else None
        pw = max(nsurf.get_width(), tsurf.get_width() if tsurf else 0) + 46
        ph = nsurf.get_height() + (tsurf.get_height() + 4 if tsurf else 0) + 18
        px = bx + 18
        py = by - ph + 12
        plate = pygame.Surface((pw, ph), pygame.SRCALPHA)
        plate.fill((14, 16, 26, 232))
        self.screen.blit(plate, (px, py))
        pygame.draw.rect(self.screen, GOLD, (px, py, pw, ph), 1)
        self.screen.blit(nsurf, (px + 22, py + 8))
        if tsurf:
            self.screen.blit(tsurf, (px + 22, py + 8 + nsurf.get_height() + 4))

    def _body_text(self, bx, by, bw, bh):
        fs = load_font(max(17, int(self.screen.get_height() * 0.0245)))
        pad_x = int(bw * 0.045)
        max_w = bw - pad_x * 2
        full = self.line()[2]
        lh = int(fs.get_height() * 1.62)
        # 用完整文本的行数定位基线，避免打字过程中文字上下跳动
        full_lines = wrap_cjk(full, fs, max_w)
        total_h = len(full_lines) * lh
        y0 = by + max(int(bh * 0.16), (bh - total_h) // 2)
        vis_lines = wrap_cjk(full[: int(self.shown)], fs, max_w)
        y = y0
        for ln in vis_lines:
            if y + lh > by + bh - 6:
                break
            self.screen.blit(fs.render(ln, True, TEXT), (bx + pad_x, y))
            y += lh
        # 打完后的继续提示
        if int(self.shown) >= len(full):
            tick = pygame.time.get_ticks() / 1000.0
            a = int(120 + 110 * (0.5 + 0.5 * math.sin(tick * 3.4)))
            tri = pygame.Surface((18, 12), pygame.SRCALPHA)
            pygame.draw.polygon(tri, (GOLD[0], GOLD[1], GOLD[2], a),
                                [(0, 0), (18, 0), (9, 11)])
            self.screen.blit(tri, (bx + bw - int(bw * 0.05), by + bh - 22))

    def draw(self):
        self.screen.blit(self._backdrop(), (0, 0))
        amb = self._ambient()
        if amb is not None:
            amb.set_alpha(58)          # 只作氛围底，不抢主体
            self.screen.blit(amb, (0, 0))
        self._draw_portraits()
        bx, by, bw, bh = self._dialog_box()
        self._name_plate(bx, by)
        self._body_text(bx, by, bw, bh)
        self._draw_title()


# ---------------------------------------------------------------- 入口

def play(screen, scene_index=0, allow_quit=True):
    """在主程序里阻塞播放一个场景，返回后由调用方接管显示。

    screen 需已是目标分辨率的显示面；本函数不调用 pygame.display.set_mode。
    """
    player = DialoguePlayer(screen, scene_index)
    clock = pygame.time.Clock()
    while True:
        dt = min(0.05, clock.tick(60) / 1000.0)
        for ev in pygame.event.get():
            if ev.type == pygame.QUIT:
                pygame.event.post(ev)   # 交还主循环，不让本层吞掉退出事件
                return "quit"
            if ev.type == pygame.KEYDOWN:
                if ev.key == pygame.K_ESCAPE:
                    return "esc"
                if ev.key in (pygame.K_SPACE, pygame.K_RETURN, pygame.K_KP_ENTER):
                    player.advance()
            elif ev.type == pygame.MOUSEBUTTONDOWN and ev.button == 1:
                player.advance()
        player.update(dt)
        player.draw()
        pygame.display.flip()
        if player.done:
            return "done"


def _standalone(argv):
    shot = None
    scene = 0
    at = 2.4
    if "--shot" in argv:
        shot = argv[argv.index("--shot") + 1]
    if "--scene" in argv:
        scene = int(argv[argv.index("--scene") + 1])
    if "--at" in argv:
        at = float(argv[argv.index("--at") + 1])

    if shot:
        os.environ.setdefault("SDL_VIDEODRIVER", "dummy")

    pygame.init()
    pygame.display.set_caption("恩利尔大陆 · 立绘叙事层")
    screen = pygame.display.set_mode((1600, 900), pygame.RESIZABLE)

    if shot:
        player = DialoguePlayer(screen, scene)
        steps = max(1, int(at / (1 / 60.0)))
        for _ in range(steps):
            player.update(1 / 60.0)
        player.draw()
        pygame.image.save(screen, shot)
        print("saved:", shot)
        pygame.quit()
        return 0

    clock = pygame.time.Clock()
    player = DialoguePlayer(screen, scene)
    fullscreen = False
    while True:
        dt = min(0.05, clock.tick(60) / 1000.0)
        for ev in pygame.event.get():
            if ev.type == pygame.QUIT:
                pygame.quit()
                return 0
            if ev.type == pygame.KEYDOWN:
                if ev.key == pygame.K_ESCAPE:
                    pygame.quit()
                    return 0
                if ev.key == pygame.K_F11:
                    fullscreen = not fullscreen
                    flags = pygame.FULLSCREEN if fullscreen else pygame.RESIZABLE
                    screen = pygame.display.set_mode((1600, 900), flags)
                    player.screen = screen
                    continue
                if ev.key == pygame.K_s:
                    name = "vn_shot_%d.png" % int(pygame.time.get_ticks())
                    pygame.image.save(screen, os.path.join(_HERE, name))
                    print("saved:", name)
                    continue
                if ev.key in (pygame.K_SPACE, pygame.K_RETURN, pygame.K_KP_ENTER):
                    player.advance()
                elif ev.key == pygame.K_d:
                    player.load_scene(player.si + 1)
                elif ev.key == pygame.K_a:
                    player.load_scene(player.si - 1)
            elif ev.type == pygame.MOUSEBUTTONDOWN and ev.button == 1:
                player.advance()
        player.update(dt)
        player.draw()
        pygame.display.flip()
        if player.done:
            player.done = False
            player.load_scene(0)


if __name__ == "__main__":
    sys.exit(_standalone(sys.argv[1:]))
