#!/usr/bin/env python3
"""
Aegis 标志资产合成。

设计意图：mark_spec.py 只输出矢量与测试图，不产出「真实尺寸的应用图标」和
「编辑版品牌图」。本脚本用与 mark.json 完全一致的几何参数（0-100 画布）在
高倍超采样下重绘，保证与 SVG 三版逐像素同源，不引入任何额外形状。

几何（与 brand/mark.json 一一对应）：
  主弧  arc  cx50 cy50 r32  start 102  end 378  线宽 11  平头
  残段  arc  cx50 cy50 r32  start  40  end  78  线宽 11  平头
"""
import json
import math
import os
from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "dist")

# ---- 色板（brand-brief.md 第 4 节） ----
PRIMARY = (0x14, 0x6C, 0x94)      # #146C94
STRUCTURAL = (0x0E, 0x1F, 0x2B)   # #0E1F2B
ACCENT = (0x48, 0xD2, 0xBE)       # #48D2BE
PANEL = (0xF3, 0xF0, 0xE8)        # #F3F0E8
PAGE = (0xF4, 0xF6, 0xF8)         # 应用 page_background

GEORGIA = "/System/Library/Fonts/Supplemental/Georgia.ttf"

# ---- 几何从 mark.json 读取，保证图标与 SVG 三版严格同源 ----
with open(os.path.join(HERE, "mark.json"), encoding="utf-8") as _f:
    _CFG = json.load(_f)
ARCS = [m for m in _CFG["motif"] if m["type"] == "arc"]
R = ARCS[0]["rx"]
W = ARCS[0]["width"]
CANVAS = _CFG["canvas"]


def _arc_points(cx, cy, r, a0, a1, step=0.5):
    """角度 0=3点方向，顺时针递增（屏幕坐标 y 向下），与 SVG arc 一致。

    支持 a1 < a0（反向采样）——内弧必须反向走，否则接不出环带而会填成实心盘。
    """
    n = max(2, int(abs(a1 - a0) / step))
    pts = []
    for i in range(n + 1):
        a = a0 + (a1 - a0) * i / n
        rad = math.radians(a)
        pts.append((cx + r * math.cos(rad), cy + r * math.sin(rad)))
    return pts


def draw_segment(draw, cx, cy, r, w, a0, a1, color):
    """环形弧段：外弧正向 + 内弧反向，构成闭合 polygon（平头切口）。"""
    ro, ri = r + w / 2.0, r - w / 2.0
    poly = _arc_points(cx, cy, ro, a0, a1) + _arc_points(cx, cy, ri, a1, a0)
    draw.polygon(poly, fill=color)


def draw_motif(draw, ox, oy, size, color):
    """在 (ox,oy) 处绘制边长为 size 的母题方框。"""
    k = size / float(CANVAS)
    cx = ox + (CANVAS / 2.0) * k
    cy = oy + (CANVAS / 2.0) * k
    for a in ARCS:
        a0, a1 = a["start"], a["end"]
        if a1 < a0:          # 跨 0°，与 SVG large-arc 的处理保持一致
            a1 += 360
        draw_segment(draw, cx, cy, a["rx"] * k, a["width"] * k, a0, a1, color)


def supersample(size, painter, factor=4):
    """以 factor 倍画布绘制后缩小，得到抗锯齿结果。"""
    big = Image.new("RGBA", (size * factor, size * factor), (0, 0, 0, 0))
    painter(ImageDraw.Draw(big), big.size, factor)
    return big.resize((size, size), Image.LANCZOS)


def make_icon(size, bg=PRIMARY, fg=PANEL, radius_ratio=0.20, motif_ratio=0.62):
    """应用图标：圆角底 + 母题。系统会再裁一次圆角，这里留足贴合感。"""
    def paint(d, sz, f):
        s = sz[0]
        d.rounded_rectangle([0, 0, s - 1, s - 1],
                            radius=int(s * radius_ratio), fill=bg + (255,))
        m = s * motif_ratio
        draw_motif(d, (s - m) / 2.0, (s - m) / 2.0, m, fg + (255,))
    return supersample(size, paint, 3)


