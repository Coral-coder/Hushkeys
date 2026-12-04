# Procedural iris textures (sclera, limbal ring, fibres, crypts, collarette, pupil).
import numpy as np
from PIL import Image, ImageFilter
def make_iris(path, inner, mid, outer, limbal, fleck, seed, size=1024, iris_r=0.90, pupil_r=0.27):
    rng = np.random.default_rng(seed)
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float32)
    x = (xx/(size-1))*2-1; y = (yy/(size-1))*2-1
    r = np.hypot(x, y); a = np.arctan2(y, x)
    t = np.clip((r - pupil_r)/(iris_r - pupil_r), 0, 1)
    inner, mid, outer, limbal, fleck = [np.array(c, np.float32) for c in (inner, mid, outer, limbal, fleck)]
    col = np.where((t < 0.5)[..., None], inner + (mid-inner)*(t/0.5)[..., None], mid + (outer-mid)*((t-0.5)/0.5)[..., None])
    # radial fibres: many angular frequencies, modulated along radius
    fib = np.zeros_like(r)
    for k in range(60):
        f = rng.integers(20, 160); ph = rng.uniform(0, 2*np.pi); amp = rng.uniform(0.2, 1.0)/f**0.3
        fib += amp*np.sin(f*a + ph + rng.uniform(-1.5, 1.5)*t)
    fib = fib/np.abs(fib).max()
    col = col*(1 + 0.22*fib[..., None])
    # crypts and flecks
    for _ in range(70):
        ca = rng.uniform(0, 2*np.pi); ct = rng.uniform(0.15, 0.9)
        cr = pupil_r + ct*(iris_r-pupil_r); cx, cy = cr*np.cos(ca), cr*np.sin(ca)
        s = rng.uniform(0.012, 0.03)
        g = np.exp(-(((x-cx)**2+(y-cy)**2)/(2*s*s)))
        if rng.random() < 0.6: col = col*(1-0.35*g[..., None])
        else: col = col*(1-0.5*g[..., None]) + fleck*(0.5*g[..., None])
    # collarette ring
    cr = pupil_r + 0.32*(iris_r-pupil_r) + 0.012*np.sin(9*a+1.3) + 0.008*np.sin(17*a)
    ring = np.exp(-((r-cr)**2)/(2*0.012**2))
    col = col*(1-0.12*ring[..., None]) + fleck*(0.18*ring[..., None])
    # limbal ring
    lim = np.clip((r-(iris_r-0.10))/0.10, 0, 1)**1.4
    col = col*(1-lim[..., None]) + limbal*lim[..., None]
    # sclera (dog: mostly hidden, brownish white with soft edge)
    scl = np.array([128, 112, 102], np.float32)*(1 - 0.25*np.clip(r-0.9, 0, 1)[..., None])
    sm = np.clip((r-iris_r)/0.02, 0, 1)
    col = col*(1-sm[..., None]) + scl*sm[..., None]
    # pupil with soft edge and a ragged pupillary ruff
    pr = pupil_r + 0.006*np.sin(23*a) + 0.004*np.sin(41*a+0.7)
    pm = np.clip((pr - r)/0.012 + 0.5, 0, 1)
    ruff = np.exp(-((r-pr-0.012)**2)/(2*0.007**2))
    col = col*(1-0.5*ruff[..., None])
    col = col*(1-pm[..., None]) + np.array([4, 4, 5], np.float32)*pm[..., None]
    img = Image.fromarray(np.clip(col, 0, 255).astype(np.uint8), "RGB").filter(ImageFilter.GaussianBlur(0.8))
    img.save(path)
if __name__ == "__main__":
    make_iris("/tmp/h3d/iris_blue.png", (206, 230, 246), (112, 170, 218), (50, 98, 152), (22, 36, 60), (240, 248, 255), 11)
    make_iris("/tmp/h3d/iris_green.png", (196, 170, 84), (122, 160, 70), (64, 112, 52), (26, 42, 22), (210, 196, 120), 12)
