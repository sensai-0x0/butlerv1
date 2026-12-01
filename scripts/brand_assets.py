"""Generate every Butler logo asset from one source image.

Run from the repo root:

    uv run --isolated --with pillow python -I scripts/brand_assets.py

Source: shared/brand/butler-logo-source.png (opaque, off-white background).
Outputs:
  shared/brand/butler-logo.png                      transparent master (1024²)
  core/macos/Resources/Assets.xcassets/...          AppIcon, MenuBarIcon (template), BrandLogo
  core/chrome/workflow-mirror/public/icon/<n>.png   extension icons (WXT auto-discovers)
  core/chrome/workflow-mirror/src/assets/butler-logo.png  popup header mark
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "shared/brand/butler-logo-source.png"
MASTER = ROOT / "shared/brand/butler-logo.png"
XCASSETS = ROOT / "core/macos/Resources/Assets.xcassets"
CHROME = ROOT / "core/chrome/workflow-mirror"

MASTER_SIZE = 1024
# Colour distance from the background at which a pixel counts as fully opaque.
# The pale arrow sits ~90 units from the background, so 60 keeps it solid.
OPAQUE_DISTANCE = 60.0
NOISE_FLOOR = 18.0
MARGIN_RATIO = 0.04

# macOS icon grid: 824/1024 body on a 1024 canvas, corner radius ~185.
APP_ICON_BODY = 824
APP_ICON_RADIUS = 185
APP_ICON_FILL = (246, 246, 242, 255)
APP_ICON_LOGO_RATIO = 0.80

MENU_BAR_POINTS = 18
CHROME_SIZES = (16, 32, 48, 128)
POPUP_MARK_SIZE = 64  # rendered at 20–24 CSS px; covers 2x/3x displays

APPICON_SLOTS = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]


def estimate_background(img: Image.Image) -> tuple[float, float, float]:
    w, h = img.size
    pts = [(2, 2), (w - 3, 2), (2, h - 3), (w - 3, h - 3)]
    px = [img.getpixel(p) for p in pts]
    return tuple(sum(c[i] for c in px) / len(px) for i in range(3))  # type: ignore[return-value]


def remove_background(img: Image.Image) -> Image.Image:
    """Return an RGBA copy with the flat background keyed out and colours un-mixed."""
    rgb = img.convert("RGB")
    bg = estimate_background(rgb)
    out = Image.new("RGBA", rgb.size)
    src = rgb.load()
    dst = out.load()
    span = OPAQUE_DISTANCE - NOISE_FLOOR
    for y in range(rgb.size[1]):
        for x in range(rgb.size[0]):
            r, g, b = src[x, y]
            dist = ((r - bg[0]) ** 2 + (g - bg[1]) ** 2 + (b - bg[2]) ** 2) ** 0.5
            a = min(1.0, max(0.0, (dist - NOISE_FLOOR) / span))
            if a <= 0:
                dst[x, y] = (0, 0, 0, 0)
                continue
            un = [min(255, max(0, round((c - (1 - a) * k) / a))) for c, k in zip((r, g, b), bg)]
            dst[x, y] = (un[0], un[1], un[2], round(a * 255))
    return out


def square_master(rgba: Image.Image) -> Image.Image:
    bbox = rgba.getchannel("A").getbbox()
    if bbox is None:
        raise ValueError("source image has no foreground after background removal")
    cropped = rgba.crop(bbox)
    side = max(cropped.size)
    side = round(side * (1 + 2 * MARGIN_RATIO))
    canvas = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    canvas.paste(cropped, ((side - cropped.width) // 2, (side - cropped.height) // 2))
    return canvas.resize((MASTER_SIZE, MASTER_SIZE), Image.LANCZOS)


def app_icon_base(master: Image.Image) -> Image.Image:
    canvas = Image.new("RGBA", (MASTER_SIZE, MASTER_SIZE), (0, 0, 0, 0))
    inset = (MASTER_SIZE - APP_ICON_BODY) // 2
    body = Image.new("RGBA", (APP_ICON_BODY, APP_ICON_BODY), (0, 0, 0, 0))
    ImageDraw.Draw(body).rounded_rectangle(
        (0, 0, APP_ICON_BODY - 1, APP_ICON_BODY - 1), radius=APP_ICON_RADIUS, fill=APP_ICON_FILL
    )
    logo_side = round(APP_ICON_BODY * APP_ICON_LOGO_RATIO)
    logo = master.resize((logo_side, logo_side), Image.LANCZOS)
    off = (APP_ICON_BODY - logo_side) // 2
    body.alpha_composite(logo, (off, off))
    canvas.alpha_composite(body, (inset, inset))
    return canvas


def template_mark(master: Image.Image) -> Image.Image:
    """Solid-black silhouette with the logo's alpha: macOS tints it for light/dark menu bars."""
    black = Image.new("RGBA", master.size, (0, 0, 0, 255))
    black.putalpha(master.getchannel("A"))
    return black


