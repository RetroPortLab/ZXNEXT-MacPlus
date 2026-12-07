# Draws the cores-screen picture: 256x192, one byte a pixel in the Next's
# RRRGGGBB colours (an .nxi with no palette).  An original drawing of a
# compact all-in-one computer, not Apple's artwork.
import sys
from PIL import Image, ImageDraw, ImageFont
W, H = 256, 192
im = Image.new("RGB", (W, H), (0, 0, 72))
d = ImageDraw.Draw(im)
for y in range(H):                       # a dark blue gradient
    d.line([(0, y), (W, y)], fill=(0, 0, 40 + y // 3))
beige, shade, dark = (219, 182, 146), (182, 146, 109), (73, 73, 73)
d.rounded_rectangle([78, 22, 178, 150], 8, fill=beige, outline=shade, width=2)   # the case
d.rectangle([94, 34, 162, 88], fill=dark)                                       # the bezel
d.rectangle([98, 38, 158, 84], fill=(255, 255, 255))                            # the screen
d.rectangle([98, 38, 158, 43], fill=(219, 219, 219))                            # a menu bar
for x in (102, 112, 124, 136): d.rectangle([x, 39, x + 6, 42], fill=(0, 0, 0))
d.rectangle([112, 52, 144, 74], outline=(0, 0, 0)); d.rectangle([112, 52, 144, 56], fill=(0, 0, 0))
d.rectangle([132, 108, 162, 111], fill=dark)                                    # the floppy slot
d.rectangle([84, 150, 172, 158], fill=shade)                                    # the foot
d.rounded_rectangle([60, 162, 196, 180], 3, fill=beige, outline=shade)         # the keyboard
for r in range(3):
    for c in range(16):
        d.rectangle([64 + c * 8, 165 + r * 5, 69 + c * 8, 168 + r * 5], fill=shade)
f = ImageFont.load_default()
d.text((8, 6), "NEXTMacPlus", font=f, fill=(255, 255, 255))
d.text((8, 18), "v0.1", font=f, fill=(182, 182, 255))
d.text((190, 176), "1986", font=f, fill=(182, 182, 255))
im.save(sys.argv[1] + ".png")
out = bytearray(r // 32 << 5 | g // 32 << 2 | b // 64 for r, g, b in im.getdata())
open(sys.argv[1], "wb").write(out)
