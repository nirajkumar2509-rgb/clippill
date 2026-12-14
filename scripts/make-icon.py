import sys, os
from PIL import Image, ImageDraw, ImageFilter
S = 1024
def lerp(a, b, t): return tuple(int(a[i] + (b[i]-a[i])*t) for i in range(len(a)))

def squircle_mask(size, inset, radius):
    m = Image.new("L", (size, size), 0)
    d = ImageDraw.Draw(m)
    d.rounded_rectangle([inset, inset, size-inset, size-inset], radius=radius, fill=255)
    return m

img = Image.new("RGBA", (S, S), (0,0,0,0))
# background gradient (top-left sky blue to bottom-right indigo)
bg = Image.new("RGBA", (S, S))
top, bottom = (90, 170, 255), (88, 70, 230)
px = bg.load()
for y in range(S):
    for x in range(S):
        t = (x*0.35 + y*0.65) / S
        px[x, y] = lerp(top, bottom, min(1, t)) + (255,)
inset = 100
mask = squircle_mask(S, inset, 185)
# soft drop shadow for the tile
shadow = Image.new("RGBA", (S, S), (0,0,0,0))
sm = squircle_mask(S, inset, 185).filter(ImageFilter.GaussianBlur(18))
shadow.paste((0,0,0,90), (0, 14), sm)
img = Image.alpha_composite(img, shadow)
tile = Image.new("RGBA", (S, S), (0,0,0,0)); tile.paste(bg, (0,0), mask)
img = Image.alpha_composite(img, tile)
# top glossy highlight
gloss = Image.new("RGBA", (S, S), (0,0,0,0))
gd = ImageDraw.Draw(gloss)
for i in range(120):
    a = int(40 * (1 - i/120))
    gd.line([(0, inset+i), (S, inset+i)], fill=(255,255,255,a))
gm = Image.new("L", (S,S), 0); gm.paste(gloss.split()[3], (0,0), mask)
gloss.putalpha(gm)
img = Image.alpha_composite(img, gloss)

d = ImageDraw.Draw(img)
# stacked "copies": two back cards + front clipboard sheet
def card(box, fill, radius=60):
    layer = Image.new("RGBA", (S,S), (0,0,0,0)); ld = ImageDraw.Draw(layer)
    sh = Image.new("RGBA", (S,S), (0,0,0,0)); sd = ImageDraw.Draw(sh)
    sd.rounded_rectangle([box[0], box[1]+10, box[2], box[3]+10], radius=radius, fill=(20,20,80,70))
    sh = sh.filter(ImageFilter.GaussianBlur(14))
    ld.rounded_rectangle(box, radius=radius, fill=fill)
    return Image.alpha_composite(sh, layer)
img = Image.alpha_composite(img, card([352, 230, 752, 680], (255,255,255,90)))
img = Image.alpha_composite(img, card([322, 270, 722, 720], (255,255,255,150)))
img = Image.alpha_composite(img, card([292, 310, 692, 760], (255,255,255,245)))
d = ImageDraw.Draw(img)
# text lines on the front sheet
for i, w in enumerate([300, 250, 280, 180]):
    y = 400 + i*62
    d.rounded_rectangle([342, y, 342+w, y+26], radius=13, fill=(120,120,170,110))
# the pill: accent capsule at bottom
pill = [300, 790, 724, 880]
glow = Image.new("RGBA", (S,S), (0,0,0,0)); gdd = ImageDraw.Draw(glow)
gdd.rounded_rectangle([pill[0], pill[1]+8, pill[2], pill[3]+8], radius=45, fill=(10,10,60,90))
glow = glow.filter(ImageFilter.GaussianBlur(12))
img = Image.alpha_composite(img, glow)
d = ImageDraw.Draw(img)
d.rounded_rectangle(pill, radius=45, fill=(255,255,255,235))
d.ellipse([pill[2]-80, pill[1]+13, pill[2]-16, pill[3]-13], fill=(92,110,245,255))
d.rounded_rectangle([pill[0]+40, pill[1]+33, pill[0]+250, pill[1]+57], radius=12, fill=(120,120,170,140))

out = sys.argv[1]
os.makedirs(out, exist_ok=True)
for size in [16, 32, 128, 256, 512]:
    img.resize((size, size), Image.LANCZOS).save(f"{out}/icon_{size}x{size}.png")
    img.resize((size*2, size*2), Image.LANCZOS).save(f"{out}/icon_{size}x{size}@2x.png")
img.save("/tmp/iconwork/preview.png")
