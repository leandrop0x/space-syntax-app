#!/usr/bin/env python3
"""One source, two outputs: .docx via python-docx and .html for Chrome to print.

Keeping both emitters behind one parse is the point -- a paper and its PDF that
drift apart are worse than either alone.
"""
import re, sys, html, pathlib
from docx import Document
from docx.shared import Pt, Cm, RGBColor, Emu
from docx.enum.text import WD_ALIGN_PARAGRAPH, WD_LINE_SPACING
from docx.enum.section import WD_SECTION
from docx.enum.table import WD_TABLE_ALIGNMENT
from docx.oxml.ns import qn
from docx.oxml import OxmlElement

SP = pathlib.Path(__file__).parent

# ---------------------------------------------------------------- parsing ----

def parse(text):
    blocks, i = [], 0
    lines = text.split("\n")
    while i < len(lines):
        ln = lines[i]
        s = ln.strip()
        if not s:
            i += 1; continue
        if s.startswith("#TABLE "):
            cap = s[7:]
            rows = []
            i += 1
            while i < len(lines) and "|" in lines[i]:
                rows.append([c.strip() for c in lines[i].split("|")])
                i += 1
            blocks.append(("table", cap, rows))
            continue
        m = re.match(r"#(\w+)\s*(.*)$", s)
        if m:
            tag, rest = m.group(1).lower(), m.group(2)
            if tag == "figure":
                path, _, cap = rest.partition(" ")
                blocks.append(("figure", path, cap))
            else:
                blocks.append((tag, rest))
            i += 1; continue
        if s.startswith("### "):
            blocks.append(("h3", s[4:]))
        elif s.startswith("## "):
            blocks.append(("h2", s[3:]))
        elif s.startswith("# "):
            blocks.append(("h1", s[2:]))
        elif s.startswith("- "):
            blocks.append(("li", s[2:]))
        else:
            blocks.append(("p", s))
        i += 1
    return blocks


TOKEN = re.compile(r"(\*\*.+?\*\*|\*[^*]+?\*|`[^`]+?`)")

def runs(text):
    """-> [(text, bold, italic, mono)]"""
    out = []
    for part in TOKEN.split(text):
        if not part:
            continue
        if part.startswith("**") and part.endswith("**"):
            out.append((part[2:-2], True, False, False))
        elif part.startswith("*") and part.endswith("*"):
            out.append((part[1:-1], False, True, False))
        elif part.startswith("`") and part.endswith("`"):
            out.append((part[1:-1], False, False, True))
        else:
            out.append((part, False, False, False))
    return out

# ------------------------------------------------------------------ docx ----

SERIF, MONO = "Times New Roman", "Consolas"

def _shade(cell, hexcolor):
    el = OxmlElement("w:shd")
    el.set(qn("w:val"), "clear"); el.set(qn("w:fill"), hexcolor)
    cell._tc.get_or_add_tcPr().append(el)

def add_runs(par, text, size=10.5, color=None):
    for t, b, it, mono in runs(text):
        r = par.add_run(t)
        r.font.name = MONO if mono else SERIF
        r.font.size = Pt(size - 1 if mono else size)
        r.bold, r.italic = b, it
        if color:
            r.font.color.rgb = color

