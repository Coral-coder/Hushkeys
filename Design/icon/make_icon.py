import sys, io, math
import cairosvg
from PIL import Image, ImageFilter, ImageDraw

W = 1024
OUT = sys.argv[1]
POP = "pop" in sys.argv
EYES = sys.argv[2] if len(sys.argv) > 2 else "open"     # open | happy
TILT = float(sys.argv[3]) if len(sys.argv) > 3 else -5   # head tilt
KANG = float(sys.argv[4]) if len(sys.argv) > 4 else 4    # keyboard tilt

def svg(body, defs=""):
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{W}" viewBox="0 0 {W} {W}"><defs>{defs}</defs>{body}</svg>'
def render(s):
    return Image.open(io.BytesIO(cairosvg.svg2png(bytestring=s.encode(), output_width=W, output_height=W))).convert("RGBA")
def shadow(layer, blur, opacity, dx=0, dy=0, color=(6, 12, 28)):
    a = layer.split()[3].point(lambda v: int(v * opacity)).filter(ImageFilter.GaussianBlur(blur))
    sh = Image.new("RGBA", layer.size, color + (0,)); sh.putalpha(a)
    out = Image.new("RGBA", layer.size, (0, 0, 0, 0)); out.paste(sh, (dx, dy), sh); return out
over = Image.alpha_composite

DEFS = '''
<radialGradient id="bg" cx="0.5" cy="0.36" r="0.8">
  <stop offset="0" stop-color="#4A9BEA"/><stop offset="0.55" stop-color="#1F5FB8"/><stop offset="1" stop-color="#0B2860"/></radialGradient>
<linearGradient id="fur" x1="0" y1="0" x2="0" y2="1">
  <stop offset="0" stop-color="#55606F"/><stop offset="0.6" stop-color="#3A424F"/><stop offset="1" stop-color="#2A3039"/></linearGradient>
<linearGradient id="earBack" x1="0" y1="0" x2="0" y2="1">
  <stop offset="0" stop-color="#5E6A7A"/><stop offset="1" stop-color="#3A424F"/></linearGradient>
<linearGradient id="earIn" x1="0" y1="0" x2="0" y2="1">
  <stop offset="0" stop-color="#B89794"/><stop offset="0.6" stop-color="#E7CFCB"/><stop offset="1" stop-color="#F4E6E3"/></linearGradient>
<radialGradient id="mask" cx="0.5" cy="0.3" r="0.8">
  <stop offset="0" stop-color="#FFFFFF"/><stop offset="0.65" stop-color="#F1F4F8"/><stop offset="1" stop-color="#CBD3DE"/></radialGradient>
<radialGradient id="muz" cx="0.5" cy="0.25" r="0.85">
  <stop offset="0" stop-color="#FFFFFF"/><stop offset="0.7" stop-color="#F3F6F9"/><stop offset="1" stop-color="#D6DDE6"/></radialGradient>
<radialGradient id="iris" cx="0.42" cy="0.38" r="0.62">
  <stop offset="0" stop-color="#DDF5FF"/><stop offset="0.4" stop-color="#7FD0F8"/><stop offset="0.85" stop-color="#2E86C8"/><stop offset="1" stop-color="#1B5C93"/></radialGradient>
<radialGradient id="nose" cx="0.38" cy="0.28" r="0.85">
  <stop offset="0" stop-color="#5A616E"/><stop offset="0.45" stop-color="#1C2028"/><stop offset="1" stop-color="#090B0F"/></radialGradient>
<linearGradient id="stripe" x1="0" y1="0" x2="0" y2="1">
  <stop offset="0" stop-color="#2A3039" stop-opacity="0.0"/><stop offset="0.3" stop-color="#2A3039" stop-opacity="0.55"/><stop offset="1" stop-color="#2A3039" stop-opacity="0"/></linearGradient>
<linearGradient id="alu" x1="0" y1="0" x2="0" y2="1">
  <stop offset="0" stop-color="#F4F6F9"/><stop offset="1" stop-color="#D2D8E0"/></linearGradient>
<linearGradient id="edge" x1="0" y1="0" x2="0" y2="1">
  <stop offset="0.86" stop-color="#A3ACB8"/><stop offset="1" stop-color="#6A7380"/></linearGradient>
<linearGradient id="cap" x1="0" y1="0" x2="0" y2="1">
  <stop offset="0" stop-color="#FFFFFF"/><stop offset="1" stop-color="#ECEFF4"/></linearGradient>
<linearGradient id="tooth" x1="0" y1="0" x2="0" y2="1">
  <stop offset="0" stop-color="#FFFFFF"/><stop offset="1" stop-color="#E8E2D6"/></linearGradient>
'''

