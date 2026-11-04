#!/usr/bin/env python3
"""配色互换版：背景 = 象牙 #F3F0E8，环 = 蓝 #146C94（与主版严格互换）。

几何完全复用 make_assets 的 draw_motif，只换两层色，不引入任何新形状。
另外产出一张「主版 / 互换版」并排评审图（含 16-64px 小尺寸对照）。
"""
import os

from PIL import Image, ImageDraw, ImageFont

import make_assets as M

OUT = M.OUT
SWAP_BG = M.PANEL      # #F3F0E8 象牙
SWAP_FG = M.PRIMARY    # #146C94 蓝
SAND = (0xE5, 0xDC, 0xC8)   # #E5DCC8 暖砂：象牙下沉一档，圆角边界在纯白上成立
EDGE = (0xDE, 0xD5, 0xC3)   # #DED5C3 象牙同族描边，仅用于补足圆角边界
EDGE2 = (0xD9, 0xCF, 0xBA)  # #D9CFBA 描边加深、加宽后的真实尺寸版


def make_icon_edge(size, bg=SWAP_BG, fg=SWAP_FG, edge=EDGE,
                   radius_ratio=0.20, motif_ratio=0.62, edge_ratio=0.0015):
    """在象牙底外侧加一圈同族极细描边：不改变「浅底深环」关系，只让圆角可辨。"""
    def paint(d, sz, f):
        s = sz[0]
        rad = int(s * radius_ratio)
        d.rounded_rectangle([0, 0, s - 1, s - 1], radius=rad, fill=bg + (255,))
        d.rounded_rectangle([0, 0, s - 1, s - 1], radius=rad,
                            outline=edge + (255,),
                            width=max(1, int(s * edge_ratio)))
        m = s * motif_ratio
        M.draw_motif(d, (s - m) / 2.0, (s - m) / 2.0, m, fg + (255,))
    return M.supersample(size, paint, 3)


def make_swap_compare(path, primary_icon, swap_icon):
    Wd, Ht = 1200, 700
    img = Image.new("RGB", (Wd, Ht), (255, 255, 255))
    d = ImageDraw.Draw(img)
    f_lab = ImageFont.truetype(M.GEORGIA, 32)
    f_note = ImageFont.truetype(M.GEORGIA, 24)

    box = 340
    y = 150
    a = Image.open(primary_icon).convert("RGBA").resize((box, box), Image.LANCZOS)
    b = Image.open(swap_icon).convert("RGBA").resize((box, box), Image.LANCZOS)
    img.paste(a, (160, y), a)
    img.paste(b, (700, y), b)

    d.text((160, 92), "A  base", font=f_lab, fill=(0x5B, 0x66, 0x78))
    d.text((700, 92), "B  inverted", font=f_lab, fill=M.PRIMARY)
    d.text((160, y + box + 34), "#F3F0E8 ring on #146C94", font=f_note,
           fill=(0x5B, 0x66, 0x78))
    d.text((700, y + box + 34), "#146C94 ring on #F3F0E8", font=f_note,
           fill=(0x5B, 0x66, 0x78))

    # 小尺寸对照：两种配色各一排
    y2 = y + box + 96
    for i, (icon, row_y) in enumerate(((a, y2), (b, y2 + 76))):
        x = 160
        for s in (16, 24, 32, 48, 64):
            ic = icon.resize((s, s), Image.LANCZOS)
            img.paste(ic, (x, row_y), ic)
            x += s + 22
        d.text((700, row_y + 6), "16 / 24 / 32 / 48 / 64 px", font=f_note,
               fill=(0x5B, 0x66, 0x78))

    img.save(path, "PNG")
    return path


def make_swap_compare2(path, a_icon, b_icon, c_icon):
    """三版并排 + 白底商店行 + 深浅壁纸场景。"""
    Wd, Ht = 1240, 900
    img = Image.new("RGB", (Wd, Ht), (255, 255, 255))
    d = ImageDraw.Draw(img)
    f_lab = ImageFont.truetype(M.GEORGIA, 28)
    f_note = ImageFont.truetype(M.GEORGIA, 21)

    box = 250
    y = 120
    cells = [
        (a_icon, "A  strict swap", "#F3F0E8 / #146C94"),
        (b_icon, "B  sand base", "#E5DCC8 / #146C94"),
        (c_icon, "C  base (ref)", "#146C94 / #F3F0E8"),
    ]
    for i, (p, lab, sub) in enumerate(cells):
        x = 90 + i * 390
        ic = Image.open(p).convert("RGBA").resize((box, box), Image.LANCZOS)
        img.paste(ic, (x, y), ic)
        d.text((x, y - 52), lab, font=f_lab, fill=(0x5B, 0x66, 0x78))
        d.text((x, y + box + 16), sub, font=f_note, fill=(0x8A, 0x93, 0x9E))
        # 64 / 32 / 16px
        xx = x
        for s in (64, 32, 16):
            small = ic.resize((s, s), Image.LANCZOS)
            img.paste(small, (xx, y + box + 52), small)
            xx += s + 18

    # 场景行：浅壁纸 / 深壁纸 上各放 96px 图标
    sy = 660
    for i, bgc in enumerate(((0xEE, 0xEC, 0xE6), (0x1A, 0x22, 0x2A))):
        d.rectangle([60, sy + i * 120, Wd - 60, sy + i * 120 + 104], fill=bgc)
        for j, (p, _, _) in enumerate(cells):
            ic = Image.open(p).convert("RGBA").resize((88, 88), Image.LANCZOS)
            img.paste(ic, (100 + j * 390, sy + i * 120 + 8), ic)

    img.save(path, "PNG")
    return path


