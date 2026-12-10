"""The sun of the Sunlink icon alone, transparent, for the header of the main screen.
Usage: python sunlink_logo.py <imageset-dir> <preview.png>"""
import json, math, os, sys
from PIL import Image, ImageDraw
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import sunlink_icon as icon

S, CX, HORIZON, SUN_R = icon.S, icon.CX, icon.HORIZON, icon.SUN_R

def draw_mark():
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    disc = icon.vertical(icon.SUN_TOP, icon.SUN_BOTTOM, size=round(SUN_R + 40)).resize((S, round(SUN_R + 40)))
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    layer.paste(disc.convert("RGBA"), (0, round(HORIZON - SUN_R)))
    mask = Image.new("L", (S, S), 0)
    md = ImageDraw.Draw(mask)
    md.ellipse([CX - SUN_R, HORIZON - SUN_R, CX + SUN_R, HORIZON + SUN_R], fill=255)
    md.rectangle([0, HORIZON + 40, S, S], fill=0)
    img.paste(layer, (0, 0), mask)
    d = ImageDraw.Draw(img)
    for i in range(7):
        a = math.pi + math.pi * (i + 1) / 8
        p1 = (CX + 1230 * math.cos(a), HORIZON + 1230 * math.sin(a))
        p2 = (CX + 1560 * math.cos(a), HORIZON + 1560 * math.sin(a))
        icon.capsule(d, p1, p2, 160, icon.RAY + (255,))
    for (dy, width), colour in zip([(230, 2000), (520, 1480), (800, 960)], icon.LINES):
        y = HORIZON + dy
        d.rounded_rectangle([CX - width / 2, y - 72, CX + width / 2, y + 72], radius=72, fill=colour + (255,))
    box = img.getbbox()
    pad = 40
    return img.crop((box[0] - pad, box[1] - pad, box[2] + pad, box[3] + pad))

def main():
    target, preview = sys.argv[1], sys.argv[2]
    mark = draw_mark()
    os.makedirs(target, exist_ok=True)
    images = []
    for scale in (1, 2, 3):
        h = 64 * scale
        w = round(mark.width * h / mark.height)
        name = "SunlinkLogo.png" if scale == 1 else f"SunlinkLogo@{scale}x.png"
        mark.resize((w, h), Image.LANCZOS).save(os.path.join(target, name), optimize=True)
        images.append({"idiom": "universal", "filename": name, "scale": f"{scale}x"})
    with open(os.path.join(target, "Contents.json"), "w", encoding="utf-8", newline="\n") as f:
        f.write(json.dumps({"images": images, "info": {"version": 1, "author": "xcode"}},
                           indent=2, separators=(",", " : ")))
    # Preview on the night colour, at 3x.
    m3 = Image.open(os.path.join(target, "SunlinkLogo@3x.png"))
    bg = Image.new("RGBA", (m3.width + 120, m3.height + 120), (14, 18, 46, 255))
    bg.alpha_composite(m3, (60, 60))
    bg.convert("RGB").save(preview)
    print("logo", m3.size)

if __name__ == "__main__":
    main()
