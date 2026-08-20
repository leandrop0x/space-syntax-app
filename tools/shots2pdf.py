#!/usr/bin/env python3
"""Compose artboard screenshots into a presentation PDF, one page per screen."""
from reportlab.pdfgen import canvas
from reportlab.lib.colors import HexColor
from reportlab.lib.utils import ImageReader

SCREENS = [
    ("Main",            390, 844, "01 / PIN DROP",     "Locate"),
    ("Setup",           390, 844, "02 / SETUP",        "Analysis setup"),
    ("Results",         390, 844, "03 / RESULTS",      "Progressive results"),
    ("Export",          390, 844, "04 / EXPORT",       "Export bundle"),
    ("TabletLandscape", 1194, 834, "05 / REGULAR",     "iPad - landscape"),
    ("PhoneLandscape",  844, 390, "06 / COMPACT WIDE", "iPhone - landscape"),
    ("Studies",         390, 844, "07 / LIBRARY",      "Studies"),
    ("Onboarding",      390, 844, "08 / FIRST RUN",    "Onboarding"),
    ("Cleanup",         390, 844, "09 / TRUST",        "Network cleanup report"),
    ("DataQuality",     390, 844, "10 / HONESTY",      "Data quality"),
]

BG = HexColor("#0A0D11")
INK = HexColor("#EDF1F6")
DIM = HexColor("#8B95A3")
ACC = HexColor("#FF5C38")

PAD = 36
CAP = 46

c = canvas.Canvas("space-syntax-mobile-ui.pdf")
c.setTitle("Space Syntax Mobile UI - mockups")

# Cover page
cw, ch = 700, 460
c.setPageSize((cw, ch))
c.setFillColor(BG); c.rect(0, 0, cw, ch, stroke=0, fill=1)
c.setFillColor(DIM); c.setFont("Courier", 9)
c.drawString(60, ch - 90, "UI CONCEPT - iOS + ANDROID - 10 SCREENS")
c.setFillColor(INK); c.setFont("Helvetica-Bold", 34)
c.drawString(58, ch - 140, "Space Syntax Mobile UI")
c.setFillColor(DIM); c.setFont("Helvetica", 12)
for k, line in enumerate([
    "Dark cartographic-instrument direction: monochrome UI, the analysis",
    "ramp carries all the color. Space Grotesk + IBM Plex Mono.",
    "Screens 1-4: phone flow. 5-6: adaptive layouts. 7-10: support screens."]):
    c.drawString(60, ch - 175 - 17 * k, line)
# ramp bar
from reportlab.lib.colors import Color
ramp = ["#2E55D4", "#3FB3C6", "#3FB566", "#C9C83B", "#E23B2B"]
x0, y0, seg = 60, ch - 265, 30
for k in range(len(ramp) - 1):
    a, b = HexColor(ramp[k]), HexColor(ramp[k + 1])
    for t in range(seg):
        f = t / seg
        c.setFillColor(Color(a.red + (b.red - a.red) * f, a.green + (b.green - a.green) * f,
                             a.blue + (b.blue - a.blue) * f))
        c.rect(x0 + (k * seg + t) * 1.2, y0, 1.3, 5, stroke=0, fill=1)
c.setFillColor(DIM); c.setFont("Courier", 8)
c.drawString(x0 + 155, y0 - 1, "SEGMENT RAMP - LOW TO HIGH")
c.setFont("Courier", 8.5)
c.drawString(60, 46, "2026-08-20 - concept mockups v3")
c.showPage()

for name, w, h, num, title in SCREENS:
    pw, ph = w + 2 * PAD, h + 2 * PAD + CAP
    c.setPageSize((pw, ph))
    c.setFillColor(BG); c.rect(0, 0, pw, ph, stroke=0, fill=1)
    img = ImageReader(f"shots/{name}.png")
    c.drawImage(img, PAD, PAD + CAP, width=w, height=h)
    c.setStrokeColor(HexColor("#242C36")); c.setLineWidth(1.2)
    c.roundRect(PAD, PAD + CAP, w, h, 14, stroke=1, fill=0)
    c.setFillColor(ACC); c.setFont("Courier", 8.5)
    c.drawString(PAD, PAD + 24, num)
    c.setFillColor(INK); c.setFont("Helvetica-Bold", 13)
    c.drawString(PAD, PAD + 6, title)
    c.setFillColor(DIM); c.setFont("Courier", 8)
    c.drawRightString(pw - PAD, PAD + 6, f"{w} x {h} pt")
    c.showPage()

c.save()
print("wrote space-syntax-mobile-ui.pdf")
