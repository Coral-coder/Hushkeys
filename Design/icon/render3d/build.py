# Photoreal-ish 3D husky biting a keyboard, rendered in Blender Cycles.
import bpy, bmesh, math, sys, os, numpy as np
from mathutils import Vector, Matrix
from mathutils.bvhtree import BVHTree
from skimage.measure import marching_cubes
from scipy.spatial import cKDTree

A = dict(a.split("=", 1) for a in sys.argv[1:] if "=" in a)
OUT = A.get("out", "/tmp/h3d/out/r.png"); RES = int(A.get("res", 512)); SPP = int(A.get("spp", 64))
NFUR = int(A.get("nfur", 250000)); TILT = float(A.get("tilt", -10)); SEED = int(A.get("seed", 3))
rng = np.random.default_rng(SEED)
bpy.ops.wm.read_factory_settings(use_empty=True)
SC = bpy.context.scene; COL = SC.collection
def link(o): COL.objects.link(o); return o

# ---------------- materials ----------------
def nodes_mat(name):
    m = bpy.data.materials.new(name); m.use_nodes = True
    nt = m.node_tree; [nt.nodes.remove(n) for n in list(nt.nodes)]
    out = nt.nodes.new("ShaderNodeOutputMaterial"); return m, nt, out
def principled(name, color, rough=0.5, metal=0.0, spec=0.5, sss=0.0, coat=0.0, attr=None, bump=None):
    m, nt, out = nodes_mat(name); p = nt.nodes.new("ShaderNodeBsdfPrincipled")
    p.inputs["Base Color"].default_value = (*color, 1); p.inputs["Roughness"].default_value = rough
    p.inputs["Metallic"].default_value = metal; p.inputs["Coat Weight"].default_value = coat
    p.inputs["Specular IOR Level"].default_value = spec
    if sss: p.inputs["Subsurface Weight"].default_value = sss; p.inputs["Subsurface Radius"].default_value = (0.02, 0.01, 0.006)
    if attr:
        at = nt.nodes.new("ShaderNodeAttribute"); at.attribute_name = attr; nt.links.new(at.outputs["Color"], p.inputs["Base Color"])
    if bump:
        sc, st = bump
        tc = nt.nodes.new("ShaderNodeTexCoord"); v = nt.nodes.new("ShaderNodeTexVoronoi"); v.inputs["Scale"].default_value = sc
        v.feature = "DISTANCE_TO_EDGE"; nt.links.new(tc.outputs["Object"], v.inputs["Vector"])
        mr = nt.nodes.new("ShaderNodeMapRange"); mr.inputs["From Max"].default_value = 0.25
        nt.links.new(v.outputs["Distance"], mr.inputs["Value"])
        b = nt.nodes.new("ShaderNodeBump"); b.inputs["Strength"].default_value = st; b.inputs["Distance"].default_value = 0.004
        nt.links.new(mr.outputs[0], b.inputs["Height"]); nt.links.new(b.outputs["Normal"], p.inputs["Normal"])
        nt.links.new(b.outputs["Normal"], p.inputs["Coat Normal"])
    nt.links.new(p.outputs[0], out.inputs[0]); return m
def mesh_obj(name, verts, faces, mat=None, smooth=True):
    me = bpy.data.meshes.new(name); me.from_pydata([tuple(v) for v in verts], [], [tuple(f) for f in faces]); me.update()
    if smooth: me.shade_smooth()
    o = link(bpy.data.objects.new(name, me))
    if mat: me.materials.append(mat)
    return o

# ---------------- head SDF ----------------
def ell(p, c, r):
    q = (p - np.array(c, np.float32))/np.array(r, np.float32)
    k0 = np.linalg.norm(q, axis=-1); k1 = np.linalg.norm(q/np.array(r, np.float32), axis=-1)
    return k0*(k0-1)/np.maximum(k1, 1e-6)
def smin(a, b, k):
    h = np.clip(0.5+0.5*(b-a)/k, 0, 1); return b*(1-h)+a*h - k*h*(1-h)
def smax(a, b, k): return -smin(-a, -b, k)
EYE_R = float(A.get('eyer', 0.135))
EYES = {"L": np.array([-0.30, -0.52, 0.24]), "R": np.array([0.30, -0.52, 0.24])}
SHAPES = [((0, 0.30, 0.36), (0.70, 0.85, 0.58)), ((0, 0.62, -0.2), (0.8, 0.8, 0.95)),
          ((-0.41, -0.17, -0.04), (0.39, 0.5, 0.40)), ((0.41, -0.17, -0.04), (0.39, 0.5, 0.40)),
          ((0, -0.66, 0.0), (0.31, 0.42, 0.30)), ((0, -0.95, -0.06), (0.25, 0.40, 0.24)),
          ((0, -1.20, -0.08), (0.20, 0.26, 0.19)), ((0, -0.5, 0.30), (0.24, 0.26, 0.20)),
          ((-0.30, -0.45, 0.37), (0.2, 0.18, 0.12)), ((0.30, -0.45, 0.37), (0.2, 0.18, 0.12)),
          ((-0.17, -0.98, -0.30), (0.16, 0.34, 0.2)), ((0.17, -0.98, -0.30), (0.16, 0.34, 0.2)),
          ((0, -0.80, -0.44), (0.22, 0.44, 0.16)), ((0, -0.3, -0.6), (0.48, 0.5, 0.48))]
def head_sdf(p):
    d = None
    for c, r in SHAPES:
        e = ell(p, c, r); d = e if d is None else smin(d, e, 0.12)
    for k, E in EYES.items():
        d = smax(d, -ell(p, E, (EYE_R*1.12,)*3), 0.04)
    return d
h = 0.014
xs = np.arange(-1.3, 1.3, h); ys = np.arange(-1.75, 1.5, h); zs = np.arange(-1.3, 1.2, h)
G = np.stack(np.meshgrid(xs, ys, zs, indexing="ij"), -1).astype(np.float32)
D = head_sdf(G.reshape(-1, 3)).reshape(G.shape[:3]); del G
v, f, _, _ = marching_cubes(D, 0.0, spacing=(h, h, h)); v += np.array([xs[0], ys[0], zs[0]])
head = mesh_obj("Head", v, f)
md = head.modifiers.new("s", "SMOOTH"); md.factor = 0.6; md.iterations = 6

