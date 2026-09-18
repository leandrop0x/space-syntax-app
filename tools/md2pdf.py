#!/usr/bin/env python3
"""Render a markdown doc to a formatted PDF (reportlab platypus).

    md2pdf.py                                  # methods-spec.md, as before
    md2pdf.py punchlist.md "PUNCHLIST" "build 13"
"""
import re
import sys
from reportlab.lib.pagesizes import A4
from reportlab.lib.units import mm
from reportlab.lib.colors import HexColor
from reportlab.lib.styles import ParagraphStyle
from reportlab.lib.enums import TA_LEFT
from reportlab.platypus import (BaseDocTemplate, Frame, PageTemplate, Paragraph,
                                Spacer, Table, TableStyle, Preformatted, HRFlowable,
                                KeepTogether)

SRC = sys.argv[1] if len(sys.argv) > 1 else "methods-spec.md"
OUT = SRC.rsplit(".", 1)[0] + ".pdf"
HDR_L = sys.argv[2] if len(sys.argv) > 2 else "SPACE SYNTAX ENGINE — METHODS SPECIFICATION v0.1"
HDR_R = sys.argv[3] if len(sys.argv) > 3 else "2026-08-20 · draft for review"

INK = HexColor("#1A2029")
DIM = HexColor("#5A6572")
ACCENT = HexColor("#C63C22")
RULE = HexColor("#C9CFD6")
CODEBG = HexColor("#F2F4F6")
THBG = HexColor("#E8EBEF")

def sanitize(s):
    repl = {"≤": "<=", "≥": ">=", "→": "->", "∈": " in ",
            "≈": "~", "≠": "!=", "θ": "theta", "…": "...",
            "–": "-", "“": '"', "”": '"', "‘": "'", "’": "'",
            # Mac key symbols: not in the standard PDF fonts, so spelled out
            "⌘": "Cmd+", "⇧": "Shift+", "⌥": "Option+", "⌃": "Ctrl+"}
    for k, v in repl.items():
        s = s.replace(k, v)
    return s

def inline(s):
    s = sanitize(s)
    s = s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
    # Hold code spans aside while emphasis is applied. Without this an asterisk
    # inside `floor(x * 256.5)` was read as an italic marker, and the stray
    # <i> landed inside the <font> tag -- which does not fail loudly, it fails
    # as an unparseable paragraph and the whole PDF silently does not get written.
    held = []

    def stash(m):
        held.append(m.group(1))
        return f"\x00{len(held) - 1}\x00"

    s = re.sub(r"`([^`]+)`", stash, s)
    s = re.sub(r"\*\*([^*]+)\*\*", r"<b>\1</b>", s)
    s = re.sub(r"(?<![\w*])\*([^*]+)\*(?![\w*])", r"<i>\1</i>", s)
    s = re.sub(
        r"\x00(\d+)\x00",
        lambda m: f'<font face="Courier" size="8.5" color="#333B45">{held[int(m.group(1))]}</font>',
        s,
    )
    return s

body = ParagraphStyle("body", fontName="Helvetica", fontSize=9.5, leading=13.5,
                      textColor=INK, spaceAfter=5, alignment=TA_LEFT)
bullet = ParagraphStyle("bullet", parent=body, leftIndent=14, bulletIndent=4, spaceAfter=3.5)
h1 = ParagraphStyle("h1", fontName="Helvetica-Bold", fontSize=19, leading=23,
                    textColor=INK, spaceBefore=0, spaceAfter=4)
h2 = ParagraphStyle("h2", fontName="Helvetica-Bold", fontSize=13, leading=16,
                    textColor=INK, spaceBefore=14, spaceAfter=5)
h3 = ParagraphStyle("h3", fontName="Helvetica-Bold", fontSize=10.5, leading=13,
                    textColor=INK, spaceBefore=10, spaceAfter=4)
meta = ParagraphStyle("meta", parent=body, textColor=DIM, fontSize=9)
cell = ParagraphStyle("cell", parent=body, fontSize=8.5, leading=11, spaceAfter=0)
cellh = ParagraphStyle("cellh", parent=cell, fontName="Helvetica-Bold")
codestyle = ParagraphStyle("code", fontName="Courier", fontSize=8, leading=10.5, textColor=INK)

story = []
lines = sanitize(open(SRC).read()).split("\n")
i = 0
first_h1 = True

