# /// script
# requires-python = ">=3.10"
# dependencies = ["reportlab>=4,<5", "svglib>=1.6,<2"]
# ///
"""Combine trusted DrawingKit SVG sheets into a vector PDF in argument order."""
import argparse
from io import BytesIO
from pathlib import Path
from xml.etree import ElementTree

from reportlab.graphics import renderPDF
from reportlab.lib.units import mm
from reportlab.pdfgen.canvas import Canvas
from svglib.svglib import svg2rlg


def print_sheets(paths: list[Path], destination: Path) -> None:
    output = BytesIO()
    pdf = Canvas(output, pageCompression=1)
    pdf.setTitle(destination.stem)
    for path in paths:
        data = path.read_bytes()
        root = ElementTree.fromstring(data)
        dimensions = [root.attrib[key] for key in ("width", "height")]
        if not all(value.endswith("mm") for value in dimensions):
            raise ValueError(f"{path} requires physical dimensions in mm")
        width, height = (float(value[:-2]) * mm for value in dimensions)
        drawing = svg2rlg(BytesIO(data))
        if drawing is None or abs(drawing.width - width) > 0.01 or abs(drawing.height - height) > 0.01:
            raise ValueError(f"Cannot preserve physical size of {path}")
        pdf.setPageSize((width, height))
        renderPDF.draw(drawing, pdf, 0, 0)
        pdf.showPage()
    pdf.save()
    destination.write_bytes(output.getvalue())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("sheets", nargs="+", type=Path)
    args = parser.parse_args()
    if args.output.suffix.lower() != ".pdf":
        parser.error("Output must be a PDF")
    print_sheets(args.sheets, args.output)