# ---------------- coat pattern ----------------
def noise3(p, s=1.0, seed=0):
    r = np.random.default_rng(seed); n = 0
    for k in range(5):
        d = r.normal(size=3); d /= np.linalg.norm(d); fr = s*(1.7**k); ph = r.uniform(0, 6.28)
        n = n + np.sin(p@d*fr*6 + ph)/(1.6**k)
    return n/2.2
def darkness(p):
    """0 = white, 1 = black, head-local coords."""
    x, y, z = p[:, 0], p[:, 1], p[:, 2]; ax = np.abs(x)
    nz = 0.035*noise3(p, 1.3, 1)
    sig = lambda v, w: 1/(1+np.exp(-v/w))
    # dark cap: above a line that sits over the brows and drops behind the eyes toward the ears
    zc = 0.35 + 0.15*np.exp(-((ax-0.28)**2)/0.007) - 0.45*np.clip(ax-0.50, 0, 1) + nz
    cap = sig(z - zc, 0.03)
    # widow's peak stripe down to the stop
    peak = np.exp(-(x/(0.05 + 0.10*np.clip(z-0.25, 0, 1)))**2) * sig(z-0.27-nz, 0.025) * sig(-0.3-y, 0.05)
    # goggle line from outer eye corner back toward the ear
    gog = 0
    for sx in (-1, 1):
        t = np.clip((sx*x - 0.40)/0.35, 0, 1)
        zl = 0.25 + 0.35*t
        gog = np.maximum(gog, np.exp(-((z - zl)/0.045)**2) * sig(sx*x-0.40, 0.03) * sig(0.85-sx*x, 0.04))
    # outer ruff greying
    ruff = 0.55*sig(ax-0.88-nz, 0.05)*sig(z+0.1, 0.1)
    back = sig(y-0.25, 0.08)*sig(z+0.35, 0.08)
    d = np.maximum.reduce([cap, peak, gog, ruff, back])
    return np.clip(d, 0, 1)

# ---------------- eyes ----------------
def img_mat(name, path, front_axis=-1):
    m, nt, out = nodes_mat(name)
    tc = nt.nodes.new("ShaderNodeTexCoord"); sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(tc.outputs["Object"], sep.inputs[0])
    def mathn(op, a, b):
        n = nt.nodes.new("ShaderNodeMath"); n.operation = op
        for i, s in enumerate((a, b)):
            if isinstance(s, (int, float)): n.inputs[i].default_value = s
            else: nt.links.new(s, n.inputs[i])
        return n.outputs[0]
    u = mathn("ADD", mathn("MULTIPLY", sep.outputs["X"], 0.5/EYE_R), 0.5)
    vv = mathn("ADD", mathn("MULTIPLY", sep.outputs["Z"], 0.5/EYE_R), 0.5)
    comb = nt.nodes.new("ShaderNodeCombineXYZ"); nt.links.new(u, comb.inputs[0]); nt.links.new(vv, comb.inputs[1])
    tex = nt.nodes.new("ShaderNodeTexImage"); tex.image = bpy.data.images.load(path); tex.extension = "EXTEND"
    nt.links.new(comb.outputs[0], tex.inputs[0])
    p = nt.nodes.new("ShaderNodeBsdfPrincipled"); p.inputs["Roughness"].default_value = 0.45
    p.inputs["Subsurface Weight"].default_value = 0.15; p.inputs["Subsurface Radius"].default_value = (0.01, 0.01, 0.01)
    p.inputs["Specular IOR Level"].default_value = 0.0
    p.inputs["Coat Weight"].default_value = 1.0; p.inputs["Coat Roughness"].default_value = 0.02; p.inputs["Coat IOR"].default_value = 1.376
    nt.links.new(tex.outputs[0], p.inputs["Base Color"]); nt.links.new(p.outputs[0], out.inputs[0]); return m
glass = nodes_mat("Cornea"); g = glass[1].nodes.new("ShaderNodeBsdfGlass"); g.inputs["IOR"].default_value = 1.376; g.inputs["Roughness"].default_value = 0.0
glass[1].links.new(g.outputs[0], glass[2].inputs[0]); CORNEA = glass[0]
LIDSKIN = principled("LidSkin", (0.006, 0.005, 0.005), rough=0.75, spec=0.2)
def look_matrix(fwd):
    f = Vector(fwd).normalized(); up = Vector((0, 0, 1))
    x = up.cross(-f).normalized() if abs(f.z) < 0.99 else Vector((1, 0, 0)); z = (-f).cross(x).normalized()
    # local -Y = fwd, local X = x, local Z = z
    return Matrix(((x[0], f[0]*-1, z[0]), (x[1], -f[1], z[1]), (x[2], -f[2], z[2]))).to_4x4()
def sphere(name, r, mat, seg=64):
    me = bpy.data.meshes.new(name); bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=seg, v_segments=seg//2, radius=r); bm.to_mesh(me); bm.free(); me.shade_smooth()
    o = link(bpy.data.objects.new(name, me)); me.materials.append(mat); return o
