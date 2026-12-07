# Makes the cores-screen picture (core.nxi) from a photo of the real machine.
#   python3 assets/make_nxi.py assets/photo.jpg sdcard/machines/macplus/core.nxi
# The photo is cropped to 4:3 around its centre (or --box x0,y0,x1,y1 in the
# photo's pixels), scaled to 256x192 and dithered to the Next's 256 colours
# (RRRGGGBB, no palette in the file). A preview .png goes next to the .nxi:
# Tyke reviews it before every release.
import sys, argparse
from PIL import Image, ImageEnhance
ap = argparse.ArgumentParser()
ap.add_argument("photo"); ap.add_argument("nxi")
ap.add_argument("--box", help="crop x0,y0,x1,y1")
ap.add_argument("--bg", default="0,0,0", help="fill colour for letterboxing r,g,b")
ap.add_argument("--fit", action="store_true", help="fit the whole photo (letterbox) instead of cropping")
ap.add_argument("--sat", type=float, default=1.1); ap.add_argument("--contrast", type=float, default=1.05)
a = ap.parse_args()
im = Image.open(a.photo).convert("RGB")
if a.box: im = im.crop(tuple(int(v) for v in a.box.split(",")))
W, H = 256, 192
if a.fit:
    im.thumbnail((W, H), Image.LANCZOS)
    c = Image.new("RGB", (W, H), tuple(int(v) for v in a.bg.split(",")))
    c.paste(im, ((W - im.width) // 2, (H - im.height) // 2)); im = c
else:
    s = max(W / im.width, H / im.height)
    im = im.resize((round(im.width * s), round(im.height * s)), Image.LANCZOS)
    x, y = (im.width - W) // 2, (im.height - H) // 2
    im = im.crop((x, y, x + W, y + H))
im = ImageEnhance.Color(im).enhance(a.sat); im = ImageEnhance.Contrast(im).enhance(a.contrast)
# the Next's fixed palette: 3 bits red and green, 2 bits blue (blue's low bit
# is the OR of its two bits, as the Next expands it)
lv3 = [round(i * 255 / 7) for i in range(8)]
pal = []
for i in range(256):
    r, g, b = i >> 5, (i >> 2) & 7, i & 3
    pal += [lv3[r], lv3[g], lv3[(b << 1) | (b != 0 and b & 1)]]
p = Image.new("P", (1, 1)); p.putpalette(pal)
q = im.quantize(palette=p, dither=Image.Dither.FLOYDSTEINBERG)
open(a.nxi, "wb").write(bytes(q.tobytes()))
q.convert("RGB").resize((W * 3, H * 3), Image.NEAREST).save(a.nxi + ".preview.png")
print("wrote", a.nxi, "and", a.nxi + ".preview.png")
