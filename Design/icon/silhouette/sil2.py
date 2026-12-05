# Friendly husky head, two-tone silhouette, keyboard held in its mouth. Usage: sil2.py outdir
import sys
import numpy as np
from PIL import Image, ImageDraw, ImageChops
S = 4; N = 1024*S
def bez(p0, p1, p2, p3, n=48):
    t = np.linspace(0, 1, n)[:, None]
    return ((1-t)**3)*p0 + 3*((1-t)**2)*t*p1 + 3*(1-t)*t*t*p2 + t**3*p3
def path(segs):
    pts = []; cur = None
    for s in segs:
        if s[0] in 'ML': cur = np.array(s[1], float); pts.append(cur)
        else:
            b = bez(cur, *[np.array(p, float) for p in s[1:]]); pts.extend(b[1:]); cur = b[-1]
    return np.array(pts)
def mirror_half(h, cx=512):
    m = h[::-1].copy(); m[:, 0] = 2*cx - m[:, 0]; return np.concatenate([h, m[1:]])
def flip(P): Q = P.copy(); Q[:, 0] = 1024 - Q[:, 0]; return Q
def pts(P): return [tuple(p*S) for p in P]
def mask(*polys, ellipses=()):
    m = Image.new('L', (N, N), 0); d = ImageDraw.Draw(m)
    for P in polys: d.polygon(pts(P), fill=255)
    for (cx, cy, rx, ry) in ellipses: d.ellipse([(cx-rx)*S, (cy-ry)*S, (cx+rx)*S, (cy+ry)*S], fill=255)
    return m
def outline(P, w):
    m = Image.new('L', (N, N), 0); d = ImageDraw.Draw(m)
    q = pts(P) + [pts(P)[0]]
    d.line(q, fill=255, width=int(w*S), joint='curve')
    for x, y in q: r = w*S/2; d.ellipse([x-r, y-r, x+r, y+r], fill=255)
    return m
def sub(a, b): return ImageChops.subtract(a, b)
def inter(a, b): return ImageChops.multiply(a, b)
def union(a, b): return ImageChops.lighter(a, b)

RIM = 22
# ---- shapes (left half, mirrored) ----
HEAD = mirror_half(path([
    ('M', (512, 246)),
    ('C', (430, 246), (350, 268), (300, 320)),
    ('C', (262, 362), (242, 414), (238, 470)),          # skull side
    ('C', (222, 496), (218, 530), (230, 556)),          # soft cheek fluff
    ('C', (216, 590), (226, 630), (256, 652)),
    ('C', (300, 704), (380, 726), (440, 732)),          # jaw, tucked behind the keyboard
    ('L', (512, 734)),
]))
EAR = path([('M', (256, 420)),
            ('C', (244, 330), (246, 216), (272, 146)),   # outer edge
            ('C', (282, 118), (310, 112), (332, 128)),   # rounded tip
            ('C', (390, 172), (450, 230), (486, 290)),   # inner edge
            ('L', (420, 400))])
INNER_EAR = path([('M', (300, 362)),
                  ('C', (290, 300), (288, 236), (298, 186)),
                  ('C', (346, 222), (396, 266), (432, 318)),
                  ('C', (394, 334), (340, 350), (300, 362))])
# dark cap: top of the head, sides behind the eyes, stripe down the forehead to a point between the eyes
CAP = mirror_half(path([
    ('M', (512, 100)), ('L', (120, 100)), ('L', (120, 520)),
    ('C', (190, 520), (220, 548), (262, 548)),
    ('C', (300, 546), (330, 516), (348, 480)),          # side of the face down to the outer eye corner
    ('C', (360, 430), (414, 408), (470, 424)),          # over the eye
    ('C', (488, 444), (500, 486), (512, 512)),          # stripe narrowing to a point
]))
BROWS = [(406, 384, 30, 21), (618, 384, 30, 21)]
def eye(side):
    cx = 512 + side*100; cy = 474
    o = (cx + side*54, cy - 14); i = (cx - side*50, cy + 8)
    return path([('M', o), ('C', (cx + side*24, cy - 50), (cx - side*30, cy - 34), i),
                 ('C', (cx - side*24, cy + 40), (cx + side*30, cy + 30), o)])
NOSE = path([('M', (452, 590)), ('C', (452, 560), (572, 560), (572, 590)),
             ('C', (572, 620), (540, 640), (512, 644)), ('C', (484, 640), (452, 620), (452, 590))])
MOUTH = [path([('M', (512, 640)), ('L', (512, 660)), ('C', (500, 680), (470, 690), (444, 682))]),
         path([('M', (512, 660)), ('C', (524, 680), (554, 690), (580, 682))])]