EYE_PARTS = []; LID_MESHES = []
def build_eye(key, iris_path, gaze, lid_up, lid_lo):
    E = EYES[key]; side = np.sign(E[0])
    face_fwd = Vector((side*0.32, -1, 0.04)).normalized()
    M_face = Matrix.Translation(Vector(E)) @ look_matrix(face_fwd)
    M_gaze = Matrix.Translation(Vector(E)) @ look_matrix(Vector(gaze).normalized())
    ball = sphere("Eye"+key, EYE_R, img_mat("Iris"+key, iris_path)); ball.matrix_world = M_gaze
    cor = sphere("Cornea"+key, EYE_R*0.75, CORNEA); cor.matrix_world = M_gaze @ Matrix.Translation((0, -EYE_R*0.335, 0))
    cor.visible_shadow = False
    if A.get('nocor'): cor.hide_render = True
    EYE_PARTS.extend([ball, cor])
    # eyelid shell with an almond opening (local frame of the face direction)
    R2 = EYE_R*1.12; n = 96
    th = np.linspace(0, np.pi, n); ph = np.linspace(-np.pi, np.pi, 2*n)
    T, P = np.meshgrid(th, ph, indexing="ij")
    lx = R2*np.sin(T)*np.cos(P); lz = R2*np.cos(T); ly = R2*np.sin(T)*np.sin(P)  # ly<0 is front
    up_e = lid_up*EYE_R*(1-0.95*(lx/R2)**2) + 0.25*EYE_R*side*(lx/R2)*0
    lo_e = lid_lo*EYE_R*(1-0.95*(lx/R2)**2)
    hole = (ly < 0) & (lz < up_e) & (lz > lo_e)
    keep = (~hole) & (ly < 0.55*R2)
    V = np.stack([lx, ly, lz], -1).reshape(-1, 3); K = keep.reshape(-1)
    idx = np.arange(V.shape[0]).reshape(T.shape); F = []
    for i in range(n-1):
        for j in range(2*n-1):
            q = [idx[i, j], idx[i, j+1], idx[i+1, j+1], idx[i+1, j]]
            if all(K[q]): F.append(q)
    used = np.unique(np.array(F)); remap = -np.ones(V.shape[0], int); remap[used] = np.arange(len(used))
    Vw = np.array([(M_face @ Vector(v))[:] for v in V[used]])
    lid = mesh_obj("Lid"+key, Vw, remap[np.array(F)])
    LID_MESHES.append((lid, M_face))
    # lid margin: black wet rim along the opening edge
    xsr = np.linspace(-0.97, 0.97, 80)*R2*0.98
    for zfun in ((lambda x: lid_up*EYE_R*(1-0.95*(x/R2)**2)), (lambda x: lid_lo*EYE_R*(1-0.95*(x/R2)**2))):
        pts = []
        for x in xsr:
            z = zfun(x); yy = -math.sqrt(max(R2**2 - x*x - z*z, 0))
            pts.append(M_face @ Vector((x, yy, z)))
        cu = bpy.data.curves.new("rim", "CURVE"); cu.dimensions = "3D"; cu.bevel_depth = EYE_R*0.075; cu.bevel_resolution = 4
        sp = cu.splines.new("POLY"); sp.points.add(len(pts)-1)
        for i, pnt in enumerate(pts): sp.points[i].co = (*pnt, 1)
        ro = link(bpy.data.objects.new("Rim"+key, cu)); cu.materials.append(LIDSKIN); EYE_PARTS.append(ro)
    lash = []
    for x in np.linspace(-0.85, 0.75, 46)*R2*side*-1:
        z = lid_up*EYE_R*(1-0.95*(x/R2)**2) + EYE_R*0.06; yy = -math.sqrt(max(R2**2 - x*x - z*z, 0))
        root = np.array(M_face @ Vector((x, yy, z)))
        d = np.array(M_face.to_3x3() @ Vector((x*0.6, -1.0, 0.75))); d /= np.linalg.norm(d)
        Ll = EYE_R*rng.uniform(0.35, 0.6); pts = [root]; c = root.copy()
        for i in range(6):
            d = d + np.array([0, 0, 0.12]); d /= np.linalg.norm(d); c = c + d*Ll/6; pts.append(c.copy())
        lash.append(pts)
    LASHES.append(np.array(lash))
    return M_face
LASHES = []
# blue: wide open, rolled up and out (derp); green: heavy lidded, looking at you
build_eye("L", "/tmp/h3d/iris_blue.png", (-0.62, -1, 0.48), 0.66, -0.52)
build_eye("R", "/tmp/h3d/iris_green.png", (0.05, -1, -0.05), 0.22, -0.55)

# ---------------- nose ----------------
def nose_sdf(p):
    q = (p - np.array([0, -1.40, 0.0]))/1.15
    d = ell(q, (0, 0, 0), (0.150, 0.105, 0.098))
    d = smin(d, ell(q, (0, 0.05, 0.05), (0.12, 0.10, 0.07)), 0.04)
    d = smax(d, q[:, 2] - 0.085, 0.03)                       # flatter top
    for sx in (-1, 1):                                       # comma-shaped nostrils
        for k in range(5):
            t = k/4
            c = (sx*(0.045 + 0.05*t), -0.095 + 0.035*t, -0.018 + 0.012*t)
            d = smax(d, -ell(q, c, (0.026 - 0.008*t, 0.04, 0.018 - 0.006*t)), 0.012)
    d = smax(d, -ell(q, (0, -0.10, -0.085), (0.006, 0.04, 0.02)), 0.008)   # philtrum groove
    return d*1.15
hn = 0.004; nx_ = np.arange(-0.22, 0.22, hn); ny_ = np.arange(-1.58, -1.22, hn); nz_ = np.arange(-0.16, 0.16, hn)
G = np.stack(np.meshgrid(nx_, ny_, nz_, indexing="ij"), -1).astype(np.float32)
Dn = nose_sdf(G.reshape(-1, 3)).reshape(G.shape[:3]); del G
v, f, _, _ = marching_cubes(Dn, 0.0, spacing=(hn,)*3); v += np.array([nx_[0], ny_[0], nz_[0]])
NOSE = principled("Nose", (0.006, 0.005, 0.006), rough=0.46, spec=0.3, coat=0.0, bump=(140, 0.3))
nose = mesh_obj("Nose", v, f, NOSE); nose.modifiers.new("s", "SMOOTH").iterations = 4

# ---------------- keyboard ----------------
TH = math.radians(float(A.get("kbang", 60))); KB_W, KB_D = 2.3, 0.84
S_AX = np.array([0, -math.cos(TH), -math.sin(TH)]); N_AX = np.array([0, -math.sin(TH), math.cos(TH)])
CAP_H = 0.034
BITE = np.array([0, float(A.get('bitey', -1.20)), float(A.get('bitez', -0.27))])
B0 = BITE - S_AX*0.12 - N_AX*(CAP_H+0.004)
KB_M = Matrix(((1, 0, 0, B0[0]), (0, S_AX[1], N_AX[1], B0[1]), (0, S_AX[2], N_AX[2], B0[2]), (0, 0, 0, 1)))
# keyboard local: x across, y = forward (down the slope), z = up (normal)
from PIL import Image, ImageDraw, ImageFont
U = 0.152; GAP = 0.014
rows = [[(1,"`"),(1,"1"),(1,"2"),(1,"3"),(1,"4"),(1,"5"),(1,"6"),(1,"7"),(1,"8"),(1,"9"),(1,"0"),(1,"-"),(1,"="),(1.5,"delete")],
 [(1.5,"tab"),(1,"Q"),(1,"W"),(1,"E"),(1,"R"),(1,"T"),(1,"Y"),(1,"U"),(1,"I"),(1,"O"),(1,"P"),(1,"["),(1,"]"),(1,"\\")],
 [(1.75,"caps"),(1,"A"),(1,"S"),(1,"D"),(1,"F"),(1,"G"),(1,"H"),(1,"J"),(1,"K"),(1,"L"),(1,";"),(1,"'"),(1.75,"return")],
 [(2.25,"shift"),(1,"Z"),(1,"X"),(1,"C"),(1,"V"),(1,"B"),(1,"N"),(1,"M"),(1,","),(1,"."),(1,"/"),(2.25,"shift")],
 [(1,"fn"),(1,"ctrl"),(1,"opt"),(1.25,"cmd"),(5.25,""),(1.25,"cmd"),(1,"opt"),(1,"<"),(1,"v"),(1,">")]]
