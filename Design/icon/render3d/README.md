# Hushkeys app icon, 3D render

The app icon is rendered in Blender (Cycles) from these scripts.

- `iris.py` makes the two iris textures (blue and green).
- `build.py` builds the husky head, fur, eyes, teeth and keyboard, and renders it with a transparent background.
- `comp.py` puts the render on the blue background with a soft shadow and makes a 1024 px icon (plus an optional preview sheet at home-screen sizes).

The scripts work in `/tmp/h3d` (iris textures, key legend texture and output).

```
python3 -m venv /tmp/bvenv && /tmp/bvenv/bin/pip install bpy numpy pillow scikit-image scipy
mkdir -p /tmp/h3d/out && cp *.py /tmp/h3d/ && cd /tmp/h3d
/tmp/bvenv/bin/python -I iris.py
/tmp/bvenv/bin/python -I build.py out=/tmp/h3d/out/final.png res=2048 spp=64 nfur=520000 tilt=-8 bitez=-0.21 lens=100 tz=0.16 catchz=0.6
/tmp/bvenv/bin/python -I comp.py out/final.png AppIcon-1024.png sheet.png
```

A 2048 px render takes about 15 minutes on 4 CPU cores.