def write_json(path: Path, payload: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(payload, indent=2) + "\n")


def save_png(img: Image.Image, path: Path, size: int) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    img.resize((size, size), Image.LANCZOS).save(path, optimize=True)


def write_xcassets(master: Image.Image) -> None:
    write_json(XCASSETS / "Contents.json", {"info": {"author": "xcode", "version": 1}})

    icon_dir = XCASSETS / "AppIcon.appiconset"
    base = app_icon_base(master)
    images = []
    for pt, scale in APPICON_SLOTS:
        name = f"icon_{pt}x{pt}{'@2x' if scale == 2 else ''}.png"
        save_png(base, icon_dir / name, pt * scale)
        images.append({"filename": name, "idiom": "mac", "scale": f"{scale}x", "size": f"{pt}x{pt}"})
    write_json(icon_dir / "Contents.json", {"images": images, "info": {"author": "xcode", "version": 1}})

    menu_dir = XCASSETS / "MenuBarIcon.imageset"
    mark = template_mark(master)
    save_png(mark, menu_dir / "menubar.png", MENU_BAR_POINTS)
    save_png(mark, menu_dir / "menubar@2x.png", MENU_BAR_POINTS * 2)
    write_json(menu_dir / "Contents.json", {
        "images": [
            {"filename": "menubar.png", "idiom": "universal", "scale": "1x"},
            {"filename": "menubar@2x.png", "idiom": "universal", "scale": "2x"},
        ],
        "info": {"author": "xcode", "version": 1},
        "properties": {"template-rendering-intent": "template"},
    })

    logo_dir = XCASSETS / "BrandLogo.imageset"
    save_png(master, logo_dir / "logo.png", 64)
    save_png(master, logo_dir / "logo@2x.png", 128)
    save_png(master, logo_dir / "logo@3x.png", 192)
    write_json(logo_dir / "Contents.json", {
        "images": [
            {"filename": "logo.png", "idiom": "universal", "scale": "1x"},
            {"filename": "logo@2x.png", "idiom": "universal", "scale": "2x"},
            {"filename": "logo@3x.png", "idiom": "universal", "scale": "3x"},
        ],
        "info": {"author": "xcode", "version": 1},
    })


def write_chrome(master: Image.Image) -> None:
    for size in CHROME_SIZES:
        save_png(master, CHROME / "public/icon" / f"{size}.png", size)
    save_png(master, CHROME / "src/assets/butler-logo.png", POPUP_MARK_SIZE)


def main() -> int:
    if not SOURCE.is_file():
        print(f"missing source logo: {SOURCE.relative_to(ROOT)}", file=sys.stderr)
        return 1
    master = square_master(remove_background(Image.open(SOURCE)))
    if ImageChops.difference(master.getchannel("A"), Image.new("L", master.size, 0)).getbbox() is None:
        print("background removal produced an empty image", file=sys.stderr)
        return 1
    MASTER.parent.mkdir(parents=True, exist_ok=True)
    master.save(MASTER, optimize=True)
    write_xcassets(master)
    write_chrome(master)
    print("brand assets written")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
