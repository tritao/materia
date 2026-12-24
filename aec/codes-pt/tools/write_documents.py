# /// script
# requires-python = ">=3.10"
# dependencies = ["python-docx>=1.1,<2"]
# ///
"""Turn the plain drafts of a submission into A4 Word files, so that their authors can complete them."""
import sys
from pathlib import Path

from docx import Document
from docx.shared import Mm, Pt


def write(source: Path, target: Path) -> None:
    document = Document()
    page = document.sections[0]
    page.page_width, page.page_height = Mm(210), Mm(297)
    page.left_margin = page.right_margin = page.top_margin = page.bottom_margin = Mm(20)
    document.styles["Normal"].font.name = "Arial"
    document.styles["Normal"].font.size = Pt(10)
    table = None
    for line in source.read_text(encoding="utf-8").split("\n"):
        if line.startswith("\t"):
            cells = line[1:].split("\t")
            if table is None:
                table = document.add_table(rows=0, cols=len(cells), style="Table Grid")
            head = len(table.rows) == 0
            for cell, text in zip(table.add_row().cells, cells, strict=True):
                run = cell.paragraphs[0].add_run(text)
                run.bold, run.font.size = head, Pt(8)
            continue
        table = None
        if line.startswith("# "):
            document.add_heading(line[2:], 1)
        elif line.startswith("## "):
            document.add_heading(line[3:], 2)
        elif line:
            document.add_paragraph(line)
    document.save(target)


if __name__ == "__main__":
    paths = [Path(value) for value in sys.argv[1:]]
    for source, target in zip(paths[::2], paths[1::2], strict=True):
        write(source, target)
