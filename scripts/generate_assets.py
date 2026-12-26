"""Run with Python 3 and pip install resvg-py Pillow. No system fonts."""
from io import BytesIO
from pathlib import Path
import struct

from PIL import Image
from resvg_py import svg_to_bytes

CLIENT = Path(__file__).resolve().parents[1] / "client"
ASSETS = CLIENT / "assets"
ANDROID = dict(mdpi=48, hdpi=72, xhdpi=96, xxhdpi=144, xxxhdpi=192)
SIZES = sorted({16, 20, 29, 32, 40, 48, 58, 60, 64, 72, 76, 80, 87, 96,
                120, 128, 144, 152, 167, 180, 192, 256, 512, 1024})


def write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)


def generate(name):
    svg = (ASSETS / "vectors" / f"{name}.svg").read_text(encoding="utf-8")
    png = {}
    for size in SIZES:
        raw = svg_to_bytes(svg_string=svg, width=size, height=size)
        # Strip the alpha channel for App Store icons.
        out = BytesIO()
        Image.open(BytesIO(raw)).convert("RGB").save(out, "PNG")
        png[size] = out.getvalue()
        write(ASSETS / "icons" / f"{name}-{size}.png", png[size])

    sizes = [16, 32, 48, 64, 128, 256]
    header = struct.pack("<HHH", 0, 1, len(sizes))
    offset = 6 + 16 * len(sizes)
    for n in sizes:
        header += struct.pack("<BBBBHHII", n % 256, n % 256, 0, 0,
                              1, 32, len(png[n]), offset)
        offset += len(png[n])
    ico = header + b"".join(png[n] for n in sizes)
    write(ASSETS / "icons" / f"{name}.ico", ico)
    if name == "app":
        for n in (32, 192, 512):
            write(CLIENT / "web" / f"icon-{n}.png", png[n])
        if (CLIENT / "windows").exists():
            write(CLIENT / "windows/runner/resources/app_icon.ico", ico)
        if (CLIENT / "macos").exists():
            for n in (16, 32, 64, 128, 256, 512, 1024):
                folder = CLIENT / "macos/Runner/Assets.xcassets/AppIcon.appiconset"
                write(folder / f"app_icon_{n}.png", png[n])
    if (CLIENT / "android").exists():
        for density, n in ANDROID.items():
            res = CLIENT / "android/app/src/main/res"
            write(res / f"mipmap-{density}" / ("ic_launcher.png" if name == "app" else "ic_calculator.png"), png[n])
    if (CLIENT / "ios").exists():
        import json
        root = CLIENT / "ios/Runner/Assets.xcassets"
        folder = root / ("AppIcon.appiconset" if name == "app"
                         else "Calculator.appiconset")
        images = []
        for device, dims, scales in [
            ("iphone", [20, 29, 40, 60], [2, 3]),
            ("ipad", [20, 29, 40, 76], [1, 2]),
            ("ipad", [83.5], [2]),
            ("ios-marketing", [1024], [1]),
        ]:
            for dim in dims:
                for scale in scales:
                    filename = f"Icon-App-{dim}x{dim}@{scale}x.png"
                    write(folder / filename, png[int(dim * scale)])
                    images.append(dict(idiom=device, size=f"{dim}x{dim}",
                                       scale=f"{scale}x", filename=filename))
        content = dict(images=images, info=dict(version=1, author="xcode"))
        write(folder / "Contents.json", json.dumps(content, indent=2).encode())


if __name__ == "__main__":
    for icon in ("app", "calculator"):
        generate(icon)