def make_editorial(path, old_icon):
    """编辑作品 1024x1536：上半忠实保留旧图标，下半象牙面板承载抽象母题。"""
    Wd, Ht = 1024, 1536
    f = 1
    img = Image.new("RGB", (Wd, Ht), (255, 255, 255))
    d = ImageDraw.Draw(img)

    # 上区：旧图标等比放大至满宽，上下各裁一点（技能允许「必要裁切」）
    top_h = 900
    old = Image.open(old_icon).convert("RGB")
    box = Wd
    old = old.resize((box, box), Image.LANCZOS)
    img.paste(old, (0, (top_h - box) // 2))

    # 下区：象牙面板
    d.rectangle([0, top_h, Wd, Ht], fill=PANEL)

    # 母题：面板宽 36%，水平居中，垂直略偏上
    m = int(Wd * 0.36)
    mx = (Wd - m) // 2
    my = top_h + 72
    draw_motif(d, mx, my, m, PRIMARY)

    # 署名：衬线英文，深色结构色（非纯黑）
    font = ImageFont.truetype(GEORGIA, 62)
    text = "Aegis"
    tw = d.textlength(text, font=font)
    d.text(((Wd - tw) / 2, top_h + 72 + m + 78), text, font=font, fill=STRUCTURAL)

    img.save(path, "PNG")
    return path


def make_compare(path, old_icon, new_icon):
    """新旧并排对比，用于评审。"""
    Wd, Ht = 1200, 760
    img = Image.new("RGB", (Wd, Ht), (255, 255, 255))
    d = ImageDraw.Draw(img)
    f_lab = ImageFont.truetype(GEORGIA, 34)
    f_note = ImageFont.truetype(GEORGIA, 26)

    box = 380
    old = Image.open(old_icon).convert("RGB").resize((box, box), Image.LANCZOS)
    new = Image.open(new_icon).convert("RGBA").resize((box, box), Image.LANCZOS)

    y = 150
    img.paste(old, (150, y))
    img.paste(new, (670, y), new)

    d.text((150, 90), "Before", font=f_lab, fill=(0x5B, 0x66, 0x78))
    d.text((670, 90), "After", font=f_lab, fill=PRIMARY)
    d.text((150, y + box + 40), "gradient + shield + check", font=f_note,
           fill=(0x5B, 0x66, 0x78))
    d.text((670, y + box + 40), "flat #146C94, open time ring", font=f_note,
           fill=(0x5B, 0x66, 0x78))

    # 小尺寸对照
    y2 = y + box + 110
    x2 = 670
    for s in (16, 24, 32, 48, 64):
        ic = new.resize((s, s), Image.LANCZOS)
        img.paste(ic, (x2, y2), ic)
        x2 += s + 26
    d.text((150, y2 + 6), "16 / 24 / 32 / 48 / 64 px", font=f_note,
           fill=(0x5B, 0x66, 0x78))

    img.save(path, "PNG")
    return path


def main():
    os.makedirs(OUT, exist_ok=True)
    old_icon = os.path.join(HERE, "..", "AppScope", "resources", "base", "media", "app_icon.png")

    # 主图标：蓝底象牙环
    icon_primary = make_icon(1024)
    icon_primary.save(os.path.join(OUT, "app-icon-1024.png"))
    icon_primary.resize((512, 512), Image.LANCZOS).save(os.path.join(OUT, "app-icon-512.png"))

    # 备选：墨底浅环（深色桌面更亮）
    alt = make_icon(1024, bg=STRUCTURAL, fg=PANEL)
    alt.save(os.path.join(OUT, "app-icon-1024-dark.png"))

    # 备选：浅底蓝环（与界面同底）
    alt2 = make_icon(1024, bg=PAGE, fg=PRIMARY)
    alt2.save(os.path.join(OUT, "app-icon-1024-light.png"))

    make_editorial(os.path.join(OUT, "editorial-1024x1536.png"), old_icon)
    make_compare(os.path.join(OUT, "compare-before-after.png"),
                 old_icon, os.path.join(OUT, "app-icon-1024.png"))

    for n in sorted(os.listdir(OUT)):
        p = os.path.join(OUT, n)
        if n.endswith(".png"):
            with Image.open(p) as im:
                print(f"  {n:34s} {im.size[0]}x{im.size[1]}")


if __name__ == "__main__":
    main()