def flush_table(rows):
    ncols = len(rows[0])
    data = [[Paragraph(inline_cell, cellh if r == 0 else cell)
             for inline_cell in map(inline, row)] for r, row in enumerate(rows)]
    avail = 170 * mm
    if ncols == 4:
        widths = [avail * w for w in (0.30, 0.14, 0.12, 0.44)] if "Default" in rows[0] else [avail / 4] * 4
    elif ncols == 3:
        widths = [avail * w for w in (0.40, 0.32, 0.28)]
    else:
        widths = [avail / ncols] * ncols
    # splitInRow: a punchlist row can run longer than a page (P7, P8) — let
    # reportlab (>= 4.0) break a row across pages instead of refusing the table
    t = Table(data, colWidths=widths, repeatRows=1, splitInRow=1)
    t.setStyle(TableStyle([
        ("BACKGROUND", (0, 0), (-1, 0), THBG),
        ("GRID", (0, 0), (-1, -1), 0.4, RULE),
        ("VALIGN", (0, 0), (-1, -1), "TOP"),
        ("TOPPADDING", (0, 0), (-1, -1), 3.5),
        ("BOTTOMPADDING", (0, 0), (-1, -1), 3.5),
        ("LEFTPADDING", (0, 0), (-1, -1), 5),
        ("RIGHTPADDING", (0, 0), (-1, -1), 5),
    ]))
    story.append(Spacer(1, 3))
    story.append(t)
    story.append(Spacer(1, 6))

while i < len(lines):
    ln = lines[i]
    if ln.startswith("```"):
        block = []
        i += 1
        while i < len(lines) and not lines[i].startswith("```"):
            block.append(lines[i]); i += 1
        i += 1
        t = Table([[Preformatted("\n".join(block), codestyle)]], colWidths=[170 * mm])
        t.setStyle(TableStyle([("BACKGROUND", (0, 0), (-1, -1), CODEBG),
                               ("BOX", (0, 0), (-1, -1), 0.4, RULE),
                               ("TOPPADDING", (0, 0), (-1, -1), 6),
                               ("BOTTOMPADDING", (0, 0), (-1, -1), 6),
                               ("LEFTPADDING", (0, 0), (-1, -1), 8)]))
        story.append(Spacer(1, 2)); story.append(t); story.append(Spacer(1, 5))
        continue
    if ln.startswith("|"):
        rows = []
        while i < len(lines) and lines[i].startswith("|"):
            cells = [c.strip() for c in lines[i].strip().strip("|").split("|")]
            if not all(re.fullmatch(r":?-{3,}:?", c) for c in cells):
                rows.append(cells)
            i += 1
        if rows:
            flush_table(rows)
        continue
    if ln.startswith("# "):
        story.append(Paragraph(inline(ln[2:]), h1))
        if first_h1:
            story.append(HRFlowable(width="100%", thickness=1.4, color=ACCENT,
                                    spaceBefore=2, spaceAfter=8))
            first_h1 = False
        i += 1; continue
    if ln.startswith("## "):
        story.append(KeepTogether([Paragraph(inline(ln[3:]), h2),
                                   HRFlowable(width="100%", thickness=0.5, color=RULE,
                                              spaceBefore=0, spaceAfter=6)]))
        i += 1; continue
    if ln.startswith("### "):
        story.append(Paragraph(inline(ln[4:]), h3)); i += 1; continue
    if ln.strip() == "---":
        i += 1; continue
    m = re.match(r"^(\s*)([-*]|\d+\.)\s+(.*)", ln)
    if m:
        indent, marker, text = m.groups()
        # gather continuation lines
        j = i + 1
        while j < len(lines) and lines[j].strip() and not re.match(r"^(\s*)([-*]|\d+\.)\s+", lines[j]) \
              and not lines[j].startswith(("#", "|", "```")):
            text += " " + lines[j].strip(); j += 1
        i = j
        b = marker if marker[0].isdigit() else "•"
        st = ParagraphStyle("b2", parent=bullet, leftIndent=14 + (14 if indent else 0))
        story.append(Paragraph(inline(text), st, bulletText=b))
        continue
    if ln.strip():
        text = ln.strip()
        j = i + 1
        while j < len(lines) and lines[j].strip() and not lines[j].startswith(("#", "|", "```", "---")) \
              and not re.match(r"^(\s*)([-*]|\d+\.)\s+", lines[j]):
            text += " " + lines[j].strip(); j += 1
        i = j
        style = meta if text.startswith("**Version") or text.startswith("**Status") else body
        story.append(Paragraph(inline(text), style))
        continue
    i += 1

def on_page(canvas, doc):
    canvas.saveState()
    canvas.setFont("Helvetica", 7.5)
    canvas.setFillColor(DIM)
    canvas.drawString(20 * mm, 285 * mm, sanitize(HDR_L))
    canvas.drawRightString(190 * mm, 285 * mm, sanitize(HDR_R))
    canvas.setStrokeColor(RULE); canvas.setLineWidth(0.4)
    canvas.line(20 * mm, 283.5 * mm, 190 * mm, 283.5 * mm)
    canvas.drawCentredString(105 * mm, 12 * mm, f"{doc.page}")
    canvas.restoreState()

docT = BaseDocTemplate(OUT, pagesize=A4,
                       leftMargin=20 * mm, rightMargin=20 * mm,
                       topMargin=22 * mm, bottomMargin=20 * mm,
                       title=sanitize(HDR_L),
                       author="")
frame = Frame(20 * mm, 20 * mm, 170 * mm, 257 * mm, id="main")
docT.addPageTemplates([PageTemplate(id="p", frames=[frame], onPage=on_page)])
docT.build(story)
print("wrote", OUT)
