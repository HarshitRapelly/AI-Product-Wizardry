"""Builds the downloadable Word template of an assignment from its config (the template block of the assignment PDF).

    python scripts/build-assignment-template.py scripts/content/assignment-module1.json

Writes public/<template.download> (e.g. public/assignments/foundations-of-product-management-template.docx):
the module heading, the template fields ("Product Name:"), the answer table with its column headings and empty rows,
and the references line. Students fill it in and export it as PDF. Needs python-docx (pip install python-docx).
"""
import json
import sys
from pathlib import Path

from docx import Document
from docx.enum.table import WD_TABLE_ALIGNMENT
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Pt, RGBColor

ROOT = Path(__file__).resolve().parent.parent


def shade(cell, hex_fill):
    tc_pr = cell._tc.get_or_add_tcPr()
    shd = OxmlElement("w:shd")
    shd.set(qn("w:val"), "clear")
    shd.set(qn("w:color"), "auto")
    shd.set(qn("w:fill"), hex_fill)
    tc_pr.append(shd)


def main(cfg_path):
    a = json.loads(Path(cfg_path).read_text(encoding="utf-8"))["assignment"]
    t = a["template"]
    out = ROOT / "public" / t["download"].lstrip("/")
    module_no = a["module_id"] - 1

    doc = Document()
    style = doc.styles["Normal"]
    style.font.name = "Arial"
    style.font.size = Pt(11)
    doc.core_properties.title = f"Module {module_no}: {a['title']} — assignment template"
    doc.core_properties.author = "AI Product Wizardry"

    h = doc.add_paragraph()
    h.alignment = WD_ALIGN_PARAGRAPH.CENTER
    run = h.add_run(f"Module {module_no}: {a['title']}")
    run.bold = True
    run.font.size = Pt(15)
    run.font.color.rgb = RGBColor(0xC0, 0x50, 0x1F)

    for f in t.get("fields", []):
        p = doc.add_paragraph()
        r = p.add_run(f"{f['label']}: ")
        r.bold = True

    table_cfg = t.get("table")
    if table_cfg:
        cols = table_cfg["columns"]
        rows = int(table_cfg.get("empty_rows", 6))
        table = doc.add_table(rows=rows + 1, cols=len(cols))
        table.style = "Table Grid"
        table.alignment = WD_TABLE_ALIGNMENT.CENTER
        for i, c in enumerate(cols):
            cell = table.rows[0].cells[i]
            cell.text = ""
            r = cell.paragraphs[0].add_run(c["label"])
            r.bold = True
            cell.paragraphs[0].alignment = WD_ALIGN_PARAGRAPH.CENTER
            shade(cell, "FBE6CF")
        # Repeat the heading row on every page of a long table.
        tr_pr = table.rows[0]._tr.get_or_add_trPr()
        hdr = OxmlElement("w:tblHeader")
        hdr.set(qn("w:val"), "true")
        tr_pr.append(hdr)

    refs = t.get("references")
    if refs:
        doc.add_paragraph()
        p = doc.add_paragraph()
        p.add_run(refs["label"]).bold = True
        doc.add_paragraph()

    out.parent.mkdir(parents=True, exist_ok=True)
    doc.save(out)
    print(f"wrote {out.relative_to(ROOT).as_posix()}")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: build-assignment-template.py <assignment config.json>")
    main(sys.argv[1])
