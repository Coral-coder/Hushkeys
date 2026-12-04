# Usage: python3 make_icon.py out.png [pop]
# Painted-realistic husky biting a keyboard. Renders at 2048 and downsamples to 1024.
import sys, io, math, random
import numpy as np
import cairosvg
from PIL import Image, ImageFilter, ImageDraw, ImageChops

OUT = sys.argv[1]
POP = "pop" in sys.argv
SEED = 7
S = 2048            # working resolution
K = S / 1024        # scale from design coords
TILT = -11          # head tilt (degrees)
KANG = 6            # keyboard tilt
random.seed(SEED); np.random.seed(SEED)

def svg(body, defs=""):
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024"><defs>{defs}</defs>{body}</svg>'
def render(s):
    return Image.open(io.BytesIO(cairosvg.svg2png(bytestring=s.encode(), output_width=S, output_height=S))).convert("RGBA")
def shadow(layer, blur, opacity, dx=0, dy=0, color=(6, 12, 28)):
    a = layer.split()[3].point(lambda v: int(v * opacity)).filter(ImageFilter.GaussianBlur(blur*K))
    sh = Image.new("RGBA", layer.size, color + (0,)); sh.putalpha(a)
    out = Image.new("RGBA", layer.size, (0, 0, 0, 0)); out.paste(sh, (int(dx*K), int(dy*K)), sh); return out
over = Image.alpha_composite

DEFS = '''
<radialGradient id="bg" cx="0.5" cy="0.34" r="0.82">
  <stop offset="0" stop-color="#4C9CE8"/><stop offset="0.55" stop-color="#1E5CB4"/><stop offset="1" stop-color="#0A2558"/></radialGradient>
<linearGradient id="alu" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#F4F6F9"/><stop offset="1" stop-color="#D0D6DF"/></linearGradient>
<linearGradient id="edge" x1="0" y1="0" x2="0" y2="1"><stop offset="0.86" stop-color="#A3ACB8"/><stop offset="1" stop-color="#666F7C"/></linearGradient>
<linearGradient id="cap" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#FFFFFF"/><stop offset="1" stop-color="#EBEEF3"/></linearGradient>
<linearGradient id="tooth" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#FFFEFB"/><stop offset="1" stop-color="#E3DACA"/></linearGradient>
<filter id="rimblur"><feGaussianBlur stdDeviation="1.4"/></filter>
<filter id="blur6" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="6"/></filter>
<filter id="soft3"><feGaussianBlur stdDeviation="3"/></filter>
<radialGradient id="nose" cx="0.38" cy="0.28" r="0.9">
  <stop offset="0" stop-color="#555B66"/><stop offset="0.4" stop-color="#202329"/><stop offset="1" stop-color="#08090C"/></radialGradient>
'''
HX = f'rotate({TILT} 512 580)'

# ---------------- shape masks (design coords) ----------------
EAR_L = "M282 430 C268 320 282 210 318 128 C328 106 350 104 366 120 C420 172 466 240 486 318 Z"
# right ear flops outward a bit (derp)
EAR_R = "M742 430 C756 320 742 210 706 128 C696 106 674 104 658 120 C604 172 558 240 538 318 Z"
EAR_R_X = "rotate(40 610 330)"
EARIN_L = "M318 372 C312 290 322 214 344 162 C382 200 418 254 440 316 Z"
EARIN_R = "M706 372 C712 290 702 214 680 162 C642 200 606 254 584 316 Z"
HEAD = ("M512 250 C660 250 768 334 792 470 C806 560 838 640 790 746 C752 760 726 790 716 824 C664 870 594 888 512 888 "
        "C430 888 360 870 308 824 C298 790 272 760 234 746 C186 640 218 560 232 470 C256 334 364 250 512 250 Z")
MASK = ("M512 556 C500 482 474 432 424 420 C356 404 284 448 258 528 C232 620 240 690 248 714 C292 716 320 754 324 806 "
        "C372 852 440 872 512 872 C584 872 652 852 700 806 C704 754 732 716 776 714 C784 690 792 620 766 528 "
        "C740 448 668 404 600 420 C550 432 524 482 512 556 Z")
def layer(body, xf=HX):
    return render(svg(f'<g transform="{xf}">{body}</g>'))