def make_swap_compare3(path, icons):
    """四版并排：严格互换 / 加描边 / 暖砂 / 原版。"""
    Wd, Ht = 1300, 660
    img = Image.new("RGB", (Wd, Ht), (255, 255, 255))
    d = ImageDraw.Draw(img)
    f_lab = ImageFont.truetype(M.GEORGIA, 24)
    f_note = ImageFont.truetype(M.GEORGIA, 18)

    box = 240
    y = 110
    for i, (p, lab, sub) in enumerate(icons):
        x = 60 + i * 315
        ic = Image.open(p).convert("RGBA").resize((box, box), Image.LANCZOS)
        img.paste(ic, (x, y), ic)
        d.text((x, y - 46), lab, font=f_lab, fill=(0x5B, 0x66, 0x78))
        d.text((x, y + box + 12), sub, font=f_note, fill=(0x8A, 0x93, 0x9E))
    img.save(path, "PNG")
    return path


def main():
    os.makedirs(OUT, exist_ok=True)

    icon = M.make_icon(1024, bg=SWAP_BG, fg=SWAP_FG)
    p1024 = os.path.join(OUT, "app-icon-1024-swap.png")
    icon.save(p1024)
    icon.resize((512, 512), Image.LANCZOS).save(
        os.path.join(OUT, "app-icon-512-swap.png"))

    # 暖砂底版：解决象牙底在纯白上轮廓消失
    sand = M.make_icon(1024, bg=SAND, fg=SWAP_FG)
    psand = os.path.join(OUT, "app-icon-1024-swap-sand.png")
    sand.save(psand)
    sand.resize((512, 512), Image.LANCZOS).save(
        os.path.join(OUT, "app-icon-512-swap-sand.png"))

    # 象牙底 + 同族极细描边：保留严格互换的色值，只补圆角边界
    edge = make_icon_edge(1024)
    pedge = os.path.join(OUT, "app-icon-1024-swap-edge.png")
    edge.save(pedge)
    edge.resize((512, 512), Image.LANCZOS).save(
        os.path.join(OUT, "app-icon-512-swap-edge.png"))

    # A++ 正式版：描边加宽到 72-96px 下仍可感知（仍是一圈细线，不是边框）
    edge2 = make_icon_edge(1024, edge=EDGE2, edge_ratio=0.0035)
    pedge2 = os.path.join(OUT, "app-icon-1024-swap-edge2.png")
    edge2.save(pedge2)
    edge2.resize((512, 512), Image.LANCZOS).save(
        os.path.join(OUT, "app-icon-512-swap-edge2.png"))

    make_swap_compare(os.path.join(OUT, "compare-swap.png"),
                      os.path.join(OUT, "app-icon-1024.png"), p1024)
    make_swap_compare2(os.path.join(OUT, "compare-swap-3up.png"), p1024, psand,
                       os.path.join(OUT, "app-icon-1024.png"))
    make_swap_compare3(os.path.join(OUT, "compare-swap-4up.png"), [
        (p1024, "A  swap", "#F3F0E8 / #146C94"),
        (pedge, "A+ hairline", "+ #DED5C3 edge"),
        (psand, "B  sand", "#E5DCC8 / #146C94"),
        (os.path.join(OUT, "app-icon-1024.png"), "C  base", "#146C94 / #F3F0E8"),
    ])

    for n in ("app-icon-1024-swap.png", "app-icon-512-swap.png",
              "app-icon-1024-swap-sand.png", "app-icon-512-swap-sand.png",
              "app-icon-1024-swap-edge.png", "app-icon-512-swap-edge.png",
              "compare-swap.png", "compare-swap-3up.png", "compare-swap-4up.png"):
        with Image.open(os.path.join(OUT, n)) as im:
            print(f"  {n:34s} {im.size[0]}x{im.size[1]}")


if __name__ == "__main__":
    main()
