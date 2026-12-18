# /// script
# dependencies = ["pillow"]
# ///
"""Turns the Pounce artwork into the app's images, and prints the measurements PounceView.swift uses.

Run: uv run pounce/scripts/prepare_assets.py <folder with the original artwork>
"""
import shutil
import subprocess
import sys
from pathlib import Path
from PIL import Image

source = Path(sys.argv[1])
out = Path(__file__).resolve().parent.parent / "Sources/Pounce/Resources"
out.mkdir(parents=True, exist_ok=True)
OUTLINE_MAX = (190, 120, 115)  # the artwork's brown outline is darker than this in every channel


def is_outline(pixel):
    r, g, b, a = pixel
    return a > 200 and r < OUTLINE_MAX[0] and g < OUTLINE_MAX[1] and b < OUTLINE_MAX[2] and r > g


def is_eye(pixel):
    r, g, b, a = pixel
    return a > 200 and r < 140 and g < 80 and b < 50  # dark chocolate brown


def bounding_box(image, test, box):
    left, top, right, bottom = box
    points = [(x, y) for y in range(top, bottom) for x in range(left, right) if test(image.getpixel((x, y)))]
    xs, ys = [p[0] for p in points], [p[1] for p in points]
    return min(xs), min(ys), max(xs) + 1, max(ys) + 1


def save_small(image, name, width):
    height = round(image.height * width / image.width)
    image.resize((width, height), Image.LANCZOS).save(out / name)


# The sitting cat, with its drawn mouth painted over in the face colour so the animated mouths can replace it.
sitting = Image.open(source / "Smooth-edged pink-eared cat illustration.png").convert("RGBA")
w, h = sitting.size
eyes = bounding_box(sitting, is_eye, (0, int(h * 0.3), w, int(h * 0.5)))
middle = (eyes[0] + eyes[2]) // 2
mouth = bounding_box(sitting, is_outline, (middle - int(w * 0.07), eyes[1], middle + int(w * 0.07), eyes[3] + int(h * 0.06)))
margin = 6
face = sitting.getpixel((middle, mouth[1] - 3 * margin))
for y in range(mouth[1] - margin, mouth[3] + margin):
    for x in range(mouth[0] - margin, mouth[2] + margin):
        sitting.putpixel((x, y), face)
save_small(sitting, "cat-sitting.png", 400)
save_small(Image.open(source / "Kawaii Cream Cat with Curled Tail.png"), "cat-lying.png", 400)
save_small(Image.open(source / "Kawaii Cat Bed on Cloud.png"), "bed.png", 480)
save_small(Image.open(source / "Kawaii cream paw cursor pair 1.png"), "paw-pointing.png", 128)
save_small(Image.open(source / "Kawaii cream paw cursor pair 2.png"), "paw-open.png", 128)

# The mouth atlas: a 4 by 4 grid. The mouths sit at different heights in their cells, so each is cropped to the same
# square with its upper lip at the same place: centred across, its top MOUTH_TOP_PAD of the way down. Open mouths then
# hang down from the closed mouth's line, like a jaw dropping.
MOUTH_TOP_PAD = 0.1
atlas = Image.open(source / "Kitten lip sync mouth atlas.png").convert("RGBA")
cell = atlas.width // 4
crop_size = int(cell * 0.7)
for index in range(16):
    column, row = index % 4, index // 4
    left, top = column * cell, row * cell
    box = atlas.crop((left, top, left + cell, top + cell)).getchannel("A").point(lambda a: 255 if a > 40 else 0).getbbox()
    centre_x = left + (box[0] + box[2]) / 2
    crop_top = top + box[1] - MOUTH_TOP_PAD * crop_size
    atlas.crop((round(centre_x - crop_size / 2), round(crop_top), round(centre_x + crop_size / 2), round(crop_top) + crop_size)) \
        .resize((128, 128), Image.LANCZOS).save(out / f"mouth-{index:02}.png")
resting_mouth = atlas.crop((0, 0, cell, cell)).getchannel("A").point(lambda a: 255 if a > 40 else 0).getbbox()

# Where the paw's fingertip is: the opaque pixel furthest up and to the left.
paw = Image.open(source / "Kawaii cream paw cursor pair 1.png").convert("RGBA")
tip = min(((x, y) for y in range(paw.height) for x in range(paw.width) if paw.getpixel((x, y))[3] > 200), key=lambda p: p[0] + p[1])

# The app icon, at every size macOS asks for.
iconset = out.parent.parent.parent / "AppIcon.iconset"
iconset.mkdir(exist_ok=True)
icon = Image.open(source / "app icon.png").convert("RGBA")
for points in (16, 32, 128, 256, 512):
    icon.resize((points, points), Image.LANCZOS).save(iconset / f"icon_{points}x{points}.png")
    icon.resize((points * 2, points * 2), Image.LANCZOS).save(iconset / f"icon_{points}x{points}@2x.png")
subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(iconset.with_suffix(".icns"))], check=True)
shutil.rmtree(iconset)

bed = Image.open(source / "Kawaii Cat Bed on Cloud.png").convert("RGBA")
cloud_fill = bed.getpixel((bed.width // 2, int(bed.height * 0.82)))
outline = bed.getpixel(next((x, int(bed.height * 0.5)) for x in range(bed.width) if is_outline(bed.getpixel((x, int(bed.height * 0.5))))))

print(f"mouth on the sitting cat: centre x {((mouth[0] + mouth[2]) / 2) / w:.3f}, top y {mouth[1] / h:.3f} of its size")
print(f"mouth image width as a share of the cat's width: {(crop_size * (mouth[2] - mouth[0]) / (resting_mouth[2] - resting_mouth[0])) / w:.3f}")
print(f"upper lip sits {MOUTH_TOP_PAD} of the way down each mouth image")
print(f"paw tip: x {tip[0] / paw.width:.3f}, y {tip[1] / paw.height:.3f} of its size")
print(f"cloud fill {cloud_fill[:3]}, outline {outline[:3]}")
