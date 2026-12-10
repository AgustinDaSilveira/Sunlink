"""Sunlink app icon "Amanecer": a rising sun over three stream lines on a night-blue sky.

Drawn at 4096 px and downsampled, so every edge is anti-aliased.
Usage: python sunlink_icon.py <output-dir> [appiconset-dir]
"""
import json, math, os, sys
from PIL import Image, ImageDraw, ImageFilter

S = 4096
CX, HORIZON = S / 2, S * 0.585          # sun centre sits on the horizon
SUN_R = 1000

SKY_TOP = (14, 18, 48)
SKY_BOTTOM = (58, 28, 92)
GLOW = (255, 128, 72)
SUN_TOP = (255, 216, 96)
SUN_BOTTOM = (255, 128, 64)
RAY = (255, 200, 88)
LINES = [(255, 172, 84), (255, 146, 88), (255, 122, 96)]


def vertical(c1, c2, size=S):
    small = Image.new("RGB", (1, 256))
    for y in range(256):
        t = y / 255
        small.putpixel((0, y), tuple(round(c1[i] + (c2[i] - c1[i]) * t) for i in range(3)))
    return small.resize((size, size), Image.BICUBIC)


def capsule(draw, p1, p2, width, fill):
    """A stroke with exact round ends (PIL's wide lines leave notches at the caps)."""
    (x1, y1), (x2, y2), r = p1, p2, width / 2
    a = math.atan2(y2 - y1, x2 - x1) + math.pi / 2
    dx, dy = r * math.cos(a), r * math.sin(a)
    draw.polygon([(x1 + dx, y1 + dy), (x2 + dx, y2 + dy), (x2 - dx, y2 - dy), (x1 - dx, y1 - dy)], fill=fill)
    for x, y in (p1, p2):
        draw.ellipse([x - r, y - r, x + r, y + r], fill=fill)


def draw_icon():
    img = vertical(SKY_TOP, SKY_BOTTOM)

    # Dawn glow behind the sun, strongest on the horizon.
    glow = Image.new("L", (S, S), 0)
    ImageDraw.Draw(glow).ellipse([CX - 1550, HORIZON - 1350, CX + 1550, HORIZON + 1350], fill=105)
    glow = glow.filter(ImageFilter.GaussianBlur(300))
    img = Image.composite(Image.new("RGB", (S, S), GLOW), img, glow)

    # Half sun, warm gradient from top to horizon.
    mask = Image.new("L", (S, S), 0)
    md = ImageDraw.Draw(mask)
    md.ellipse([CX - SUN_R, HORIZON - SUN_R, CX + SUN_R, HORIZON + SUN_R], fill=255)
    md.rectangle([0, HORIZON + 40, S, S], fill=0)
    # Map the gradient onto the disc itself, not the whole canvas.
    disc = vertical(SUN_TOP, SUN_BOTTOM, size=round(SUN_R + 40)).resize((S, round(SUN_R + 40)))
    layer = Image.new("RGB", (S, S))
    layer.paste(disc, (0, round(HORIZON - SUN_R)))
    img.paste(layer, (0, 0), mask)

    d = ImageDraw.Draw(img)
    # Seven rays fanning over the sun.
    for i in range(7):
        a = math.pi + math.pi * (i + 1) / 8
        p1 = (CX + 1230 * math.cos(a), HORIZON + 1230 * math.sin(a))
        p2 = (CX + 1560 * math.cos(a), HORIZON + 1560 * math.sin(a))
        capsule(d, p1, p2, 160, RAY)

    # Three stream lines under the horizon, shorter as they go down.
    for (dy, width), colour in zip([(230, 2000), (520, 1480), (800, 960)], LINES):
        y = HORIZON + dy
        d.rounded_rectangle([CX - width / 2, y - 72, CX + width / 2, y + 72], radius=72, fill=colour)
    return img


SIZES = {
    "Icon-App-20x20@1x.png": 20, "Icon-App-20x20@2x.png": 40, "Icon-App-20x20@3x.png": 60,
    "Icon-App-29x29@1x.png": 29, "Icon-App-29x29@2x.png": 58, "Icon-App-29x29@2x-1.png": 58,
    "Icon-App-29x29@3x.png": 87,
    "Icon-App-40x40@1x.png": 40, "Icon-App-40x40@2x.png": 80, "Icon-App-40x40@2x-1.png": 80,
    "Icon-App-40x40@3x.png": 120,
    "Icon-App-60x60@2x.png": 120, "Icon-App-60x60@3x.png": 180,
    "Icon-App-76x76@1x.png": 76, "Icon-App-76x76@2x.png": 152,
    "Icon-App-83.5x83.5@2x.png": 167,
    "1024x icon.png": 1024,
}

# Entries of Contents.json that had no picture; they get the 20 pt files.
FILL_20 = {("iphone", "2x"): "Icon-App-20x20@2x.png", ("iphone", "3x"): "Icon-App-20x20@3x.png",
           ("ipad", "1x"): "Icon-App-20x20@1x.png", ("ipad", "2x"): "Icon-App-20x20@2x.png"}


def main():
    out = sys.argv[1]
    master = draw_icon().resize((1024, 1024), Image.LANCZOS)
    master.save(os.path.join(out, "sunlink-icon-1024.png"))
    if len(sys.argv) < 3:
        return
    target = sys.argv[2]
    for name, px in SIZES.items():
        icon = master if px == 1024 else master.resize((px, px), Image.LANCZOS)
        icon.convert("RGB").save(os.path.join(target, name), optimize=True)
    path = os.path.join(target, "Contents.json")
    with open(path, encoding="utf-8") as f:
        text = f.read()
    data = json.loads(text)
    for entry in data["images"]:
        if entry.get("size") == "20x20" and "filename" not in entry:
            entry["filename"] = FILL_20[(entry["idiom"], entry["scale"])]
    # Keep Xcode's layout: two-space indent and " : " separators.
    out_text = json.dumps(data, indent=2, separators=(",", " : ")) + "\n"
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(out_text)
    print("wrote", len(SIZES), "files")


if __name__ == "__main__":
    main()
