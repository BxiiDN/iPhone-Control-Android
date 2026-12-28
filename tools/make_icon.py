#!/usr/bin/env python3
"""Gambar ikon iDeDroid: ponsel di dalam ponsel, dengan wajah kecil. usage: make_icon.py <outdir>"""
import sys
from PIL import Image, ImageDraw
S = 2048
def mix(a, b, t): return tuple(round(x + (y - x) * t) for x, y in zip(a, b))
def grad(top, bot, w=S, h=S):
    g = Image.new('RGB', (1, h)); g.putdata([mix(top, bot, y / (h - 1)) for y in range(h)]); return g.resize((w, h))
def rr(box, r):
    m = Image.new('L', (S, S), 0); ImageDraw.Draw(m).rounded_rectangle(box, r, fill=255); return m
img = grad((15, 163, 177), (9, 74, 116))
d = ImageDraw.Draw(img)
# bodi iPhone, sedikit terpotong di bawah
sh = Image.new('L', (S, S), 0); ImageDraw.Draw(sh).polygon([(1540, 300), (S, 760), (S, S), (700, S)], fill=255)
img.paste(grad((10, 128, 150), (7, 58, 94)), mask=sh)
img.paste((13, 27, 40), mask=rr((470, 250, 1578, 2400), 250))
scr = rr((546, 326, 1502, 2324), 184)
img.paste(grad((250, 205, 140), (247, 160, 114)), mask=scr)
# kepala: kubah dengan dua antena, muncul dari bawah layar
h = Image.new('L', (S, S), 0); hd = ImageDraw.Draw(h)
hd.ellipse((640, 1010, 1408, 1778), fill=255); hd.rectangle((640, 1394, 1408, S), fill=255)
for a, b in (((806, 1120), (700, 900)), ((1242, 1120), (1348, 900))):
    hd.line([a, b], fill=255, width=58)
    for p in (a, b): hd.ellipse((p[0] - 29, p[1] - 29, p[0] + 29, p[1] + 29), fill=255)
from PIL import ImageChops
img.paste((13, 58, 84), mask=ImageChops.multiply(h, scr))
d = ImageDraw.Draw(img)
for x in (850, 1198): d.ellipse((x - 62, 1330 - 62, x + 62, 1330 + 62), fill=(255, 246, 232))
d.arc((874, 1370, 1174, 1610), 25, 155, fill=(255, 246, 232), width=46)
d.rounded_rectangle((884, 392, 1164, 470), 39, fill=(13, 27, 40))
for name, px in {'AppIcon60x60@2x': 120, 'AppIcon60x60@3x': 180, 'AppIcon76x76@2x~ipad': 152, 'AppIcon83.5x83.5@2x~ipad': 167, 'icon-1024': 1024}.items():
    img.resize((px, px), Image.LANCZOS).save(f'{sys.argv[1]}/{name}.png')
