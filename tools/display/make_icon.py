"""Draws the box art of Sunshine's "Desktop (extendido)" app (600x800 PNG, like desktop.png)."""
import os
import sys
from PIL import Image, ImageDraw, ImageFont

W, H = 600, 800
SCALE = 4  # draw large, then downsample for smooth edges


def gradient():
    # Diagonal like Sunshine's desktop.png, in blue so both apps are easy to tell apart.
    top, bottom = (10, 32, 74), (33, 110, 190)
    img = Image.new("RGB", (W, H))
    px = img.load()
    for y in range(H):
        for x in range(W):
            t = min(1.0, max(0.0, (x / W) * 0.45 + (y / H) * 0.75 - 0.1))
            px[x, y] = tuple(round(a + (b - a) * t) for a, b in zip(top, bottom))
    return img.resize((W * SCALE, H * SCALE))


def s(*values):
    return [round(v * SCALE) for v in values]


def monitor(draw, x, y, w, h, stroke):
    draw.rounded_rectangle(s(x, y, x + w, y + h), radius=10 * SCALE, outline="white", width=stroke * SCALE)
    neck_w = w * 0.16
    draw.rectangle(s(x + w / 2 - neck_w / 2, y + h, x + w / 2 + neck_w / 2, y + h + 22), fill="white")
    base_w = w * 0.42
    draw.rectangle(s(x + w / 2 - base_w / 2, y + h + 18, x + w / 2 + base_w / 2, y + h + 32), fill="white")


def tablet(draw, x, y, w, h, stroke):
    draw.rounded_rectangle(s(x, y, x + w, y + h), radius=16 * SCALE, fill=(255, 255, 255, 70),
                           outline="white", width=stroke * SCALE)
    draw.ellipse(s(x + w - 13, y + h / 2 - 4, x + w - 5, y + h / 2 + 4), fill="white")


def font(size):
    path = os.path.join(os.environ.get("WINDIR", r"C:\Windows"), "Fonts", "bahnschrift.ttf")
    f = ImageFont.truetype(path, size * SCALE)
    try:
        f.set_variation_by_name("Bold Condensed")
    except (OSError, ValueError):
        pass
    return f


def main(out):
    base = gradient().convert("RGBA")
    layer = Image.new("RGBA", base.size, (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    monitor(draw, 62, 250, 158, 98, 13)     # main monitor
    monitor(draw, 236, 262, 122, 80, 12)    # second monitor
    tablet(draw, 380, 244, 158, 118, 13)    # the iPad, filled to stand out
    text, f, spacing = "EXTENDIDO", font(96), 9 * SCALE
    widths = [draw.textlength(c, font=f) for c in text]
    x = (base.width - sum(widths) - spacing * (len(text) - 1)) / 2
    for c, w in zip(text, widths):
        draw.text((x, 430 * SCALE), c, font=f, fill="white")
        x += w + spacing
    Image.alpha_composite(base, layer).resize((W, H), Image.LANCZOS).convert("RGB").save(out, optimize=True)
    print("saved", out)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), "desktop-extended.png"))
