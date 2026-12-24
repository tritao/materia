# /// script
# requires-python = ">=3.10"
# dependencies = ["reportlab>=4,<5", "svglib>=1.6,<2", "pikepdf>=9,<11", "pillow>=10"]
# ///
"""Combine trusted DrawingKit SVG sheets into a vector PDF/A-2b in argument order."""
import argparse
from datetime import datetime, timezone
from io import BytesIO
from pathlib import Path
from xml.etree import ElementTree

import pikepdf
from PIL import ImageCms
from reportlab.graphics import renderPDF
from reportlab.lib.units import mm
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.pdfgen.canvas import Canvas
from svglib.fonts import register_font
from svglib.svglib import svg2rlg

# svglib looks fonts up by one plain name and otherwise takes whatever the system offers.
FONT = "LiberationSans"


def archive(data: bytes, title: str, destination: Path) -> None:
    """Add what PDF/A needs beyond embedded fonts: a colour profile and matching metadata."""
    with pikepdf.open(BytesIO(data)) as pdf:
        profile = pdf.make_stream(ImageCms.ImageCmsProfile(ImageCms.createProfile("sRGB")).tobytes())
        profile.N = 3
        pdf.Root.OutputIntents = pikepdf.Array([pdf.make_indirect(pikepdf.Dictionary(
            Type=pikepdf.Name.OutputIntent, S=pikepdf.Name.GTS_PDFA1, OutputConditionIdentifier="sRGB",
            Info="sRGB", DestOutputProfile=profile))])
        now = datetime.now(timezone.utc).replace(microsecond=0)
        # The document information must repeat the XMP values exactly, so write only these.
        for key in list(pdf.docinfo.keys()):
            del pdf.docinfo[key]
        with pdf.open_metadata(set_pikepdf_as_editor=False) as meta:
            meta["pdfaid:part"] = "2"
            meta["pdfaid:conformance"] = "B"
            meta["dc:title"] = title
            meta["xmp:CreatorTool"] = "Materia"
            meta["xmp:CreateDate"] = meta["xmp:ModifyDate"] = now.isoformat()
        pdf.docinfo["/Title"] = title
        pdf.docinfo["/Creator"] = "Materia"
        pdf.docinfo["/CreationDate"] = pdf.docinfo["/ModDate"] = now.strftime("D:%Y%m%d%H%M%S+00'00'")
        pdf.save(destination)


def print_sheets(paths: list[Path], destination: Path, font: Path) -> None:
    pdfmetrics.registerFont(TTFont(FONT, str(font)))
    register_font(FONT, str(font))
    output = BytesIO()
    pdf = Canvas(output, pageCompression=1, initialFontName=FONT)
    for path in paths:
        data = path.read_bytes()
        root = ElementTree.fromstring(data)
        root.set("font-family", FONT)
        dimensions = [root.attrib[key] for key in ("width", "height")]
        if not all(value.endswith("mm") for value in dimensions):
            raise ValueError(f"{path} requires physical dimensions in mm")
        width, height = (float(value[:-2]) * mm for value in dimensions)
        drawing = svg2rlg(BytesIO(ElementTree.tostring(root)))
        if drawing is None or abs(drawing.width - width) > 0.01 or abs(drawing.height - height) > 0.01:
            raise ValueError(f"Cannot preserve physical size of {path}")
        pdf.setPageSize((width, height))
        renderPDF.draw(drawing, pdf, 0, 0)
        pdf.showPage()
    pdf.save()
    archive(output.getvalue(), destination.stem, destination)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--font", type=Path, required=True, help="Liberation Sans, embedded in the output")
    parser.add_argument("output", type=Path)
    parser.add_argument("sheets", nargs="+", type=Path)
    args = parser.parse_args()
    if args.output.suffix.lower() != ".pdf":
        parser.error("Output must be a PDF")
    print_sheets(args.sheets, args.output, args.font)