def eye(cx, cy, flip, style):
    s = -1 if flip else 1
    w = 60
    if style == "happy":
        top = -40; bot = -2      # lower lid pushed up: pleased squint
    else:
        top = -38; bot = 26
    inner, outer = cx - s*w, cx + s*w
    p = (f"M{inner} {cy+4} C{inner + s*22} {cy+top} {outer - s*30} {cy+top-2} {outer} {cy-12} "
         f"C{outer - s*24} {cy+bot} {inner + s*26} {cy+bot+4} {inner} {cy+4} Z")
    icx = cx
    lid = f'<path d="{p}" fill="none" stroke="#0E1117" stroke-width="13" stroke-linejoin="round"/>'
    return f'''
    <clipPath id="c{cx}"><path d="{p}"/></clipPath>
    <path d="{p}" fill="#F4F7FA"/>
    <g clip-path="url(#c{cx})">
      <circle cx="{icx}" cy="{cy-6}" r="42" fill="url(#iris)"/>
      <circle cx="{icx}" cy="{cy-6}" r="42" fill="none" stroke="#164C7E" stroke-width="5"/>
      <circle cx="{icx}" cy="{cy-6}" r="16" fill="#05070A"/>
      <path d="{p}" fill="none" stroke="#0E1117" stroke-opacity="0.18" stroke-width="26" transform="translate(0 -10)"/>
    </g>
    {lid}
    <circle cx="{icx - 12}" cy="{cy-18}" r="8.5" fill="#FFFFFF"/>
    <circle cx="{icx + 10}" cy="{cy+4}" r="3.5" fill="#FFFFFF" opacity="0.75"/>'''

# ---------- dog (behind keyboard) ----------
HX = f'rotate({TILT} 512 560)'
dog_back = f'''<g transform="{HX}">
<!-- ears -->
<path d="M282 430 C268 320 282 210 318 128 C328 106 350 104 366 120 C420 172 466 240 486 318 Z" fill="url(#earBack)"/>
<path d="M742 430 C756 320 742 210 706 128 C696 106 674 104 658 120 C604 172 558 240 538 318 Z" fill="url(#earBack)"/>
<path d="M318 372 C312 290 322 214 344 162 C382 200 418 254 440 316 Z" fill="url(#earIn)"/>
<path d="M706 372 C712 290 702 214 680 162 C642 200 606 254 584 316 Z" fill="url(#earIn)"/>
<!-- head: rounded skull, full cheeks with soft ruff points -->
<path d="M512 250 C660 250 768 334 792 470 C806 560 838 640 790 746
         C752 760 726 790 716 824 C664 870 594 888 512 888 C430 888 360 870 308 824 C298 790 272 760 234 746
         C186 640 218 560 232 470 C256 334 364 250 512 250 Z" fill="url(#fur)"/>
<!-- white mask: classic husky goggles + dark cap -->
<path d="M512 556 C500 482 474 432 424 420 C356 404 284 448 258 528 C232 620 240 690 248 714
         C292 716 320 754 324 806 C372 852 440 872 512 872 C584 872 652 852 700 806 C704 754 732 716 776 714
         C784 690 792 620 766 528 C740 448 668 404 600 420 C550 432 524 482 512 556 Z" fill="url(#mask)"/>
<path d="M512 270 C530 330 532 400 512 470 C492 400 494 330 512 270 Z" fill="url(#stripe)"/>
<!-- brow spots (slightly raised, gives the cheeky look) -->
<ellipse cx="408" cy="386" rx="40" ry="21" fill="url(#mask)" transform="rotate(-16 408 386)"/>
<ellipse cx="616" cy="392" rx="40" ry="21" fill="url(#mask)" transform="rotate(8 616 392)"/>
{eye(404, 494, False, EYES)}
{eye(620, 494, True, EYES)}
<!-- chin below the keyboard -->
<path d="M430 790 C446 846 480 866 512 866 C544 866 578 846 594 790 Z" fill="#E6EBF1"/>
</g>'''
dog = render(svg(dog_back, DEFS))

