"""Renders the Hushkeys keyboard in the Amber VFD theme at iPhone 17 Pro width (1206 px, 241 cells),
using the same glyphs, grid and palette the keyboard will use. Run: python3 render_preview.py OUTDIR
"""
import colorsys
import sys

from PIL import Image

from font5x7 import bitmap, scale2x, scale3x

PITCH = 5          # device pixels per cell
LIT = 4            # lit square inside each cell
WIDTH_PX = 1206
UNLIT = (9, 9, 9)

AMBER = {"highlight": (0xFF, 0xB0, 0x14), "text": (0xFF, 0xE8, 0xC4), "dim": (0x96, 0x64, 0x28),
         "alarm": (0xFF, 0x50, 0x28)}


def palette(base):
    if base == AMBER["highlight"]:
        return AMBER
    r, g, b = base
    luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
    dim = tuple(round(0.59 * (0.85 * c + 0.15 * luma)) for c in base)
    text = tuple(round(0.75 * 255 + 0.25 * c) for c in base)
    return {"highlight": base, "text": text, "dim": dim, "alarm": AMBER["alarm"]}


class Frame:
    def __init__(self, cols, rows):
        self.cols, self.rows = cols, rows
        self.cells = [[0] * cols for _ in range(rows)]   # palette index, 0 = unlit

    def set(self, x, y, c):
        if 0 <= x < self.cols and 0 <= y < self.rows:
            self.cells[y][x] = c

    def fill(self, x, y, w, h, c):
        for yy in range(y, y + h):
            for xx in range(x, x + w):
                self.set(xx, yy, c)

    def box(self, x, y, w, h, c):
        for xx in range(x, x + w):
            self.set(xx, y, c); self.set(xx, y + h - 1, c)
        for yy in range(y, y + h):
            self.set(x, yy, c); self.set(x + w - 1, yy, c)

    def vline(self, x, y, h, c, step=1):
        for yy in range(y, y + h, step):
            self.set(x, yy, c)

    def glyph(self, ch, x, y, size, c):
        bm = bitmap(ch)
        if size == 2: bm = scale2x(bm)
        if size == 3: bm = scale3x(bm)
        for gy, row in enumerate(bm):
            for gx, on in enumerate(row):
                if on: self.set(x + gx, y + gy, c)

    @staticmethod
    def text_width(s, size):
        return len(s) * 6 * size - size

    def text(self, s, x, y, size, c):
        for i, ch in enumerate(s):
            self.glyph(ch, x + i * 6 * size, y, size, c)

    def centered(self, s, x, y, w, h, size, c):
        tw = self.text_width(s, size)
        th = 7 * size
        self.text(s, x + (w - tw) // 2, y + (h - th) // 2, size, c)


HIGHLIGHT, TEXT, DIM, ALARM = 1, 2, 3, 4


def key(f, x, y, w, h, label, size, label_color=TEXT, inverted=False):
    if inverted:
        f.fill(x, y, w, h, HIGHLIGHT)
        f.centered(label, x, y, w, h, size, 0)        # cut out
    else:
        f.box(x, y, w, h, DIM)
        f.centered(label, x, y, w, h, size, label_color)


def draw_keyboard(f, pressed="S", listening=True):
    cols = f.cols
    y = 1
    # Toolbar: collapse, three suggestions, mic.
    f.centered("<", 1, y, 16, 18, 1, DIM)
    words = ["THE", "THANKS", "THAT"]
    slot = (cols - 18 - 30) // 3
    for i, w in enumerate(words):
        sx = 18 + i * slot
        f.centered(w, sx, y, slot, 18, 1, HIGHLIGHT if i == 1 else TEXT)
        if i: f.vline(sx, y + 4, 10, DIM, step=2)
    mic_x = cols - 29
    if listening:
        f.fill(mic_x, y + 2, 27, 14, HIGHLIGHT)
        f.centered("REC", mic_x, y + 2, 27, 14, 1, 0)
    else:
        key(f, mic_x, y + 2, 27, 14, "MIC", 1, HIGHLIGHT)
    y += 20
    # Number row and three letter rows.
    gap, kw = 2, 22
    left = (cols - (10 * kw + 9 * gap)) // 2
    rows = ["1234567890", "QWERTYUIOP", "ASDFGHJKL", "ZXCVBNM"]
    heights = [20, 28, 28, 28]
    popup = None
    for r, (chars, h) in enumerate(zip(rows, heights)):
        if r == 2:
            x0 = left + (kw + gap) // 2
        elif r == 3:
            x0 = left + 2 * (kw + gap) - (kw + gap) // 2 + 3
        else:
            x0 = left
        if r == 3:
            sw = (x0 - left) - gap
            key(f, left, y, sw, h, "SHIFT", 1, HIGHLIGHT, inverted=True)
        for i, ch in enumerate(chars):
            x = x0 + i * (kw + gap)
            is_pressed = ch == pressed
            key(f, x, y, kw, h, ch, 2, TEXT, inverted=is_pressed)
            if is_pressed: popup = (x, y, ch)
        if r == 3:
            dx = x0 + len(chars) * (kw + gap)
            key(f, dx, y, cols - left - dx, h, "DEL", 1, HIGHLIGHT)
        y += h + 3
    # Bottom row.
    h = 28
    key(f, left, y, 30, h, "123", 1, HIGHLIGHT)
    key(f, left + 32, y, 24, h, "◎", 1, HIGHLIGHT)
    rx = cols - left - 46
    key(f, left + 58, y, rx - left - 58 - 2, h, "SPACE", 1, DIM)
    key(f, rx, y, 46, h, "SEND", 1, inverted=True)
    # Popup above the pressed key: big glyph in a highlight box.
    if popup:
        px, py, ch = popup
        w, hh = 30, 30
        bx = max(0, min(cols - w, px + kw // 2 - w // 2))
        by = py - hh - 1
        f.fill(bx, by, w, hh, 0)
        f.box(bx, by, w, hh, HIGHLIGHT)
        f.centered(ch, bx, by, w, hh, 3, TEXT)


def render(base, path):
    cols = WIDTH_PX // PITCH
    rows = 172
    f = Frame(cols, rows)
    draw_keyboard(f)
    pal = palette(base)
    colors = {0: UNLIT, HIGHLIGHT: pal["highlight"], TEXT: pal["text"], DIM: pal["dim"], ALARM: pal["alarm"]}
    img = Image.new("RGB", (WIDTH_PX, rows * PITCH), (0, 0, 0))
    px = img.load()
    for y in range(rows):
        for x in range(cols):
            c = colors[f.cells[y][x]]
            for dy in range(LIT):
                for dx in range(LIT):
                    px[x * PITCH + dx, y * PITCH + dy] = c
    img.save(path)


if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else "."
    render(AMBER["highlight"], f"{out}/vfd-keyboard-amber.png")
    render((0x3C, 0xFF, 0x6E), f"{out}/vfd-keyboard-green.png")
    print("done")
