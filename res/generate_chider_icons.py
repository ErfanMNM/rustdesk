#!/usr/bin/env python3
"""Regenerate ChiDer Windows/Flutter branding from the supplied PNGs (Pillow required)."""

from pathlib import Path
import shutil

from PIL import Image, ImageDraw, ImageFont


ROOT = Path(__file__).resolve().parents[1]
ICON_SIZES = (16, 20, 24, 32, 40, 48, 64, 128, 256)


def generate():
    res = ROOT / "res"
    assets = ROOT / "flutter/assets"
    icon = Image.open(res / "chider-icon.png").convert("RGBA")
    logo = Image.open(res / "chider-logo.png").convert("RGB")
    icon.save(res / "icon.ico", sizes=[(size, size) for size in ICON_SIZES])
    for destination in (
        res / "tray-icon.ico",
        ROOT / "flutter/windows/runner/resources/app_icon.ico",
        assets / "icon.ico",
    ):
        shutil.copyfile(res / "icon.ico", destination)
    shutil.copyfile(res / "chider-logo.png", res / "icon.png")
    shutil.copyfile(res / "chider-icon.png", assets / "icon.png")
    shutil.copyfile(res / "chider-logo.png", assets / "logo.png")

    # The portable splash reserves a 96x32 slot next to its progress spinner.
    label = Image.new("RGB", (96, 32), (90, 90, 120))
    mark = logo.resize((32, 32), Image.Resampling.LANCZOS)
    label.paste(mark, (0, 0))
    ImageDraw.Draw(label).text(
        (36, 16), "ChiDer", font=ImageFont.load_default(size=19),
        fill="white", anchor="lm",
    )
    label.save(ROOT / "libs/portable/src/res/label.png")


if __name__ == "__main__":
    generate()