def build_docx(blocks, out, kind):
    doc = Document()
    st = doc.styles["Normal"]
    st.font.name = SERIF; st.font.size = Pt(10.5)
    st.paragraph_format.space_after = Pt(6)
    st.paragraph_format.line_spacing_rule = WD_LINE_SPACING.SINGLE
    for s in doc.sections:
        s.page_width, s.page_height = Cm(21), Cm(29.7)
        s.left_margin = s.right_margin = Cm(2.5)
        s.top_margin = s.bottom_margin = Cm(2.5)
    usable = Emu(s.page_width - s.left_margin - s.right_margin)

    def P(align=WD_ALIGN_PARAGRAPH.JUSTIFY, before=0, after=6, indent=0):
        p = doc.add_paragraph()
        p.alignment = align
        p.paragraph_format.space_before = Pt(before)
        p.paragraph_format.space_after = Pt(after)
        if indent:
            p.paragraph_format.left_indent = Cm(indent)
        return p

    for b in blocks:
        k = b[0]
        if k == "title":
            p = P(WD_ALIGN_PARAGRAPH.LEFT, 0, 10)
            r = p.add_run(b[1]); r.bold = True; r.font.size = Pt(17); r.font.name = SERIF
        elif k == "author":
            p = P(WD_ALIGN_PARAGRAPH.LEFT, 0, 2)
            r = p.add_run(b[1]); r.font.size = Pt(11.5); r.bold = True
        elif k == "affil":
            p = P(WD_ALIGN_PARAGRAPH.LEFT, 0, 14)
            r = p.add_run(b[1]); r.font.size = Pt(10); r.italic = True
        elif k == "abstract":
            p = P(WD_ALIGN_PARAGRAPH.LEFT, 0, 3)
            r = p.add_run("ABSTRACT"); r.bold = True; r.font.size = Pt(9.5)
            p = P(after=8, indent=0.0)
            add_runs(p, b[1], 9.5)
        elif k == "keywords":
            p = P(after=16)
            r = p.add_run("KEYWORDS  "); r.bold = True; r.font.size = Pt(9.5)
            r = p.add_run(b[1]); r.font.size = Pt(9.5)
        elif k == "eq":
            p = P(WD_ALIGN_PARAGRAPH.CENTER, 4, 6)
            r = p.add_run(b[1]); r.italic = True; r.font.size = Pt(11)
        elif k in ("h1", "h2"):
            p = P(WD_ALIGN_PARAGRAPH.LEFT, 14, 5)
            r = p.add_run(b[1]); r.bold = True; r.font.size = Pt(12.5)
        elif k == "h3":
            p = P(WD_ALIGN_PARAGRAPH.LEFT, 9, 4)
            r = p.add_run(b[1]); r.bold = True; r.font.size = Pt(10.5); r.italic = True
        elif k == "li":
            p = doc.add_paragraph(style="List Bullet")
            p.paragraph_format.space_after = Pt(3)
            add_runs(p, b[1])
        elif k == "ref":
            p = P(WD_ALIGN_PARAGRAPH.LEFT, 0, 4)
            p.paragraph_format.left_indent = Cm(0.75)
            p.paragraph_format.first_line_indent = Cm(-0.75)
            add_runs(p, b[1], 9.5)
        elif k == "figure":
            _, path, cap = b
            doc.add_picture(str(SP / path), width=usable)
            doc.paragraphs[-1].alignment = WD_ALIGN_PARAGRAPH.CENTER
            p = P(WD_ALIGN_PARAGRAPH.LEFT, 4, 12)
            add_runs(p, cap, 9)
        elif k == "table":
            _, cap, rows = b
            if cap:
                p = P(WD_ALIGN_PARAGRAPH.LEFT, 8, 3)
                r = p.add_run(cap); r.bold = True; r.font.size = Pt(9)
            ncol = max(len(r) for r in rows)
            t = doc.add_table(rows=0, cols=ncol)
            t.style = "Table Grid"; t.alignment = WD_TABLE_ALIGNMENT.LEFT
            colw = int(usable / ncol)
            for ri, row in enumerate(rows):
                cells = t.add_row().cells
                for ci in range(ncol):
                    cells[ci].width = Emu(colw)
                    par = cells[ci].paragraphs[0]
                    par.paragraph_format.space_after = Pt(2)
                    par.paragraph_format.space_before = Pt(2)
                    txt = row[ci] if ci < len(row) else ""
                    add_runs(par, txt, 9)
                    if ri == 0:
                        for r_ in par.runs: r_.bold = True
                        _shade(cells[ci], "EDF1F4")
            P(after=10)
        # ---- letter-specific ----
        elif k == "letterhead":
            p = P(WD_ALIGN_PARAGRAPH.LEFT, 0, 1)
            r = p.add_run(b[1]); r.bold = True; r.font.size = Pt(13)
        elif k == "lettersub":
            p = P(WD_ALIGN_PARAGRAPH.LEFT, 0, 22)
            r = p.add_run(b[1]); r.font.size = Pt(9.5); r.font.color.rgb = RGBColor(0x55,0x5F,0x6A)
        elif k == "date":
            p = P(WD_ALIGN_PARAGRAPH.LEFT, 0, 18)
            r = p.add_run(b[1]); r.font.size = Pt(10.5)
        elif k == "to":
            p = P(WD_ALIGN_PARAGRAPH.LEFT, 0, 1)
            r = p.add_run(b[1]); r.font.size = Pt(10.5)
        elif k == "tosub":
            p = P(WD_ALIGN_PARAGRAPH.LEFT, 0, 18)
            r = p.add_run(b[1]); r.font.size = Pt(10.5)
        elif k == "salutation":
            p = P(WD_ALIGN_PARAGRAPH.LEFT, 0, 10)
            r = p.add_run(b[1]); r.font.size = Pt(10.5)
        elif k == "signoff":
            p = P(WD_ALIGN_PARAGRAPH.LEFT, 26, 4)
            r = p.add_run(b[1]); r.font.size = Pt(10.5); r.bold = True
        elif k == "encl":
            p = P(WD_ALIGN_PARAGRAPH.LEFT, 22, 0)
            add_runs(p, b[1], 9)
        else:
            add_runs(P(), b[1])
    doc.save(out)
    return out

