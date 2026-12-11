"""把连续帧合成 GIF，并抽 4 帧拼成一张对比条方便核对动作。"""
import sys
from pathlib import Path

from PIL import Image

SRC = Path(sys.argv[1])
OUT_GIF = Path(sys.argv[2])
OUT_STRIP = Path(sys.argv[3])

files = sorted(SRC.glob("frame_*.png"))
if not files:
    raise SystemExit("没有找到帧")

frames = [Image.open(f).convert("RGB").resize((640, 360), Image.LANCZOS) for f in files]
frames[0].save(
    OUT_GIF,
    save_all=True,
    append_images=frames[1:],
    duration=50,
    loop=0,
    optimize=True,
)
print(f"gif {OUT_GIF} frames={len(frames)} size={OUT_GIF.stat().st_size // 1024}KB")

# 抽 4 帧横向拼接，用于静态核对迈腿
picks = [frames[i] for i in (5, 15, 25, 35) if i < len(frames)]
strip = Image.new("RGB", (640 * len(picks), 360), (0, 0, 0))
for i, im in enumerate(picks):
    strip.paste(im, (640 * i, 0))
strip.save(OUT_STRIP)
print(f"strip {OUT_STRIP} picks={len(picks)}")