caps = []; x0 = -14.5*U/2
for ri, row in enumerate(rows):
    x = x0
    for w, lab in row:
        caps.append((x + w*U/2, 0.07 + ri*U + U/2, w*U - GAP, U - GAP, lab)); x += w*U
TEXW, TEXH = 2300, 840
timg = Image.new("L", (TEXW, TEXH), 0); td = ImageDraw.Draw(timg)
fbig = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 50)
fsm = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 26)
for cx, cy, w, dd, lab in caps:
    px = (cx + KB_W/2)/KB_W*TEXW; py = cy/KB_D*TEXH
    if not lab: continue
    if len(lab) > 1: td.text((px - w/KB_W*TEXW/2 + 18, py + dd/KB_D*TEXH/2 - 50), lab, font=fsm, fill=255)
    else: td.text((px, py), lab, font=fbig, fill=255, anchor="mm")
timg.save("/tmp/h3d/legend.png")
bm = bmesh.new()
for cx, cy, w, dd, lab in caps:
    m = Matrix.Translation((cx, cy, CAP_H/2)) @ Matrix.Diagonal((w, dd, CAP_H, 1))
    bmesh.ops.create_cube(bm, size=1.0, matrix=m)
me = bpy.data.meshes.new("Caps"); bm.to_mesh(me); bm.free()
capo = link(bpy.data.objects.new("Caps", me))
bv = capo.modifiers.new("b", "BEVEL"); bv.width = 0.014; bv.segments = 4; bv.limit_method = "NONE"
m, nt, out = nodes_mat("Keycap")
p = nt.nodes.new("ShaderNodeBsdfPrincipled"); p.inputs["Roughness"].default_value = 0.38
p.inputs["Subsurface Weight"].default_value = 0.08
tc = nt.nodes.new("ShaderNodeTexCoord"); mp = nt.nodes.new("ShaderNodeMapping")
mp.inputs["Location"].default_value = (0.5, 0, 0); mp.inputs["Scale"].default_value = (1/KB_W, -1/KB_D, 1)
nt.links.new(tc.outputs["Object"], mp.inputs[0])
tex = nt.nodes.new("ShaderNodeTexImage"); tex.image = bpy.data.images.load("/tmp/h3d/legend.png"); tex.extension = "CLIP"
nt.links.new(mp.outputs[0], tex.inputs[0])
mix = nt.nodes.new("ShaderNodeMix"); mix.data_type = "RGBA"
mix.inputs[6].default_value = (0.93, 0.935, 0.945, 1); mix.inputs[7].default_value = (0.16, 0.17, 0.19, 1)
nt.links.new(tex.outputs["Color"], mix.inputs[0]); nt.links.new(mix.outputs[2], p.inputs["Base Color"])
nt.links.new(p.outputs[0], out.inputs[0]); me.materials.append(m)
capo.matrix_world = KB_M
# fix texture mapping: object coords y forward is positive -> flip handled by scale -1 and offset
mp.inputs["Location"].default_value = (0.5, 1.0, 0)
bm = bmesh.new(); bmesh.ops.create_cube(bm, size=1.0, matrix=Matrix.Translation((0, KB_D/2, -0.03)) @ Matrix.Diagonal((KB_W, KB_D, 0.06, 1)))
me = bpy.data.meshes.new("Chassis"); bm.to_mesh(me); bm.free()
ch = link(bpy.data.objects.new("Chassis", me)); ch.matrix_world = KB_M
bv = ch.modifiers.new("b", "BEVEL"); bv.width = 0.03; bv.segments = 6
me.materials.append(principled("Alu", (0.80, 0.81, 0.83), rough=0.28, metal=1.0))
# recess plate under keys
bm = bmesh.new(); bmesh.ops.create_cube(bm, size=1.0, matrix=Matrix.Translation((0, KB_D/2+0.02, 0.002)) @ Matrix.Diagonal((KB_W-0.06, KB_D-0.1, 0.004, 1)))
me = bpy.data.meshes.new("Plate"); bm.to_mesh(me); bm.free()
pl = link(bpy.data.objects.new("Plate", me)); pl.matrix_world = KB_M; me.materials.append(principled("Plate", (0.2, 0.21, 0.23), rough=0.5))
KB_OBJS = [capo, ch, pl]
def kb_local(p): return np.stack([(p-B0)@np.array([1, 0, 0]), (p-B0)@S_AX, (p-B0)@N_AX], -1)
def kb_world(l): return B0 + l[..., :1]*np.array([1, 0, 0]) + l[..., 1:2]*S_AX + l[..., 2:3]*N_AX

# ---------------- lip line, teeth, gums ----------------
TOP = CAP_H + 0.004
dh = bpy.context.evaluated_depsgraph_get()
hm = head.evaluated_get(dh).to_mesh(); HV = np.array([v.co[:] for v in hm.vertices]); HF = [tuple(p.vertices) for p in hm.polygons]
head.to_mesh_clear()
HL = kb_local(HV)
band = np.abs(HL[:, 2] - TOP) < 0.012
lipx = np.linspace(-0.45, 0.45, 61); lip = []
for x in lipx:
    sel = band & (np.abs(HL[:, 0]-x) < 0.012) & (HL[:, 1] > -0.2)
    if sel.sum(): lip.append((x, HL[sel, 1].max()))