m_earL = layer(f'<path d="{EAR_L}" fill="#000"/>')
m_earR = layer(f'<g transform="{EAR_R_X}"><path d="{EAR_R}" fill="#000"/></g>')
m_earIn = layer(f'<path d="{EARIN_L}" fill="#000"/><g transform="{EAR_R_X}"><path d="{EARIN_R}" fill="#000"/></g>')
m_head = layer(f'<path d="{HEAD}" fill="#000"/>')
m_mask = layer(f'<path d="{MASK}" fill="#000"/>'
               '<ellipse cx="404" cy="384" rx="42" ry="22" fill="#000" transform="rotate(-20 404 384)"/>'
               '<ellipse cx="618" cy="394" rx="40" ry="20" fill="#000" transform="rotate(6 618 394)"/>'
               '<path d="M430 790 C446 846 480 866 512 866 C544 866 578 846 594 790 Z" fill="#000"/>')

def alpha(im): return np.asarray(im.split()[3], dtype=np.float32) / 255.0
def soft(a, r): return np.asarray(Image.fromarray((a*255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(r)), dtype=np.float32)/255.0

A_ears = np.maximum(alpha(m_earL), alpha(m_earR))
A_head = alpha(m_head)
A_dog = np.maximum(A_ears, A_head)
A_white = soft(alpha(m_mask), 7*K) * A_head
A_in = soft(alpha(m_earIn), 4*K) * A_ears

yy, xx = np.mgrid[0:S, 0:S].astype(np.float32) / K   # design coords
# rotate design coords back into the head's own frame for lighting
t = math.radians(-TILT)
hx = (xx-512)*math.cos(t) - (yy-580)*math.sin(t) + 512
hy = (xx-512)*math.sin(t) + (yy-580)*math.cos(t) + 580

dark_top = np.array([88, 98, 112]); dark_bot = np.array([40, 45, 54])
g = np.clip((hy-250)/600, 0, 1)[..., None]
dark = dark_top*(1-g) + dark_bot*g
white = np.array([246, 247, 249]) - (np.clip((hy-560)/360, 0, 1)[..., None]*np.array([30, 26, 20]))
earin = np.array([232, 222, 216])
base = dark*(1-A_white[..., None]) + white*A_white[..., None]
base = base*(1-A_in[..., None]) + earin*A_in[..., None]
# soft light from top-left, occlusion low
light = 1 + 0.10*np.clip((560-hy)/300, -1, 1) + 0.06*np.clip((512-hx)/300, -1, 1)
base = np.clip(base*light[..., None], 0, 255)
# occlusion toward the silhouette edge, and a darker cup deep in each ear
edge = soft(A_dog, 26*K)
base *= (0.78 + 0.22*np.clip((edge-0.5)*2.2, 0, 1))[..., None]
core = soft(A_in, 14*K)
pink = np.array([196, 150, 150])
base = base*(1-0.45*core[..., None]**2) + pink*(0.45*core[..., None]**2)

# ---------------- fur strokes ----------------
def direction(px, py):
    # in head frame
    qx = (px-512)*math.cos(t) - (py-580)*math.sin(t) + 512
    qy = (px-512)*math.sin(t) + (py-580)*math.cos(t) + 580
    if qy < 330 and (qx < 470 or qx > 554):    # ears: toward tips
        cx, cy = (330, 140) if qx < 512 else (690, 140)
        dx, dy = cx-qx, cy-qy
    else:
        dx, dy = qx-512, qy-560
        f = min(1, max(0, (qy-470)/90))
        ux, uy = 0.55*(qx-512), -(abs(qx-512)*0.25 + 80)       # forehead: up and back
        n1 = math.hypot(ux, uy) or 1; ux, uy = ux/n1, uy/n1
        cy_ = dy + 0.6*abs(dx) + 30                             # cheeks sweep down and out
        n2 = math.hypot(dx, cy_) or 1; vx, vy = dx/n2, cy_/n2
        sx = 1 if qx >= 512 else -1                             # at the seam, flow sideways
        mixx, mixy = (1-f)*ux + f*vx, (1-f)*uy + f*vy
        if math.hypot(mixx, mixy) < 0.5: mixx += sx*0.8
        dx, dy = mixx, mixy
    n = math.hypot(dx, dy) or 1
    dx, dy = dx/n, dy/n
    # back to canvas frame
    tt = -t
    return dx*math.cos(tt) - dy*math.sin(tt), dx*math.sin(tt) + dy*math.cos(tt)

_a=math.radians(TILT); head_c=(512+(0)*math.cos(_a)-(-50)*math.sin(_a), 580+(0)*math.sin(_a)+(-50)*math.cos(_a))
fur = Image.new("RGBA", (S, S), (0, 0, 0, 0))
d = ImageDraw.Draw(fur)
ys, xs = np.nonzero(A_dog > 0.5)
idx = np.random.choice(len(xs), 110000, replace=False)
for i in idx:
    X, Y = xs[i], ys[i]
    c = base[Y, X]
    j = np.random.normal(0, 0.12) + (0.18 if random.random() < 0.08 else 0)
    col = tuple(int(v) for v in np.clip(c*(1+j), 0, 255))
    px, py = X/K, Y/K
    dx, dy = direction(px, py)
    L = random.uniform(9, 24)*K * (0.6 if A_in[Y, X] > 0.5 else 1) * min(1, max(0.35, math.hypot(px-head_c[0], py-head_c[1])/90))
    bend = random.uniform(-0.25, 0.25)
    mx, my = X + dx*L*0.5 - dy*L*bend*0.3, Y + dy*L*0.5 + dx*L*bend*0.3
    ex, ey = X + dx*L, Y + dy*L
    w = max(1, int(random.choice((1.5, 2, 2.5))*K/1.5))
    d.line([(X, Y), (mx, my), (ex, ey)], fill=col + (200,), width=w, joint="curve")
# keep spill only outward from silhouette edges (fluffy edge), no spill onto background beyond a few px
spill = soft(A_dog, 7*K)
fa = np.asarray(fur.split()[3], dtype=np.float32)/255.0 * np.clip(spill*1.8, 0, 1)
fur.putalpha(Image.fromarray((fa*255).astype(np.uint8)))
# long guard hairs that break the silhouette at the cheeks and crown
gh = ImageDraw.Draw(fur)
ey_, ex_ = np.nonzero((A_dog > 0.3) & (A_dog < 0.9))
for i in np.random.choice(len(ex_), 2600, replace=False):
    X, Y = ex_[i], ey_[i]
    dx, dy = direction(X/K, Y/K)
    L2 = random.uniform(14, 34)*K; c = base[Y, X]*(1+np.random.normal(0, 0.1))
    gh.line([(X, Y), (X+dx*L2, Y+dy*L2)], fill=tuple(int(v) for v in np.clip(c,0,255))+(150,), width=max(1,int(K*0.8)))
base_img = Image.fromarray(base.astype(np.uint8), "RGB").convert("RGBA")
base_img.putalpha(Image.fromarray((A_dog*255).astype(np.uint8)))
dog = over(base_img, fur)

# ---------------- eyes (heterochromia), nose ----------------
def iris_svg(cx, cy, r, inner, mid, outer, gx, gy, idn):
    lines = []
    rnd = random.Random(idn)
    for k in range(90):
        a = rnd.uniform(0, 2*math.pi); r0 = r*0.42; r1 = r*rnd.uniform(0.75, 0.98)
        lines.append(f'<path d="M{cx+gx+r0*math.cos(a):.1f} {cy+gy+r0*math.sin(a):.1f} L{cx+gx+r1*math.cos(a):.1f} {cy+gy+r1*math.sin(a):.1f}" '
                     f'stroke="{rnd.choice([inner, outer, "#FFFFFF"])}" stroke-opacity="{rnd.uniform(0.15,0.45):.2f}" stroke-width="{rnd.uniform(1,2.4):.1f}"/>')
    return f'''
    <radialGradient id="ir{idn}" cx="0.5" cy="0.5" r="0.5">
      <stop offset="0.3" stop-color="{inner}"/><stop offset="0.7" stop-color="{mid}"/><stop offset="1" stop-color="{outer}"/></radialGradient>
    <circle cx="{cx+gx}" cy="{cy+gy}" r="{r}" fill="url(#ir{idn})"/>
    {''.join(lines)}
    <circle cx="{cx+gx}" cy="{cy+gy}" r="{r}" fill="none" stroke="#1A1612" stroke-opacity="0.7" stroke-width="5" filter="url(#rimblur)"/>'''

def eye(cx, cy, flip, colors, gx, gy, pupil, idn, open_=1.0, lid=0):
    s_ = -1 if flip else 1
    w = 56
    top, bot = -40*open_ + lid, 30*open_
    inner, outer = cx - s_*w, cx + s_*w
    p = (f"M{inner} {cy+6} C{inner + s_*18} {cy+top} {outer - s_*26} {cy+top-2} {outer} {cy-8} "
         f"C{outer - s_*20} {cy+bot} {inner + s_*22} {cy+bot+4} {inner} {cy+6} Z")
    icx, icy = cx+gx, cy-2+gy
    return f'''
    <clipPath id="ce{idn}"><path d="{p}"/></clipPath>
    <radialGradient id="pu{idn}" cx="0.5" cy="0.5" r="0.5"><stop offset="0.75" stop-color="#030304"/><stop offset="1" stop-color="#030304" stop-opacity="0"/></radialGradient>
    <radialGradient id="sc{idn}" cx="0.5" cy="0.6" r="0.6"><stop offset="0" stop-color="#E4DDD3"/><stop offset="1" stop-color="#9C9289"/></radialGradient>
    <path d="{p}" fill="url(#sc{idn})"/>
    <g clip-path="url(#ce{idn})">
      {iris_svg(cx, cy-2, 42, *colors, gx, gy, idn)}
      <circle cx="{icx}" cy="{icy}" r="{pupil+3}" fill="url(#pu{idn})"/>
      <path d="M{icx-30*s_} {icy+20} A34 34 0 0 0 {icx+26*s_} {icy+24}" fill="none" stroke="#FFFFFF" stroke-opacity="0.22" stroke-width="9" filter="url(#soft3)"/>
      <path d="{p}" fill="none" stroke="#000" stroke-opacity="0.55" stroke-width="30" transform="translate(0 -12)" filter="url(#soft3)"/>
    </g>
        <path d="{p}" fill="none" stroke="#0E0C0B" stroke-width="5" stroke-linejoin="round" filter="url(#rimblur)"/>
    <path d="M{icx-16} {icy-26} q9 -4 18 -1 q2 8 -2 13 q-10 1 -17 -2 q-2 -6 1 -10 Z" fill="#FFFFFF" opacity="0.88" filter="url(#rimblur)"/>
    <circle cx="{icx+15}" cy="{icy+12}" r="3" fill="#FFFFFF" opacity="0.55"/>
    <path d="M{inner + s_*16} {cy+16} C{inner + s_*40} {cy+bot+6} {outer - s_*40} {cy+bot+4} {outer - s_*10} {cy}" fill="none" stroke="#FFFFFF" stroke-opacity="0.28" stroke-width="2"/>'''

BLUE = ("#D8F3FF", "#7CC9F2", "#2C6FA6")
BROWN = ("#EAF2A4", "#6DC262", "#2A6C36")  # green eye
face = render(svg(f'<g transform="{HX}">'
    # blue eye looks up and out, brown eye looks at you: gentle wall-eye derp
    + eye(400, 494, False, BLUE, -16, -12, 13, 1, 1.18)
    + eye(622, 500, True, BROWN, 3, 6, 17, 2, 0.92, 9)
    + '</g>', DEFS))

# ---------------- keyboard ----------------
U = 62.9
rows = [
  [(1,"`"),(1,"1"),(1,"2"),(1,"3"),(1,"4"),(1,"5"),(1,"6"),(1,"7"),(1,"8"),(1,"9"),(1,"0"),(1,"-"),(1,"="),(2,"delete")],
  [(1.5,"tab"),(1,"Q"),(1,"W"),(1,"E"),(1,"R"),(1,"T"),(1,"Y"),(1,"U"),(1,"I"),(1,"O"),(1,"P"),(1,"["),(1,"]"),(1.5,"\\")],
  [(1.75,"caps"),(1,"A"),(1,"S"),(1,"D"),(1,"F"),(1,"G"),(1,"H"),(1,"J"),(1,"K" if not POP else None),(1,"L"),(1,";"),(1,"'"),(2.25,"return")],
  [(2.25,"shift"),(1,"Z"),(1,"X"),(1,"C"),(1,"V"),(1,"B"),(1,"N"),(1,"M"),(1,","),(1,"."),(1,"/"),(2.75,"shift")],
  [(1,"fn"),(1,"⌃"),(1,"⌥"),(1.25,"⌘"),(5.75,""),(1.25,"⌘"),(1,"⌥"),(1,"◀"),(1,"▼"),(1,"▶")],
]
def esc(x): return x.replace("&","&amp;").replace("<","&lt;")
keys=[]; x0,y0,gap=28,26,7
for r,row in enumerate(rows):
    x=x0
    for w,label in row:
        kw,kh=w*U-gap,U-gap; ky=y0+r*U; kx=x+gap/2
        if label is None:   # missing keycap: show the switch stem
            keys.append(f'<rect x="{kx+6:.1f}" y="{ky+gap/2+6:.1f}" width="{kw-12:.1f}" height="{kh-12:.1f}" rx="6" fill="#59616D"/>'
                        f'<rect x="{kx+kw/2-9:.1f}" y="{ky+gap/2+kh/2-9:.1f}" width="18" height="18" rx="3" fill="#E7EAEF"/>')
            x+=w*U; continue
        keys.append(f'<rect x="{kx:.1f}" y="{ky+gap/2+6:.1f}" width="{kw:.1f}" height="{kh:.1f}" rx="10" fill="#8C96A4"/>')
        keys.append(f'<rect x="{kx:.1f}" y="{ky+gap/2:.1f}" width="{kw:.1f}" height="{kh:.1f}" rx="10" fill="url(#cap)"/>')
        if label:
            if len(label)>1 and label.isalpha():
                keys.append(f'<text x="{kx+10:.1f}" y="{ky+gap/2+kh-12:.1f}" font-family="Inter" font-size="15" fill="#5B6472">{esc(label)}</text>')
            else:
                keys.append(f'<text x="{kx+kw/2:.1f}" y="{ky+gap/2+kh/2+8:.1f}" font-family="Inter" font-weight="500" font-size="22" text-anchor="middle" fill="#474F5C">{esc(label)}</text>')
        x+=w*U
KB_W,KB_H=1000,371
kb_flat=f'''<rect x="0" y="44" width="{KB_W}" height="{KB_H}" rx="34" fill="url(#edge)"/>
<rect x="0" y="0" width="{KB_W}" height="{KB_H}" rx="34" fill="url(#alu)"/>
<rect x="15" y="15" width="{KB_W-30}" height="{KB_H-30}" rx="22" fill="#BDC5D0"/>{''.join(keys)}
<rect x="1.5" y="1.5" width="{KB_W-3}" height="{KB_H-3}" rx="33" fill="none" stroke="#FFFFFF" stroke-opacity="0.8" stroke-width="3"/>'''
SX,SY,KCX,KCY=0.8,0.42,506,748
kb_xf=f'translate({KCX} {KCY}) rotate({KANG}) scale({SX} {SY}) translate({-KB_W/2} {-KB_H/2})'
keyboard=render(svg(f'<g transform="{kb_xf}">{kb_flat}</g>',DEFS))
def kb_pt(fx,fy):
    x,y=(fx-KB_W/2)*SX,(fy-KB_H/2)*SY; a=math.radians(KANG)
    return KCX+x*math.cos(a)-y*math.sin(a), KCY+x*math.sin(a)+y*math.cos(a)

# ---------------- upper jaw (muzzle) over the keyboard ----------------
L=kb_pt(290,70); R=kb_pt(710,70); C=kb_pt(500,112); LI=kb_pt(380,108); RI=kb_pt(620,108)
# nose position follows the head tilt
def head_pt(x, y):
    a = math.radians(TILT)
    return 512+(x-512)*math.cos(a)-(y-580)*math.sin(a), 580+(x-512)*math.sin(a)+(y-580)*math.cos(a)
NX, NY = head_pt(512, 632)
TOPL = head_pt(420, 548); TOPR = head_pt(604, 548); TOPC = head_pt(512, 536)
MUZ = (f"M{L[0]-14:.0f} {L[1]-60:.0f} C{L[0]-10:.0f} {L[1]-150:.0f} {TOPL[0]:.0f} {TOPL[1]:.0f} {TOPC[0]:.0f} {TOPC[1]:.0f} "
       f"C{TOPR[0]:.0f} {TOPR[1]:.0f} {R[0]+10:.0f} {R[1]-150:.0f} {R[0]+14:.0f} {R[1]-60:.0f} "
       f"C{R[0]+12:.0f} {R[1]-20:.0f} {R[0]+4:.0f} {R[1]:.0f} {R[0]:.0f} {R[1]:.0f} "
       f"C{RI[0]:.0f} {RI[1]:.0f} {C[0]+50:.0f} {C[1]:.0f} {C[0]:.0f} {C[1]:.0f} "
       f"C{C[0]-50:.0f} {C[1]:.0f} {LI[0]:.0f} {LI[1]:.0f} {L[0]:.0f} {L[1]:.0f} "
       f"C{L[0]-4:.0f} {L[1]:.0f} {L[0]-12:.0f} {L[1]-20:.0f} {L[0]-14:.0f} {L[1]-60:.0f} Z")
m_muz = render(svg(f'<path d="{MUZ}" fill="#000"/>'))
A_hard = alpha(m_muz)
sh = int(46*K)
below = np.zeros_like(A_hard); below[:-sh] = A_hard[sh:]
wb = soft(np.clip(A_hard*(1-below), 0, 1), 12*K)
wb = np.clip(wb*2.2, 0, 1)
A_m = A_hard*wb + soft(A_hard, 24*K)*A_hard*(1-wb) + soft(A_hard, 24*K)*(1-A_hard)*(1-wb)*0.9
A_m = np.clip(A_m, 0, 1)
mb = np.array([247, 248, 250]) - np.clip((yy-560)/200, 0, 1)[..., None]*np.array([26, 22, 18])
mb = mb * (1 - 0.03*np.clip(np.hypot(xx-NX, yy-(NY+20))/220, 0, 1) - 0.07*np.clip(np.abs(xx-NX)/190, 0, 1)**2)[..., None]
muz_img = Image.fromarray(np.clip(mb,0,255).astype(np.uint8), "RGB").convert("RGBA")
muz_img.putalpha(Image.fromarray((A_m*255).astype(np.uint8)))
mf = Image.new("RGBA", (S, S), (240,242,244,0)); md = ImageDraw.Draw(mf)
ys2, xs2 = np.nonzero(A_m > 0.5)
for i in np.random.choice(len(xs2), 14000, replace=False):
    X, Y = xs2[i], ys2[i]; px, py = X/K, Y/K
    dx, dy = px-NX, py-(NY-10); n = math.hypot(dx, dy) or 1; dx, dy = dx/n, dy/n
    c = mb[Y, X]*(1+np.random.normal(0, 0.05)); col = tuple(int(v) for v in np.clip(c,0,255))
    Lh = random.uniform(4, 9)*K
    md.line([(X, Y), (X+dx*Lh, Y+dy*Lh)], fill=col+(120,), width=max(1,int(K)))
mf = mf.filter(ImageFilter.GaussianBlur(0.6*K))
mfa = np.asarray(mf.split()[3], dtype=np.float32)/255.0 * A_m
mf.putalpha(Image.fromarray((mfa*255).astype(np.uint8)))
muzzle = over(muz_img, mf)

def fang(pt):
    px,py=pt
    return (f'<path d="M{px-15:.0f} {py-6:.0f} C{px-12:.0f} {py+12:.0f} {px-4:.0f} {py+27:.0f} {px+2:.0f} {py+33:.0f} '
            f'C{px+6:.0f} {py+24:.0f} {px+13:.0f} {py+11:.0f} {px+15:.0f} {py-6:.0f} Z" fill="url(#tooth)" stroke="#8E8676" stroke-width="1.6"/>')
fa=kb_pt(392,128); fb=kb_pt(608,128)
details = render(svg(f'''
<path d="M{L[0]-6:.0f} {L[1]-14:.0f} C{L[0]-2:.0f} {L[1]+2:.0f} {L[0]+4:.0f} {L[1]+2:.0f} {L[0]+6:.0f} {L[1]+2:.0f}
         C{LI[0]:.0f} {LI[1]+2:.0f} {C[0]-50:.0f} {C[1]+2:.0f} {C[0]:.0f} {C[1]+2:.0f}
         C{C[0]+50:.0f} {C[1]+2:.0f} {RI[0]:.0f} {RI[1]+2:.0f} {R[0]-6:.0f} {R[1]+2:.0f}
         C{R[0]-4:.0f} {R[1]+2:.0f} {R[0]+2:.0f} {R[1]+2:.0f} {R[0]+6:.0f} {R[1]-14:.0f}" transform="translate(0 9)" fill="none" stroke="#0A1430" stroke-opacity="0.35" stroke-width="16" stroke-linecap="round" filter="url(#blur6)"/><path d="M{L[0]-6:.0f} {L[1]-14:.0f} C{L[0]-2:.0f} {L[1]+2:.0f} {L[0]+4:.0f} {L[1]+2:.0f} {L[0]+6:.0f} {L[1]+2:.0f}
         C{LI[0]:.0f} {LI[1]+2:.0f} {C[0]-50:.0f} {C[1]+2:.0f} {C[0]:.0f} {C[1]+2:.0f}
         C{C[0]+50:.0f} {C[1]+2:.0f} {RI[0]:.0f} {RI[1]+2:.0f} {R[0]-6:.0f} {R[1]+2:.0f}
         C{R[0]-4:.0f} {R[1]+2:.0f} {R[0]+2:.0f} {R[1]+2:.0f} {R[0]+6:.0f} {R[1]-14:.0f}" fill="none" stroke="#1C1917" stroke-width="6" stroke-linecap="round" filter="url(#rimblur)"/>
<linearGradient id="ph" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#4A4644" stop-opacity="0.8"/><stop offset="1" stop-color="#4A4644" stop-opacity="0"/></linearGradient><path d="M{NX-3:.0f} {NY+34:.0f} L{NX+3:.0f} {NY+34:.0f} L{(NX+C[0])/2+2:.0f} {(NY+C[1])/2+10:.0f} L{(NX+C[0])/2-2:.0f} {(NY+C[1])/2+10:.0f} Z" fill="url(#ph)" filter="url(#rimblur)"/>
<g transform="translate({NX:.0f} {NY:.0f}) rotate({TILT}) scale(0.84)">
  <path d="M0 -44 C50 -44 78 -32 76 -8 C72 20 36 42 0 46 C-36 42 -72 20 -76 -8 C-78 -32 -50 -44 0 -44 Z" fill="url(#nose)"/>
  <path d="M-52 -4 C-66 4 -60 24 -40 22 C-30 20 -26 12 -32 6 C-38 2 -42 -6 -52 -4 Z" fill="#000" opacity="0.92"/>
  <path d="M52 -4 C66 4 60 24 40 22 C30 20 26 12 32 6 C38 2 42 -6 52 -4 Z" fill="#000" opacity="0.92"/>
  <path d="M-30 -34 C-14 -40 12 -40 26 -34 C10 -28 -14 -28 -30 -34 Z" fill="#FFFFFF" opacity="0.30" filter="url(#soft3)"/>
  <path d="M0 14 C-2 26 -1 38 0 46" stroke="#000" stroke-width="4" fill="none" opacity="0.7"/>
</g>
{fang(fa)}{fang(fb)}
<g fill="none" stroke-linecap="round" filter="url(#rimblur)">
  <path d="M{L[0]+40:.0f} {L[1]-70:.0f} Q{L[0]-60:.0f} {L[1]-110:.0f} {L[0]-160:.0f} {L[1]-90:.0f}" stroke="#F4F6F8" stroke-opacity="0.75" stroke-width="2.2"/>
  <path d="M{L[0]+44:.0f} {L[1]-56:.0f} Q{L[0]-50:.0f} {L[1]-74:.0f} {L[0]-150:.0f} {L[1]-40:.0f}" stroke="#F4F6F8" stroke-opacity="0.7" stroke-width="2"/>
  <path d="M{L[0]+48:.0f} {L[1]-44:.0f} Q{L[0]-30:.0f} {L[1]-40:.0f} {L[0]-120:.0f} {L[1]+6:.0f}" stroke="#F4F6F8" stroke-opacity="0.6" stroke-width="1.8"/>
  <path d="M{R[0]-40:.0f} {R[1]-70:.0f} Q{R[0]+60:.0f} {R[1]-112:.0f} {R[0]+164:.0f} {R[1]-96:.0f}" stroke="#F4F6F8" stroke-opacity="0.75" stroke-width="2.2"/>
  <path d="M{R[0]-44:.0f} {R[1]-56:.0f} Q{R[0]+52:.0f} {R[1]-74:.0f} {R[0]+156:.0f} {R[1]-46:.0f}" stroke="#F4F6F8" stroke-opacity="0.7" stroke-width="2"/>
  <path d="M{R[0]-48:.0f} {R[1]-44:.0f} Q{R[0]+30:.0f} {R[1]-38:.0f} {R[0]+124:.0f} {R[1]+2:.0f}" stroke="#F4F6F8" stroke-opacity="0.6" stroke-width="1.8"/>
</g>''', DEFS))
# nose leather texture
nz = (np.random.rand(S, S) * 40).astype(np.uint8)
nmask = details.split()[3]

bg = render(svg('<rect width="1024" height="1024" fill="url(#bg)"/>', DEFS))
img = bg
img = over(img, shadow(dog, 30, 0.55, 0, 24))
img = over(img, dog)
img = over(img, face)
img = over(img, shadow(keyboard, 14, 0.55, 0, 22))
img = over(img, keyboard)
img = over(img, shadow(muzzle, 9, 0.30, 0, 8))
img = over(img, muzzle)
img = over(img, details)
nose_m = render(svg(f'<g transform="translate({NX:.0f} {NY:.0f}) rotate({TILT}) scale(0.84)"><path d="M0 -44 C50 -44 78 -32 76 -8 C72 20 36 42 0 46 C-36 42 -72 20 -76 -8 C-78 -32 -50 -44 0 -44 Z" fill="#000"/></g>'))
nm = alpha(nose_m)
cells = Image.fromarray((np.random.rand(S//6, S//6)*255).astype(np.uint8)).resize((S, S), Image.NEAREST).filter(ImageFilter.GaussianBlur(1.6*K))
tex = (np.asarray(cells, dtype=np.float32)/255.0 - 0.5)
arr = np.asarray(img, dtype=np.float32)
arr[..., :3] = np.clip(arr[..., :3] * (1 + 0.55*tex*nm)[..., None] + (14*tex*nm)[..., None], 0, 255)
img = Image.fromarray(arr.astype(np.uint8), "RGBA")
if POP:
    cap = render(svg('''<g transform="translate(846 250) rotate(20)">
      <rect x="-42" y="-34" width="84" height="84" rx="14" fill="#8C96A4"/>
      <rect x="-42" y="-44" width="84" height="80" rx="14" fill="url(#cap)"/>
      <text x="0" y="12" font-family="Inter" font-weight="600" font-size="40" text-anchor="middle" fill="#474F5C">K</text></g>
      <g stroke="#FFFFFF" stroke-opacity="0.7" stroke-width="7" stroke-linecap="round" fill="none">
      <path d="M760 330 Q778 314 784 300"/><path d="M744 312 Q758 296 762 284"/></g>''', DEFS))
    img = over(img, shadow(cap, 10, 0.45, 0, 14)); img = over(img, cap)
final = img.convert("RGB").resize((1024, 1024), Image.LANCZOS)
final.save(OUT)
sheet = Image.new("RGB", (1400, 1024), (242, 242, 247)); sheet.paste(final, (0, 0))
for size, y0 in ((180, 120), (120, 420), (60, 640)):
    sm = final.resize((size, size), Image.LANCZOS); m = Image.new("L", (size, size), 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, size-1, size-1], radius=int(size*0.225), fill=255)
    sheet.paste(sm, (1110+(180-size)//2, y0), m)
sheet.save(OUT.replace(".png", "-preview.png")); print("ok", OUT)