# ---------- keyboard ----------
U = 62.9
rows = [
  [(1,"`"),(1,"1"),(1,"2"),(1,"3"),(1,"4"),(1,"5"),(1,"6"),(1,"7"),(1,"8"),(1,"9"),(1,"0"),(1,"-"),(1,"="),(2,"delete")],
  [(1.5,"tab"),(1,"Q"),(1,"W"),(1,"E"),(1,"R"),(1,"T"),(1,"Y"),(1,"U"),(1,"I"),(1,"O"),(1,"P"),(1,"["),(1,"]"),(1.5,"\\")],
  [(1.75,"caps"),(1,"A"),(1,"S"),(1,"D"),(1,"F"),(1,"G"),(1,"H"),(1,"J"),(1,"K"),(1,"L"),(1,";"),(1,"'"),(2.25,"return")],
  [(2.25,"shift"),(1,"Z"),(1,"X"),(1,"C"),(1,"V"),(1,"B"),(1,"N"),(1,"M"),(1,","),(1,"."),(1,"/"),(2.75,"shift")],
  [(1,"fn"),(1,"⌃"),(1,"⌥"),(1.25,"⌘"),(5.75,""),(1.25,"⌘"),(1,"⌥"),(1,"◀"),(1,"▼"),(1,"▶")],
]
def esc(t): return t.replace("&","&amp;").replace("<","&lt;")
keys=[]; x0,y0,gap=28,26,7
for r,row in enumerate(rows):
    x=x0
    for w,label in row:
        kw,kh=w*U-gap,U-gap; ky=y0+r*U; kx=x+gap/2
        keys.append(f'<rect x="{kx:.1f}" y="{ky+gap/2+6:.1f}" width="{kw:.1f}" height="{kh:.1f}" rx="10" fill="#8F99A7"/>')
        keys.append(f'<rect x="{kx:.1f}" y="{ky+gap/2:.1f}" width="{kw:.1f}" height="{kh:.1f}" rx="10" fill="url(#cap)"/>')
        if label:
            if len(label)>1 and label.isalpha():
                keys.append(f'<text x="{kx+10:.1f}" y="{ky+gap/2+kh-12:.1f}" font-family="Inter" font-size="15" fill="#5B6472">{esc(label)}</text>')
            else:
                keys.append(f'<text x="{kx+kw/2:.1f}" y="{ky+gap/2+kh/2+8:.1f}" font-family="Inter" font-weight="500" font-size="22" text-anchor="middle" fill="#474F5C">{esc(label)}</text>')
        x+=w*U
KB_W,KB_H=1000,371
kb_flat=f'''
<rect x="0" y="44" width="{KB_W}" height="{KB_H}" rx="34" fill="url(#edge)"/>
<rect x="0" y="0" width="{KB_W}" height="{KB_H}" rx="34" fill="url(#alu)"/>
<rect x="15" y="15" width="{KB_W-30}" height="{KB_H-30}" rx="22" fill="#BFC7D2"/>
{''.join(keys)}
<rect x="1.5" y="1.5" width="{KB_W-3}" height="{KB_H-3}" rx="33" fill="none" stroke="#FFFFFF" stroke-opacity="0.8" stroke-width="3"/>'''
SX,SY,KCX,KCY=0.8,0.42,512,742
kb_xf=f'translate({KCX} {KCY}) rotate({KANG}) scale({SX} {SY}) translate({-KB_W/2} {-KB_H/2})'
keyboard=render(svg(f'<g transform="{kb_xf}">{kb_flat}</g>',DEFS))
def kb_pt(fx,fy):
    x,y=(fx-KB_W/2)*SX,(fy-KB_H/2)*SY; a=math.radians(KANG)
    return KCX+x*math.cos(a)-y*math.sin(a), KCY+x*math.sin(a)+y*math.cos(a)