lip = np.array(lip)
cf = np.polyfit(lip[:, 0]**2, lip[:, 1], 2)
xm = np.abs(lip[:, 0]).max() - 0.015
xs_l = np.linspace(-xm, xm, 41); ys_l = np.polyval(cf, xs_l**2); ys_l = ys_l.mean() + 0.45*(ys_l - ys_l.mean())
lip = np.stack([xs_l, ys_l], 1)
print("lip", lip.min(0), lip.max(0), len(lip))
LIP_SKIN = principled("Lip", (0.010, 0.009, 0.009), rough=0.5, spec=0.35, coat=0.1)
core = np.stack([lip[:, 0], lip[:, 1] - 0.008, np.full(len(lip), TOP + 0.016)], -1)
ends = []
for sx in (-1, 1):
    e0 = core[0] if sx < 0 else core[-1]
    ends.append([e0 + np.array([sx*0.010*k, -0.012*k, 0.002*k]) for k in (1, 2)])
core = np.concatenate([np.array(ends[0][::-1]), core, np.array(ends[1])])
pts = kb_world(core)
cu = bpy.data.curves.new("lip", "CURVE"); cu.dimensions = "3D"; cu.bevel_depth = 0.024; cu.bevel_resolution = 6
sp = cu.splines.new("NURBS"); sp.points.add(len(pts)-1); sp.use_endpoint_u = True; sp.order_u = 4
for i, q in enumerate(pts):
    sp.points[i].co = (*q, 1); tt = abs(i - (len(pts)-1)/2)/((len(pts)-1)/2)
    sp.points[i].radius = 1.0 - 0.55*tt**4
lipo = link(bpy.data.objects.new("Lip", cu)); cu.materials.append(LIP_SKIN)
TOOTH = principled("Tooth", (0.86, 0.80, 0.66), rough=0.3, spec=0.45, sss=0.3, coat=0.25)
GUM = principled("Gum", (0.30, 0.11, 0.12), rough=0.3, sss=0.3, coat=0.4)
TEETH = []
def tooth(x, L, R0, sxl, arc, flat=0.85, rootback=0.02, name="Tooth"):
    yl = np.interp(x, lip[:, 0], lip[:, 1]); n = 24; Vt = []; Ft = []
    for i in range(n+1):
        t = i/n; c = kb_world(np.array([x - sxl*t, yl - rootback + L*t, TOP + R0*1.1 + arc*math.sin(math.pi*t*0.8)]))
        r = R0*(1-t)**0.75 + 0.0012
        for j in range(16):
            a = 2*math.pi*j/16
            off = np.array([math.cos(a)*r, math.sin(a)*r*flat, 0])
            Vt.append(c + off[0]*np.array([1, 0, 0]) + off[1]*N_AX)
    for i in range(n):
        for j in range(16):
            Ft.append([i*16+j, i*16+(j+1) % 16, (i+1)*16+(j+1) % 16, (i+1)*16+j])
    Ft.append(list(range(15, -1, -1)))
    return mesh_obj(name, np.array(Vt), Ft, TOOTH)
for sx in (-1, 1):
    x = sx*float(A.get('canx', 0.16)); yl = np.interp(x, lip[:, 0], lip[:, 1])
    TEETH.append(tooth(x, float(A.get('toothlen', 0.17)), 0.040, sx*0.012, 0.02))
    # small premolar behind the canine
    TEETH.append(tooth(x + sx*0.075, 0.05, 0.022, 0, 0.004, flat=0.6))
    gum = sphere("Gum", 0.03, GUM, 24); gum.location = Vector(kb_world(np.array([x, yl - 0.004, TOP + 0.04])))
    gum.scale = (1.3, 1.0, 0.8); TEETH.append(gum)
# incisor row between the canines
for k in range(6):
    x = -0.10 + 0.04*k
    TEETH.append(tooth(x, 0.075 + 0.01*(k in (0, 5)), 0.019, 0, 0.003, flat=0.55, rootback=0.03))

# ---------------- ears ----------------
def ear_mesh(name):
    nu, nv = 40, 30; H = 0.78; V = []; F = []
    for i in range(nu+1):
        u = i/nu; W = 0.36*(1-u)**0.8 + 0.004
        for j in range(nv+1):
            vv = -1 + 2*j/nv
            x = W*vv; z = H*u + 0.02*math.sin(math.pi*vv)*(1-u)
            y = 0.10*(1-vv*vv)*(1-u)**0.5
            V.append((x, y, z))
    for i in range(nu):
        for j in range(nv):
            F.append([i*(nv+1)+j, i*(nv+1)+j+1, (i+1)*(nv+1)+j+1, (i+1)*(nv+1)+j])
    o = mesh_obj(name, np.array(V), F); s = o.modifiers.new("t", "SOLIDIFY"); s.thickness = 0.05; s.offset = 1
    o.modifiers.new("ss", "SUBSURF").levels = 1; return o
EARS = []
for sx, roll, flop in ((-1, 20, 0), (1, 17, 0)):
    e = ear_mesh("Ear")
    rot = Matrix.Rotation(math.radians(-12), 4, "X") @ Matrix.Rotation(math.radians(-sx*roll - (30 if flop else 0)), 4, "Y")
    if flop: rot = Matrix.Rotation(math.radians(-14), 4, "Z") @ rot
    e.matrix_world = Matrix.Translation((sx*0.48, 0.24, 0.60)) @ rot
    EARS.append(e)

# ---------------- surface sampling helpers ----------------
def eval_mesh(o):
    dg = bpy.context.evaluated_depsgraph_get(); oe = o.evaluated_get(dg); me = oe.to_mesh()
    me.calc_loop_triangles()
    V = np.array([(o.matrix_world @ v.co)[:] for v in me.vertices]); T = np.array([t.vertices[:] for t in me.loop_triangles])
    oe.to_mesh_clear(); return V, T
def sample(V, T, n):
    a, b, c = V[T[:, 0]], V[T[:, 1]], V[T[:, 2]]
    cr = np.cross(b-a, c-a); ar = np.linalg.norm(cr, axis=1); nrm = cr/np.maximum(ar[:, None], 1e-9)
    idx = rng.choice(len(T), n, p=ar/ar.sum())
    r1 = np.sqrt(rng.random(n)); r2 = rng.random(n)
    P = a[idx]*(1-r1)[:, None] + b[idx]*(r1*(1-r2))[:, None] + c[idx]*(r1*r2)[:, None]
    return P, nrm[idx]