LIP = mirror_half(path([('M', (512, 668)), ('C', (498, 688), (470, 698), (440, 698)),
                        ('C', (410, 698), (390, 702), (388, 714)),
                        ('C', (394, 738), (440, 744), (474, 734)),
                        ('C', (494, 728), (508, 720), (512, 714))]))
KB = (190, 692, 834, 846)

def keyboard_masks(x0, y0, x1, y1):
    body = Image.new('L', (N, N), 0); keys = Image.new('L', (N, N), 0)
    ImageDraw.Draw(body).rounded_rectangle([x0*S, y0*S, x1*S, y1*S], 28*S, fill=255)
    d = ImageDraw.Draw(keys); pad = 20; g = 11; rows = 3; cols = 10
    kh = (y1 - y0 - 2*pad - rows*g)/(rows + 1)
    for r in range(rows):
        n = cols - [0, 1, 2][r]
        kw = (x1 - x0 - 2*pad - (cols - 1)*g)/cols
        sx = (x0 + x1)/2 - (n*kw + (n - 1)*g)/2
        for c in range(n):
            kx = sx + c*(kw + g); ky = y0 + pad + r*(kh + g)
            d.rounded_rectangle([kx*S, ky*S, (kx+kw)*S, (ky+kh)*S], 8*S, fill=255)
    ky = y0 + pad + rows*(kh + g)
    d.rounded_rectangle([(x0+pad+130)*S, ky*S, (x1-pad-130)*S, (ky+kh)*S], 8*S, fill=255)
    return body, keys

def render(bg, fg=(255, 255, 255)):
    im = Image.new('RGB', (N, N), bg)
    def paint(m, c): im.paste(c, (0, 0), m)
    # ears, behind the head
    for side in (-1, 1):
        E = EAR if side < 0 else flip(EAR); IE = INNER_EAR if side < 0 else flip(INNER_EAR)
        em = mask(E)
        paint(em, fg); paint(sub(em, outline(E, 2*RIM)), bg); paint(mask(IE), fg)
    # head: white, dark cap inset inside a white rim, brow spots
    hm = mask(HEAD)
    paint(union(hm, outline(HEAD, 2*RIM)), fg)
    paint(sub(inter(hm, mask(CAP)), outline(HEAD, 2*RIM)), bg)
    paint(mask(ellipses=BROWS), fg)
    # eyes with catchlights
    for side in (-1, 1):
        paint(mask(eye(side)), bg)
        cx = 512 + side*100
        paint(mask(ellipses=[(cx - side*16, 464, 11, 11)]), fg)
    # nose and mouth
    paint(mask(NOSE), bg); paint(mask(ellipses=[(492, 578, 14, 8)]), fg)
    md = Image.new('L', (N, N), 0); dd = ImageDraw.Draw(md)
    for m in MOUTH: dd.line(pts(m), fill=255, width=11*S, joint='curve')
    paint(md, bg)
    # keyboard with a background gap where it crosses the head
    body, keys = keyboard_masks(*KB)
    x0, y0, x1, y1 = KB; gap = Image.new('L', (N, N), 0)
    ImageDraw.Draw(gap).rounded_rectangle([(x0-16)*S, (y0-16)*S, (x1+16)*S, (y1+16)*S], 44*S, fill=255)
    paint(gap, bg); paint(body, fg); paint(keys, bg)
    # upper lip resting over the top edge of the keyboard
    lm = mask(LIP)
    paint(inter(union(lm, outline(LIP, 28)), body), bg); paint(lm, fg)
    im = im.resize((1024, 1024), Image.LANCZOS)
    out = Image.new('RGB', (1024, 1024), bg); out.paste(im.crop((0, 0, 1024, 1000)), (0, 24))
    return out

def sheet(imgs, out):
    W = 1024 + 40 + 180 + 40 + 120 + 40 + 60 + 40
    sh = Image.new('RGB', (W*1 + 40, 1024*len(imgs) + 40*(len(imgs) + 1)), (235, 235, 238))
    y = 40
    for im in imgs:
        def rounded(src, s):
            r = src.resize((s, s), Image.LANCZOS); m = Image.new('L', (s*4, s*4), 0)
            ImageDraw.Draw(m).rounded_rectangle([0, 0, s*4-1, s*4-1], int(0.2237*s*4), fill=255)
            return r, m.resize((s, s), Image.LANCZOS)
        x = 40
        for s in (1024, 180, 120, 60):
            r, m = rounded(im, s); sh.paste(r, (x, y), m); x += s + 40
        y += 1024 + 40
    sh.save(out)

if __name__ == '__main__':
    od = sys.argv[1] if len(sys.argv) > 1 else '/tmp/sil2'
    blk = render((0, 0, 0)); blu = render((22, 92, 196))
    blk.save(f'{od}/h_black.png'); blu.save(f'{od}/h_blue.png')
    sheet([blk, blu], f'{od}/h_sheet.png')
