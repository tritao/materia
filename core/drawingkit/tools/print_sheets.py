# /// script
# requires-python = ">=3.10"
# dependencies = ["reportlab>=4,<5", "svglib>=1.6,<2", "pikepdf>=9,<11", "pillow>=10"]
# ///
"""Combine trusted DrawingKit SVG sheets into a vector PDF/A-2b in argument order."""
import argparse
from datetime import datetime, timezone
from io import BytesIO
from pathlib import Path
import re
import struct
import unicodedata
from xml.etree import ElementTree
import zipfile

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


def srgb_profile() -> bytes:
    """The sRGB colour profile, the same bytes every time: LittleCMS writes the current time in its header."""
    profile = bytearray(ImageCms.ImageCmsProfile(ImageCms.createProfile("sRGB")).tobytes())
    # The ICC header's creation date: year, month, day, hour, minute and second.
    struct.pack_into(">6H", profile, 24, 2000, 1, 1, 0, 0, 0)
    return bytes(profile)


def archive(data: bytes, title: str) -> bytes:
    """Add what PDF/A needs beyond embedded fonts: a colour profile and matching metadata."""
    out = BytesIO()
    with pikepdf.open(BytesIO(data)) as pdf:
        profile = pdf.make_stream(srgb_profile())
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
        pdf.save(out)
    return out.getvalue()


def register_pdf_font(font: Path) -> None:
    pdfmetrics.registerFont(TTFont(FONT, str(font)))
    register_font(FONT, str(font))


def render(paths: list[Path], title: str) -> bytes:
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
    return archive(output.getvalue(), title)


def unique_name(label: str, used: set[str]) -> str:
    # Keep one portable path component, including on case-insensitive filesystems.
    text = unicodedata.normalize("NFC", label)
    text = re.sub(r'[<>:"/\\|?*\x00-\x1f]', "-", text)
    stem = " ".join(text.split()).strip(" .")
    stem = stem.encode()[:220].decode(errors="ignore").rstrip(" .") or "Sheet"
    if re.match(r"^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)", stem, re.I):
        stem = "_" + stem
    candidate = stem
    index = 2
    while candidate.casefold() in used:
        candidate = f"{stem} ({index})"
        index += 1
    used.add(candidate.casefold())
    return candidate + ".pdf"


def print_sheets(paths: list[Path], destination: Path, font: Path) -> None:
    register_pdf_font(font)
    destination.write_bytes(render(paths, destination.stem))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--font", type=Path, required=True, help="Liberation Sans, embedded in the output")
    parser.add_argument("output", type=Path)
    parser.add_argument("sheets", nargs="+", type=Path)
    parser.add_argument("--name", action="append", default=[])
    args = parser.parse_args()
    if args.output.suffix.lower() == ".zip":
        if len(args.name) != len(args.sheets):
            parser.error("Provide one --name per sheet for ZIP export")
        register_pdf_font(args.font)
        used = set()
        with zipfile.ZipFile(args.output, "w") as archive_zip:
            for path, label in zip(args.sheets, args.name):
                name = unique_name(label, used)
                archive_zip.writestr(name, render([path], name[:-4]))
    elif args.output.suffix.lower() == ".pdf" and not args.name:
        print_sheets(args.sheets, args.output, args.font)
    else:
        parser.error("Choose a PDF or a ZIP with one name per sheet")