# skin colours as a vertex attribute
def skin_attr(o, colfun):
    me = o.data; V = np.array([v.co[:] for v in me.vertices]); Vw = np.array([(o.matrix_world @ Vector(v))[:] for v in V])
    c = colfun(Vw); at = me.color_attributes.new("skin", "FLOAT_COLOR", "POINT")
    at.data.foreach_set("color", np.concatenate([c, np.ones((len(c), 1))], 1).astype(np.float32).ravel())
def coat_rgb(Pw):
    d = darkness(Pw)[:, None]; return (1-d)*np.array([0.82, 0.82, 0.82]) + d*np.array([0.05, 0.05, 0.055])
skin_attr(head, coat_rgb)
SKIN = principled("Skin", (0.5, 0.5, 0.5), rough=0.8, attr="skin"); head.data.materials.append(SKIN)
for lid, Mf in LID_MESHES:
    def lid_rgb(Pw, Mf=Mf):
        Ec = np.array(Mf.translation); fr = np.array(Mf.to_3x3() @ Vector((0, -1, 0)))
        da = np.linalg.norm(np.cross(Pw-Ec, fr), axis=1)
        k = np.clip((da - EYE_R*0.8)/(EYE_R*0.35), 0, 1)[:, None]
        return k*coat_rgb(Pw) + (1-k)*np.array([0.012, 0.011, 0.011])
    skin_attr(lid, lid_rgb); lid.data.materials.append(SKIN)
EARSKIN = principled("EarSkin", (0.5, 0.5, 0.5), rough=0.6, sss=0.2, attr="skin")
for e in EARS:
    def ear_col(Pw, e=e):
        Mi = e.matrix_world.inverted(); L = np.array([(Mi @ Vector(p))[:] for p in Pw])
        W = 0.36*(1-np.clip(L[:, 2]/0.78, 0, 1))**0.8 + 0.004; ed = np.abs(L[:, 0])/W
        k = np.clip((0.82-ed)/0.15, 0, 1)[:, None]
        return k*np.array([0.36, 0.25, 0.25]) + (1-k)*np.array([0.03, 0.03, 0.032])
    skin_attr(e, ear_col); e.data.materials.append(EARSKIN)

# ---------------- fur ----------------
NOSE_TIP = np.array([0, -1.42, -0.03])
def flow(P, Nn):
    f = P - NOSE_TIP; f[:, 1] *= 0.6
    ax = np.abs(P[:, 0])
    cheek = np.clip((ax-0.35)/0.3, 0, 1)*np.clip((0.25-P[:, 2])/0.3, 0, 1)
    f[:, 2] -= 0.9*cheek*np.linalg.norm(f, axis=1)
    low = np.clip((-0.35-P[:, 2])/0.3, 0, 1); f[:, 2] -= 1.2*low*np.linalg.norm(f, axis=1)
    for E in EYES.values():
        de = P - E; dist = np.linalg.norm(de, axis=1); w = np.exp(-((dist-EYE_R)/0.08)**2)
        f = f*(1-w[:, None]) + de*w[:, None]*2
    t = f - (np.sum(f*Nn, 1))[:, None]*Nn; return t/np.maximum(np.linalg.norm(t, axis=1)[:, None], 1e-6)
def length(P):
    x, y, z = P.T; ax = np.abs(x)
    L = 0.04 + 0.025*np.clip((y+0.6)/0.8, 0, 1)
    L = L + 0.17*np.clip((ax-0.40)/0.35, 0, 1)*np.clip((0.40-z)/0.4, 0, 1)
    L = L + 0.20*np.clip((-0.3-z)/0.4, 0, 1)
    for exx in (-0.5, 0.5):
        L = L + 0.07*np.exp(-((x-exx)**2 + (y-0.24)**2 + (z-0.60)**2)/0.03)
    muz = np.clip((-0.55-y)/0.2, 0, 1)*np.clip((0.4-ax)/0.15, 0, 1); L = L*(1-0.55*muz)
    for E in EYES.values():
        dist = np.linalg.norm(P-E, axis=1); L = np.minimum(L, 0.018 + 0.35*np.clip(dist-EYE_R*1.05, 0, 1))
    dn = np.linalg.norm((P-NOSE_TIP)*[1, 1, 1.2], axis=1); L = np.minimum(L, 0.012 + 0.25*np.clip(dn-0.12, 0, 1))
    kl = kb_local(P); hp = kl[:, 2] - TOP
    near = (np.abs(kl[:, 0]) < 0.6) & (kl[:, 1] > 0.0)
    L = np.where(near, np.minimum(L, 0.008 + 0.30*np.clip(hp, 0, 1)), L)
    return L
