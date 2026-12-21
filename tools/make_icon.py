#!/usr/bin/env python3
"""IPCCLock 图标生成器：1024x1024，无透明、无圆角（iOS 会自己切圆角）。"""
from PIL import Image, ImageDraw, ImageFilter

S = 4                      # 超采样
N = 1024 * S
OUT = "IPCCLock/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"


def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))


def background():
    top = (8, 24, 78)
    bottom = (26, 118, 255)
    g = Image.new("RGB", (64, 64))
    px = g.load()
    for y in range(64):
        for x in range(64):
            t = y / 63.0
            c = lerp(top, bottom, t)
            # 左上角提亮一点，做出斜向光感
            c2 = lerp(c, (54, 150, 255), max(0.0, 0.35 - 0.6 * ((x + y) / 126.0)))
            px[x, y] = c2
    return g.resize((N, N), Image.BICUBIC).convert("RGBA")


def main():
    img = background()
    layer = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)

    def sc(*vals):
        return tuple(int(v * S) for v in vals)

    # 背景光晕
    glow = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse(sc(210, 180, 814, 900), fill=(120, 200, 255, 70))
    glow = glow.filter(ImageFilter.GaussianBlur(120 * S))
    img = Image.alpha_composite(img, glow)

    # 三道信号弧（从锁后面往上散开）
    for i, (r, alpha) in enumerate([(430, 150), (350, 200), (270, 245)]):
        bbox = sc(512 - r, 470 - r, 512 + r, 470 + r)
        d.arc(bbox, 200, 340, fill=(255, 255, 255, alpha), width=26 * S)

    # 锁梁
    ring_cy = 470
    ring_r = 118
    thick = 42
    d.arc(sc(512 - ring_r, ring_cy - ring_r, 512 + ring_r, ring_cy + ring_r),
          180, 360, fill=(255, 255, 255, 255), width=thick * S)
    legx = 512 - (ring_r - thick // 2)
    for x in (legx, 1024 - legx):
        d.rectangle(sc(x - thick // 2, ring_cy - 2, x + thick // 2, 545),
                    fill=(255, 255, 255, 255))

    # 锁体
    shadow = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    sd.rounded_rectangle(sc(322, 545, 702, 815), radius=72 * S, fill=(6, 20, 62, 170))
    shadow = shadow.filter(ImageFilter.GaussianBlur(26 * S))
    img = Image.alpha_composite(img, shadow)
    d = ImageDraw.Draw(layer)

    d.rounded_rectangle(sc(332, 530, 692, 800), radius=70 * S, fill=(255, 255, 255, 255))

    # 钥匙孔
    d.ellipse(sc(512 - 38, 612 - 38, 512 + 38, 612 + 38), fill=(13, 52, 138, 255))
    d.rounded_rectangle(sc(497, 640, 527, 722), radius=14 * S, fill=(13, 52, 138, 255))

    img = Image.alpha_composite(img, layer)
    out = img.convert("RGB").resize((1024, 1024), Image.LANCZOS)
    import os
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    out.save(OUT, "PNG")
    print("wrote", OUT, out.size, out.mode)


if __name__ == "__main__":
    main()
