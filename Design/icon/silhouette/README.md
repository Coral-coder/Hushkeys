# Hushkeys app icon (white husky on blue)

`sil2.py` draws the current app icon: a white husky head with the keyboard held in its mouth,
in two tones, with the husky face mask shown as negative space.

    python3 sil2.py <outdir>

It writes `h_blue.png` (the app icon, background RGB 22, 92, 196), `h_black.png` and a preview
sheet with the iOS rounded mask at home-screen sizes. Copy `h_blue.png` to
`App/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png`. Needs Pillow and NumPy.