def grow(P, Nn, Tg, L, lift, mel, rad, nseg=6, grav=0.35, clump=0.5, noise=0.06):
    d0 = Tg*np.cos(lift)[:, None] + Nn*np.sin(lift)[:, None]
    pts = [P + Nn*0.003]; d = d0.copy(); cur = pts[0].copy()
    for k in range(nseg):
        t = (k+1)/nseg
        d = d + np.array([0, 0, -grav])*(L[:, None]*2.0) + Tg*0.12 + rng.normal(0, noise, d.shape)
        d /= np.linalg.norm(d, axis=1)[:, None]
        cur = cur + d*(L/nseg)[:, None]; pts.append(cur.copy())
    X = np.stack(pts, 1)
    # clumping toward nearest guide
    gi = rng.choice(len(P), max(len(P)//40, 1), replace=False); tree = cKDTree(P[gi]); _, nn = tree.query(P)
    Gd = X[gi][nn]
    tt = np.linspace(0, 1, nseg+1)[None, :, None]
    tgt = Gd + (P - P[gi][nn])[:, None, :]*(1-tt)
    X = X + (tgt - X)*clump*tt**1.5
    return X
def clip_keyboard(X):
    Lc = kb_local(X.reshape(-1, 3)).reshape(X.shape)
    inside = (np.abs(Lc[..., 0]) < KB_W/2+0.02) & (Lc[..., 1] > -0.05) & (Lc[..., 1] < KB_D+0.05)
    root_above = Lc[:, :1, 2] > TOP - 0.01
    bad = inside & root_above & (Lc[..., 2] < TOP + 0.006)
    # collapse points after the first bad one back to the previous good point
    first = np.where(bad.any(1), bad.argmax(1), X.shape[1])
    keep = np.arange(X.shape[1])[None, :] < np.maximum(first, 1)[:, None]
    lastgood = X[np.arange(len(X)), np.maximum(first-1, 0)]
    X = np.where(keep[..., None], X, lastgood[:, None, :]); return X
STRANDS = []; MEL = []; RAD = []
def add_fur(P, Nn, Tg, L, lift, dark, rad=0.0028, layered=True, **kw):
    if layered:
        g = rng.random(len(P)) < 0.32
        for sel, lm, lf, rr, nz, cl in ((~g, 0.62, 1.9, 0.0021, 0.16, kw.get("clump", 0.5)*0.4), (g, 1.18, 0.75, 0.0032, 0.03, min(0.75, kw.get("clump", 0.5)+0.2))):
            k2 = dict(kw); k2["clump"] = cl; k2["noise"] = nz
            add_fur(P[sel], Nn[sel], Tg[sel], L[sel]*lm, np.clip(lift[sel]*lf, 0, 1.2), dark[sel], rr, False, **k2)
        return
    X = grow(P, Nn, Tg, L, lift, None, rad, **kw); X = clip_keyboard(X)
    pick = rng.random(len(P)) < dark*(0.82 + 0.18*dark)
    mel = np.where(pick, rng.uniform(0.95, 1.0, len(P)), rng.uniform(0.01, 0.07, len(P)))
    STRANDS.append(X); MEL.append(mel); RAD.append(np.full(len(P), rad))
# head
V, T = eval_mesh(head); P, Nn = sample(V, T, NFUR)
keep = np.ones(len(P), bool)
for E in EYES.values(): keep &= np.linalg.norm(P-E, axis=1) > EYE_R*1.08
keep &= np.linalg.norm((P-np.array([0, -1.40, 0.0]))/[0.185, 0.145, 0.13], axis=1) > 1
HLp = kb_local(P); keep &= ~((np.abs(HLp[:, 0]) < KB_W/2) & (HLp[:, 1] > -0.02) & (HLp[:, 1] < KB_D) & (HLp[:, 2] < TOP + 0.02))
P, Nn = P[keep], Nn[keep]
Tg = flow(P, Nn); L = length(P)*rng.uniform(0.75, 1.2, len(P))
lift = np.radians(7 + 34*np.clip((L-0.06)/0.2, 0, 1)) + rng.normal(0, 0.06, len(P))
add_fur(P, Nn, Tg, L, lift, darkness(P))
# lids: short fur pointing away from the opening
for lid, Mf in LID_MESHES:
    V, T = eval_mesh(lid); P, Nn = sample(V, T, 90000)
    Ec = np.array(Mf.translation); out = P - Ec; out -= np.sum(out*Nn, 1)[:, None]*Nn
    fr = np.array(Mf.to_3x3() @ Vector((0, -1, 0)))
    distax = np.linalg.norm(np.cross(P-Ec, fr), axis=1)
    L = 0.016 + 0.05*np.clip((distax - EYE_R*0.75)/0.10, 0, 1)
    dk = darkness(P); dk = np.where(distax < EYE_R*0.95, np.maximum(dk, 0.6), dk)
    add_fur(P, Nn, out/np.linalg.norm(out, axis=1)[:, None], L, np.full(len(P), 0.2), dk, clump=0.2, layered=False)
# ears
for e in EARS:
    V, T = eval_mesh(e); P, Nn = sample(V, T, 110000)
    Mi = e.matrix_world.inverted(); Lc = np.array([(Mi @ Vector(p))[:] for p in P])
    tip = np.array(e.matrix_world @ Vector((0, 0.03, 0.78))); tg = tip - P; tg -= np.sum(tg*Nn, 1)[:, None]*Nn
    tg /= np.linalg.norm(tg, axis=1)[:, None]
    Ln = np.array([(e.matrix_world.to_3x3().inverted() @ Vector(n))[:] for n in Nn])
    front = Ln[:, 1] < 0
    W = 0.36*(1-np.clip(Lc[:, 2]/0.78, 0, 1))**0.8 + 0.004; edge = np.abs(Lc[:, 0])/W
    rim = edge > 0.80
    base = Lc[:, 2] < 0.28
    inner = front & ~rim & ~base & (edge < 0.5 + 0.25*np.clip((Lc[:, 2]-0.28)/0.4, 0, 1))
    sel = ~inner & (rng.random(len(P)) < np.where(front & ~rim, 1.0, 0.7))
    L = np.where(front & ~rim, 0.07 + 0.08*np.clip((0.40-Lc[:, 2])/0.40, 0, 1), 0.028)
    inward = -np.sign(Lc[:, 0])[:, None]*np.array(e.matrix_world.to_3x3() @ Vector((1, 0, 0)))[None, :]
    tdir = np.where((front & ~rim)[:, None], 0.6*tg + 0.8*inward, tg); tdir -= np.sum(tdir*Nn, 1)[:, None]*Nn
    tdir /= np.linalg.norm(tdir, axis=1)[:, None]
    dark = np.where(front & ~rim, np.where(edge > 0.68, 0.45, 0.10), 1.0)
    s = sel; add_fur(P[s], Nn[s], tdir[s], L[s], np.where(front[s] & ~rim[s], np.radians(40), np.radians(6)), dark[s], clump=0.45, grav=0.1, layered=False, noise=0.03)

W = []; WM = []
for sx in (-1, 1):
    for k in range(9):
        root = np.array([sx*rng.uniform(0.13, 0.21), rng.uniform(-1.26, -1.06), rng.uniform(-0.16, -0.04)])
        d = np.array([sx*1.0, rng.uniform(-0.9, -0.3), rng.uniform(-0.25, 0.15)]); d /= np.linalg.norm(d)
        Lw = rng.uniform(0.35, 0.6); pts = [root]; c = root.copy()
        for i in range(6):
            d = d + np.array([0, 0, -0.10]); d /= np.linalg.norm(d); c = c + d*Lw/6; pts.append(c.copy())
        W.append(pts); WM.append(0.02 if rng.random() < 0.7 else 0.95)
STRANDS.append(np.array(W)); MEL.append(np.array(WM)); RAD.append(np.full(len(W), 0.0045))
for la in LASHES: STRANDS.append(la); MEL.append(np.full(len(la), 1.0)); RAD.append(np.full(len(la), 0.0035))
X = np.concatenate(STRANDS); mel = np.concatenate(MEL); rad = np.concatenate(RAD)
npt = X.shape[1]
hc = bpy.data.hair_curves.new("Fur"); hc.add_curves([npt]*len(X))
hc.attributes["position"].data.foreach_set("vector", X.astype(np.float32).ravel())
ra = hc.attributes.new("radius", "FLOAT", "POINT")
taper = np.linspace(1, 0.15, npt)[None, :]*rad[:, None]
ra.data.foreach_set("value", taper.astype(np.float32).ravel())
ma = hc.attributes.new("melanin", "FLOAT", "CURVE"); ma.data.foreach_set("value", mel.astype(np.float32))
m, nt, out = nodes_mat("Fur")
hb = nt.nodes.new("ShaderNodeBsdfHairPrincipled"); hb.model = "CHIANG"; hb.parametrization = "MELANIN"
at = nt.nodes.new("ShaderNodeAttribute"); at.attribute_name = "melanin"; nt.links.new(at.outputs["Fac"], hb.inputs["Melanin"])
hb.inputs["Melanin Redness"].default_value = 0.0; hb.inputs["Roughness"].default_value = 0.42
hb.inputs["Radial Roughness"].default_value = 0.45; hb.inputs["Coat"].default_value = 0.25
hb.inputs["Random Color"].default_value = 0.12; hb.inputs["Random Roughness"].default_value = 0.2
nt.links.new(hb.outputs[0], out.inputs[0]); hc.materials.append(m)
fur = link(bpy.data.objects.new("Fur", hc))
print("strands", len(X))

# ---------------- tilt everything ----------------
rig = link(bpy.data.objects.new("Rig", None))
for o in list(COL.objects):
    if o is not rig and o.type != "CAMERA" and o.type != "LIGHT": o.parent = rig
rig.rotation_euler = (0, math.radians(TILT), 0)

# ---------------- camera, lights, world ----------------
cam = bpy.data.cameras.new("Cam"); cam.lens = float(A.get('lens', 100)); cam.sensor_width = 36
co = link(bpy.data.objects.new("Cam", cam)); co.location = (0, -8.2, 2.1)
tgt = Vector((float(A.get('tx', 0.05)), -0.6, float(A.get('tz', 0.20)))); co.rotation_euler = (tgt - co.location).to_track_quat("-Z", "Y").to_euler(); SC.camera = co
cam.dof.use_dof = True; cam.dof.focus_distance = (Vector(EYES["R"]) - co.location).length; cam.dof.aperture_fstop = 5.6
def area(name, loc, size, energy, color=(1, 1, 1)):
    l = bpy.data.lights.new(name, "AREA"); l.shape = "RECTANGLE"; l.size, l.size_y = size; l.energy = energy; l.color = color
    o = link(bpy.data.objects.new(name, l)); o.location = loc
    o.rotation_euler = (Vector((0, -0.4, 0.2)) - Vector(loc)).to_track_quat("-Z", "Y").to_euler(); return o
area("Key", (-5.5, -5.0, 5.0), (3.0, 2.0), float(A.get("key", 2600)))
fl = area("Fill", (6.0, -6.0, 0.5), (4.0, 4.0), float(A.get("fill", 140)), (0.85, 0.9, 1.0)); fl.visible_glossy = False
cl = area("Catch", (-2.0, -7.2, float(A.get("catchz", 1.2))), (0.35, 0.25), float(A.get("catch", 260)))
cl.visible_diffuse = False; cl.visible_volume_scatter = False; cl.visible_transmission = False
cl.rotation_euler = (Vector((0, -0.6, 0.25)) - cl.location).to_track_quat("-Z", "Y").to_euler()
area("RimL", (-3.5, 3.5, 2.5), (1.5, 2.5), 1500, (0.8, 0.88, 1.0))
area("RimR", (3.5, 3.5, 3.0), (1.5, 2.5), 1500, (0.8, 0.88, 1.0))
tl = area("Top", (0, 0.5, 6), (3, 3), 500); tl.visible_glossy = False
w = bpy.data.worlds.new("W"); SC.world = w; w.use_nodes = True
wt = w.node_tree; tcw = wt.nodes.new("ShaderNodeTexCoord"); sepw = wt.nodes.new("ShaderNodeSeparateXYZ")
wt.links.new(tcw.outputs["Generated"], sepw.inputs[0])
ramp = wt.nodes.new("ShaderNodeValToRGB"); ramp.color_ramp.elements[0].position = 0.45; ramp.color_ramp.elements[0].color = (0.03, 0.07, 0.16, 1)
ramp.color_ramp.elements[1].position = 0.62; ramp.color_ramp.elements[1].color = (0.75, 0.85, 1.0, 1)
wt.links.new(sepw.outputs["Z"], ramp.inputs[0])
lp = wt.nodes.new("ShaderNodeLightPath"); mx = wt.nodes.new("ShaderNodeMix"); mx.data_type = "RGBA"
wt.links.new(lp.outputs["Is Glossy Ray"], mx.inputs["Factor"]); wt.links.new(ramp.outputs[0], mx.inputs[6])
mx.inputs[7].default_value = (0.02, 0.03, 0.05, 1); wt.links.new(mx.outputs[2], wt.nodes["Background"].inputs[0]); w.node_tree.nodes["Background"].inputs[1].default_value = float(A.get("world", 0.4))
r = SC.render; r.engine = "CYCLES"; r.resolution_x = r.resolution_y = RES; r.film_transparent = True
SC.cycles.samples = SPP; SC.cycles.use_denoising = True; SC.cycles.max_bounces = 8; SC.cycles.transparent_max_bounces = 16
SC.cycles.glossy_bounces = 4; SC.cycles.transmission_bounces = 8
SC.view_settings.view_transform = "AgX"; SC.view_settings.look = "AgX - Medium High Contrast"
r.image_settings.file_format = "PNG"; r.image_settings.color_mode = "RGBA"; r.filepath = OUT
if "border" in A:
    bx = [float(v) for v in A["border"].split(",")]; r.use_border = True; r.use_crop_to_border = True
    r.border_min_x, r.border_max_x, r.border_min_y, r.border_max_y = bx
SC.cycles_curves.shape = "THICK" if A.get("thick") else "RIBBONS"
bpy.ops.render.render(write_still=True); print("done", OUT)