# ------------------------------------------------------------------ html ----

def esc(t):
    out = []
    for txt, b, it, mono in runs(t):
        e = html.escape(txt)
        if b: e = f"<strong>{e}</strong>"
        if it: e = f"<em>{e}</em>"
        if mono: e = f"<code>{e}</code>"
        out.append(e)
    return "".join(out)

CSS = """
@page{size:A4;margin:25mm}
*{box-sizing:border-box}
body{font:10.5pt/1.5 "Times New Roman",Times,serif;color:#12161B;margin:0;
     -webkit-print-color-adjust:exact;print-color-adjust:exact}
p{margin:0 0 6pt;text-align:justify}
code{font-family:Consolas,"IBM Plex Mono",monospace;font-size:9.4pt}
.title{font-size:17pt;font-weight:700;line-height:1.15;margin:0 0 10pt;text-align:left}
.author{font-size:11.5pt;font-weight:700;margin:0 0 2pt}
.affil{font-size:10pt;font-style:italic;margin:0 0 14pt;color:#333}
.lab{font-size:9.5pt;font-weight:700;margin:0 0 3pt}
.abstract{font-size:9.5pt;margin:0 0 8pt;text-align:justify}
.kw{font-size:9.5pt;margin:0 0 16pt}
h2{font-size:12.5pt;font-weight:700;margin:14pt 0 5pt;page-break-after:avoid}
h3{font-size:10.5pt;font-weight:700;font-style:italic;margin:9pt 0 4pt;page-break-after:avoid}
.eq{text-align:center;font-style:italic;font-size:11pt;margin:5pt 0 7pt}
ul{margin:0 0 6pt;padding-left:16pt}li{margin-bottom:3pt;text-align:justify}
figure{margin:8pt 0 12pt;page-break-inside:avoid}
figure img{width:100%;display:block}
figcaption{font-size:9pt;margin-top:5pt;text-align:left}
table{border-collapse:collapse;width:100%;font-size:9pt;margin:0 0 10pt;page-break-inside:avoid}
caption{caption-side:top;text-align:left;font-weight:700;font-size:9pt;padding-bottom:3pt}
th,td{border:0.6pt solid #9AA3AC;padding:3pt 5pt;text-align:left;vertical-align:top}
th{background:#EDF1F4;font-weight:700}
.ref{font-size:9.5pt;padding-left:0.75cm;text-indent:-0.75cm;margin:0 0 4pt;text-align:left}
.lh{font-size:13pt;font-weight:700;margin:0 0 1pt}
.lhs{font-size:9.5pt;color:#555F6A;margin:0 0 22pt}
.date{margin:0 0 18pt}.to{margin:0 0 1pt}.tosub{margin:0 0 18pt}
.sal{margin:0 0 10pt}.sign{margin:26pt 0 4pt;font-weight:700}
.encl{margin:22pt 0 0;font-size:9pt}
"""