# ---------- upper jaw over the keyboard: muzzle, nose, lip, fangs ----------
# Lip follows the keyboard: corners at the back edge, centre a third of the way in.
L=kb_pt(300,40); R=kb_pt(700,40); C=kb_pt(500,150)
LI=kb_pt(380,120); RI=kb_pt(620,120)
muzzle=f'''
<path d="M{L[0]-14:.0f} {L[1]-70:.0f} C{L[0]-8:.0f} {L[1]-170:.0f} {440} {540} {512} {540} C{584} {540} {R[0]+8:.0f} {R[1]-170:.0f} {R[0]+14:.0f} {R[1]-70:.0f}
         C{R[0]+12:.0f} {R[1]-20:.0f} {R[0]+4:.0f} {R[1]:.0f} {R[0]:.0f} {R[1]:.0f}
         C{RI[0]:.0f} {RI[1]:.0f} {C[0]+50:.0f} {C[1]:.0f} {C[0]:.0f} {C[1]:.0f}
         C{C[0]-50:.0f} {C[1]:.0f} {LI[0]:.0f} {LI[1]:.0f} {L[0]:.0f} {L[1]:.0f}
         C{L[0]-4:.0f} {L[1]:.0f} {L[0]-12:.0f} {L[1]-20:.0f} {L[0]-14:.0f} {L[1]-70:.0f} Z" fill="url(#muz)"/>
<path d="M{L[0]-6:.0f} {L[1]-16:.0f} C{L[0]-2:.0f} {L[1]+2:.0f} {L[0]+4:.0f} {L[1]+2:.0f} {L[0]+6:.0f} {L[1]+2:.0f}
         C{LI[0]:.0f} {LI[1]+2:.0f} {C[0]-50:.0f} {C[1]+2:.0f} {C[0]:.0f} {C[1]+2:.0f}
         C{C[0]+50:.0f} {C[1]+2:.0f} {RI[0]:.0f} {RI[1]+2:.0f} {R[0]-6:.0f} {R[1]+2:.0f}
         C{R[0]-4:.0f} {R[1]+2:.0f} {R[0]+2:.0f} {R[1]+2:.0f} {R[0]+6:.0f} {R[1]-16:.0f}" fill="none" stroke="#1C2129" stroke-width="9" stroke-linecap="round"/>
<path d="M512 664 C510 690 512 {C[1]-30:.0f} {C[0]:.0f} {C[1]:.0f}" fill="none" stroke="#1C2129" stroke-width="7" stroke-linecap="round"/>
<g transform="translate(512 636) scale(0.84) translate(-512 -636)"><path d="M512 592 C562 592 590 604 588 628 C584 656 548 676 512 680 C476 676 440 656 436 628 C434 604 462 592 512 592 Z" fill="url(#nose)"/>
<ellipse cx="490" cy="607" rx="24" ry="9" fill="#FFFFFF" opacity="0.32"/>
<path d="M478 648 Q470 655 467 646" stroke="#000" stroke-width="5" fill="none" opacity="0.55"/>
<path d="M546 648 Q554 655 557 646" stroke="#000" stroke-width="5" fill="none" opacity="0.55"/></g>
'''
def fang(t):
    px,py=t
    return (f'<path d="M{px-16:.0f} {py-6:.0f} C{px-13:.0f} {py+14:.0f} {px-4:.0f} {py+30:.0f} {px+2:.0f} {py+36:.0f} '
            f'C{px+6:.0f} {py+26:.0f} {px+14:.0f} {py+12:.0f} {px+16:.0f} {py-6:.0f} Z" fill="url(#tooth)" stroke="#8E97A4" stroke-width="2"/>')
fa=kb_pt(392,128); fb=kb_pt(608,128)
jaw=render(svg(muzzle+fang(fa)+fang(fb),DEFS))
# mouth corners (gums) just outside the lip corners, on the keyboard
mc=render(svg(f'''
<path d="M{L[0]-2:.0f} {L[1]+2:.0f} C{L[0]-12:.0f} {L[1]-2:.0f} {L[0]-18:.0f} {L[1]-10:.0f} {L[0]-20:.0f} {L[1]-20:.0f}" fill="none" stroke="#1C2129" stroke-width="7" stroke-linecap="round"/>
<path d="M{R[0]+2:.0f} {R[1]+2:.0f} C{R[0]+12:.0f} {R[1]-2:.0f} {R[0]+18:.0f} {R[1]-10:.0f} {R[0]+20:.0f} {R[1]-20:.0f}" fill="none" stroke="#1C2129" stroke-width="7" stroke-linecap="round"/>''',DEFS))

bg=render(svg('<rect width="1024" height="1024" fill="url(#bg)"/>',DEFS))
img=bg
img=over(img,shadow(dog,28,0.5,0,24))
img=over(img,dog)
img=over(img,shadow(keyboard,14,0.55,0,22))
img=over(img,keyboard)
img=over(img,shadow(jaw,9,0.4,0,9))
img=over(img,jaw)

if POP:
    cap=render(svg('''<g transform="translate(838 258) rotate(18)">
      <path d="M-58 -30 L-34 -66 L-82 -66 Z" fill="none"/>
      <rect x="-42" y="-36" width="84" height="84" rx="14" fill="#8F99A7"/>
      <rect x="-42" y="-44" width="84" height="80" rx="14" fill="url(#cap)"/>
      <text x="0" y="12" font-family="Inter" font-weight="600" font-size="40" text-anchor="middle" fill="#474F5C">K</text></g>
      <g stroke="#FFFFFF" stroke-opacity="0.75" stroke-width="7" stroke-linecap="round" fill="none">
      <path d="M752 330 Q770 314 776 300"/><path d="M736 312 Q750 296 754 284"/></g>''',DEFS))
    img=over(img,shadow(cap,10,0.45,0,14)); img=over(img,cap)
full=img.convert("RGB"); full.save(OUT)
prev=Image.new("RGB",(1400,1024),(242,242,247)); prev.paste(full,(0,0))
for size,yy in ((180,120),(120,420),(60,640)):
    sm=full.resize((size,size),Image.LANCZOS); m=Image.new("L",(size,size),0)
    ImageDraw.Draw(m).rounded_rectangle([0,0,size-1,size-1],radius=int(size*0.225),fill=255)
    prev.paste(sm,(1110+(180-size)//2,yy),m)
prev.save(OUT.replace(".png","-preview.png")); print("ok",OUT)
