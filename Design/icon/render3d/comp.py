import sys, numpy as np
from PIL import Image, ImageFilter, ImageDraw
src, out = sys.argv[1], sys.argv[2]; S = 1024
im = Image.open(src).convert("RGBA").resize((S, S), Image.LANCZOS)
yy, xx = np.mgrid[0:S, 0:S]/S; r = np.hypot(xx-0.5, (yy-0.36)*1.0)/0.82
c0, c1, c2 = np.array([76,156,232]), np.array([30,92,180]), np.array([10,37,88])
t = np.clip(r, 0, 1)[..., None]
bg = np.where(t < 0.55, c0 + (c1-c0)*(t/0.55), c1 + (c2-c1)*((t-0.55)/0.45))
bg = Image.fromarray(bg.astype(np.uint8), "RGB").convert("RGBA")
sh = im.split()[3].filter(ImageFilter.GaussianBlur(28)).point(lambda v: int(v*0.45))
shl = Image.new("RGBA", (S, S), (5, 12, 30, 0)); shl.putalpha(sh)
canvas = bg.copy(); canvas.alpha_composite(shl, (0, 22)); canvas.alpha_composite(im)
canvas = canvas.convert("RGB"); canvas.save(out)
if len(sys.argv) > 3:
    sheet = Image.new("RGB", (1400, 1024), (242, 242, 247)); sheet.paste(canvas, (0, 0))
    for size, y0 in ((180, 120), (120, 420), (60, 640)):
        sm = canvas.resize((size, size), Image.LANCZOS); m = Image.new("L", (size, size), 0)
        ImageDraw.Draw(m).rounded_rectangle([0, 0, size-1, size-1], radius=int(size*0.225), fill=255)
        sheet.paste(sm, (1110+(180-size)//2, y0), m)
    sheet.save(sys.argv[3])