def build_html(blocks, out):
    o = ['<meta charset="utf-8"><style>' + CSS + "</style>"]
    inlist = False
    def close():
        nonlocal inlist
        if inlist: o.append("</ul>"); inlist = False
    for b in blocks:
        k = b[0]
        if k != "li": close()
        if k == "title": o.append(f'<div class="title">{esc(b[1])}</div>')
        elif k == "author": o.append(f'<div class="author">{esc(b[1])}</div>')
        elif k == "affil": o.append(f'<div class="affil">{esc(b[1])}</div>')
        elif k == "abstract":
            o.append('<div class="lab">ABSTRACT</div>')
            o.append(f'<div class="abstract">{esc(b[1])}</div>')
        elif k == "keywords":
            o.append(f'<div class="kw"><strong>KEYWORDS</strong>&nbsp; {esc(b[1])}</div>')
        elif k == "eq": o.append(f'<div class="eq">{esc(b[1])}</div>')
        elif k in ("h1","h2"): o.append(f"<h2>{esc(b[1])}</h2>")
        elif k == "h3": o.append(f"<h3>{esc(b[1])}</h3>")
        elif k == "li":
            if not inlist: o.append("<ul>"); inlist = True
            o.append(f"<li>{esc(b[1])}</li>")
        elif k == "ref": o.append(f'<p class="ref">{esc(b[1])}</p>')
        elif k == "figure":
            _, path, cap = b
            o.append(f'<figure><img src="{path}"><figcaption>{esc(cap)}</figcaption></figure>')
        elif k == "table":
            _, cap, rows = b
            t = ["<table>"]
            if cap: t.append(f"<caption>{esc(cap)}</caption>")
            for ri, row in enumerate(rows):
                tag = "th" if ri == 0 else "td"
                t.append("<tr>" + "".join(f"<{tag}>{esc(c)}</{tag}>" for c in row) + "</tr>")
            t.append("</table>")
            o.append("".join(t))
        elif k == "letterhead": o.append(f'<div class="lh">{esc(b[1])}</div>')
        elif k == "lettersub": o.append(f'<div class="lhs">{esc(b[1])}</div>')
        elif k == "date": o.append(f'<div class="date">{esc(b[1])}</div>')
        elif k == "to": o.append(f'<div class="to">{esc(b[1])}</div>')
        elif k == "tosub": o.append(f'<div class="tosub">{esc(b[1])}</div>')
        elif k == "salutation": o.append(f'<div class="sal">{esc(b[1])}</div>')
        elif k == "signoff": o.append(f'<div class="sign">{esc(b[1])}</div>')
        elif k == "encl": o.append(f'<p class="encl">{esc(b[1])}</p>')
        else: o.append(f"<p>{esc(b[1])}</p>")
    close()
    pathlib.Path(out).write_text("\n".join(o))
    return out


if __name__ == "__main__":
    src, base, kind = sys.argv[1], sys.argv[2], sys.argv[3]
    blocks = parse((SP / src).read_text())
    build_docx(blocks, SP / (base + ".docx"), kind)
    build_html(blocks, SP / (base + ".html"))
    print(f"{base}: {len(blocks)} blocks -> .docx + .html")
