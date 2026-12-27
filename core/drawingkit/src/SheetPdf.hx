package drawingkit;

import drawingkit.PdfFont.GlyphRun;
import drawingkit.PdfZip.ZipEntry;
import drawingkit.Sheet.Mark;
import drawingkit.Sheet.MarkStyle;
import std.Comparison;
import std.bytes.Bytes;
import std.bytes.BytesBuffer;
import std.compression.Deflate;
import std.crypto.Sha256;
import std.encoding.Base64;
import std.encoding.Hex;
import std.fs.Files;
import std.text.Numbers;
import std.text.StringBuilder;
import std.time.DateTime;

private struct RgbColor {
  public final r:Float;
  public final g:Float;
  public final b:Float;
}

/**
 * Pure-Haxe, zero-dependency, Wasm-safe (`host`, `wasm32`, `wasm-gc`) vector PDF/A-2b writer and ZIP bundler.
 * Validates every page before rendering or touching the destination.
 */
class SheetPdf {
  static inline final PT_PER_MM = 72.0 / 25.4;
  static inline final CIRCLE_KAPPA = 0.5522847498307936;

  @:processWide("the compressed static sRGB ICC profile stream, published whole and never changed")
  static var cachedCompressedIcc:Null<Bytes> = null;

  /** Renders one or more validated sheets into PDF/A-2b bytes. */
  public static function render(pages:Array<Sheet>, title:String = "Sheets"):Result<Bytes, String> {
    if (pages.length == 0) return Err("No sheets to export");
    for (page in pages) {
      final issue = page.problem();
      if (issue != "") return Err('Sheet #${page.id}: $issue');
    }
    final font = PdfFont.load()?;
    final compressedIcc = loadCompressedIcc()?;
    final docTitle = title.trim() == "" ? "Sheets" : title.trim();
    return Ok(buildPdf(pages, docTitle, font, compressedIcc, DateTime.now()));
  }

  /**
   * Validate, render, and atomically write sheets to a single multi-page PDF/A-2b (`.pdf`)
   * or a ZIP bundle of single-page PDF/A-2b files (`.zip`, when `names` is supplied).
   */
  public static function write(pages:Array<Sheet>, destination:String, ?names:Array<String>):Result<Void, String> {
    if (pages.length == 0) return Err("No sheets to export");
    if (names != null && names.length != pages.length) return Err("Each sheet needs a PDF filename");
    final extension = names == null ? ".pdf" : ".zip";
    if (!destination.toLowerCase().endsWith(extension)) return Err('Choose a filename ending in $extension');
    for (page in pages) {
      final issue = page.problem();
      if (issue != "") return Err('Sheet #${page.id}: $issue');
    }
    final font = PdfFont.load()?;
    final compressedIcc = loadCompressedIcc()?;
    final now = DateTime.now();
    final bytes = if (names == null) {
      buildPdf(pages, destinationStem(destination), font, compressedIcc, now);
    } else {
      final used:Map<String, Bool> = [];
      final entries:Array<ZipEntry> = [];
      for (i in 0...pages.length) {
        final entryName = PdfZip.uniqueName(names[i], used);
        final pageTitle = entryName.endsWith(".pdf")
          ? entryName.substring(0, entryName.length - 4)
          : entryName;
        final pdfBytes = buildPdf([pages[i]], pageTitle, font, compressedIcc, now);
        entries.push(new ZipEntry(entryName, pdfBytes));
      }
      PdfZip.build(entries, now);
    };
    return switch Files.writeAtomic(destination, bytes) {
      case Ok(): Ok();
      case Err(e): Err('Cannot save PDF: $e');
    };
  }

  static function loadCompressedIcc():Result<Bytes, String> {
    final existing = cachedCompressedIcc;
    if (existing != null) return Ok(existing);
    final raw = switch Base64.decode(Embed.text("../assets/srgb.icc.base64")) {
      case Ok(bytes): bytes;
      case Err(e): return Err('Cannot decode embedded sRGB ICC profile: $e');
    };
    final compressed = Deflate.compressZlib(raw);
    cachedCompressedIcc = compressed;
    return Ok(compressed);
  }

  static function destinationStem(path:String):String {
    var start = 0;
    for (i in 0...path.length) {
      final ch = path.charCodeAt(i);
      if (ch == "/".code || ch == "\\".code) start = i + 1;
    }
    final base = path.substring(start);
    final dot = base.lastIndexOf(".");
    final stem = (dot > 0 ? base.substring(0, dot) : base).trim();
    return stem == "" ? "Sheets" : stem;
  }

  static function buildPdf(pages:Array<Sheet>, title:String, font:PdfFont, compressedIcc:Bytes,
      now:DateTime):Bytes {
    final directGids:Map<Int, Int> = [];
    final fallbackGids:Map<Int, Int> = [];
    final pageStreams:Array<Bytes> = [];
    for (page in pages) {
      final content = renderPageStream(page, font, directGids, fallbackGids);
      pageStreams.push(Deflate.compressZlib(Bytes.ofString(content)));
    }

    // Collect and sort all used glyph IDs for compact `/W` widths and `/ToUnicode` CMap.
    final usedSet:Map<Int, Bool> = [];
    for (gid => _ in directGids) usedSet.set(gid, true);
    for (gid => _ in fallbackGids) usedSet.set(gid, true);
    final usedGids = [for (gid => _ in usedSet) gid];
    usedGids.sort((a, b) -> Comparison.compare(a, b));

    final toUnicodeCompressed = Deflate.compressZlib(PdfFont.buildToUnicodeCMap(usedGids, directGids, fallbackGids));

    // Fixed object numbering:
    // 1: Catalog
    // 2: Pages
    // 3: Type0 Font (/F1)
    // 4: CIDFontType2
    // 5: FontDescriptor
    // 6: FontFile2 stream
    // 7: ToUnicode CMap stream
    // 8: sRGB ICC profile stream
    // 9: OutputIntent
    // 10: XMP Metadata stream (uncompressed per PDF/A-2b)
    // 11: Info dictionary
    // 12..12 + 2*N - 1: Page objects (12 + 2*i) and Content streams (13 + 2*i)
    final catalogId = 1;
    final pagesId = 2;
    final type0Id = 3;
    final cidFontId = 4;
    final fontDescId = 5;
    final fontFileId = 6;
    final toUnicodeId = 7;
    final iccStreamId = 8;
    final outputIntentId = 9;
    final metadataId = 10;
    final infoId = 11;
    final firstPageId = 12;
    final totalObjects = firstPageId - 1 + pages.length * 2;

    final out = new BytesBuffer(16384);
    final offsets:Array<Int> = [];
    offsets.resize(totalObjects + 1, 0);

    // PDF 1.7 header + 4-byte binary comment (>= 0x80) as required by PDF/A-2b.
    out.addString("%PDF-1.7\n%");
    out.addByte(0xE2);
    out.addByte(0xE3);
    out.addByte(0xCF);
    out.addByte(0xD3);
    out.addByte("\n".code);

    function writeObj(id:Int, body:String):Void {
      offsets[id] = out.length;
      out.addString('$id 0 obj\n$body\nendobj\n');
    }

    function writeStreamObj(id:Int, dictInner:String, data:Bytes):Void {
      offsets[id] = out.length;
      out.addString('$id 0 obj\n<< $dictInner /Length ${data.length} >>\nstream\n');
      out.add(data);
      out.addString("\nendstream\nendobj\n");
    }

    // 1: Catalog
    writeObj(catalogId,
      '<< /Type /Catalog /Pages $pagesId 0 R /Metadata $metadataId 0 R /OutputIntents [ $outputIntentId 0 R ] >>');

    // 2: Pages
    final kidsBuf = new StringBuilder();
    for (i in 0...pages.length) {
      if (i > 0) kidsBuf.append(" ");
      kidsBuf.append('${firstPageId + i * 2} 0 R');
    }
    writeObj(pagesId, '<< /Type /Pages /Kids [ ${kidsBuf.toString()} ] /Count ${pages.length} >>');

    // 3: Type0 Font
    writeObj(type0Id,
      '<< /Type /Font /Subtype /Type0 /BaseFont /${font.postScriptName} /Encoding /Identity-H /DescendantFonts [ $cidFontId 0 R ] /ToUnicode $toUnicodeId 0 R >>');

    // 4: CIDFontType2
    final widths = font.buildWidthsArray(usedGids);
    writeObj(cidFontId,
      '<< /Type /Font /Subtype /CIDFontType2 /BaseFont /${font.postScriptName} /CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> /FontDescriptor $fontDescId 0 R /DW 1000 /W $widths /CIDToGIDMap /Identity >>');

    // 5: FontDescriptor
    final bbox = font.fontBBox;
    writeObj(fontDescId,
      '<< /Type /FontDescriptor /FontName /${font.postScriptName} /Flags ${font.flags} /FontBBox [ ${bbox[0]} ${bbox[1]} ${bbox[2]} ${bbox[3]} ] /ItalicAngle ${pdfNum(font.italicAngle)} /Ascent ${font.ascent} /Descent ${font.descent} /CapHeight ${font.capHeight} /StemV ${font.stemV} /FontFile2 $fontFileId 0 R >>');

    // 6: FontFile2 stream
    writeStreamObj(fontFileId, '/Length1 ${font.rawTtf.length} /Filter /FlateDecode', font.compressedTtf);

    // 7: ToUnicode CMap stream
    writeStreamObj(toUnicodeId, '/Filter /FlateDecode', toUnicodeCompressed);

    // 8: sRGB ICC OutputProfile stream
    writeStreamObj(iccStreamId, '/N 3 /Filter /FlateDecode', compressedIcc);

    // 9: OutputIntent (PDF/A-2b)
    writeObj(outputIntentId,
      '<< /Type /OutputIntent /S /GTS_PDFA1 /OutputConditionIdentifier (sRGB) /Info (sRGB) /DestOutputProfile $iccStreamId 0 R >>');

    // 10: XMP Metadata stream (MUST be uncompressed per ISO 19005-2 §6.6.2.2)
    final xmpDate = formatXmpUtc(now);
    final pdfDate = formatPdfUtc(now);
    final xmpBytes = buildXmpMetadata(title, xmpDate);
    writeStreamObj(metadataId, '/Type /Metadata /Subtype /XML', xmpBytes);

    // 11: Document Info dictionary (exact match with XMP properties)
    writeObj(infoId,
      '<< /Title ${pdfTextString(title)} /Creator (Materia) /CreationDate ($pdfDate) /ModDate ($pdfDate) >>');

    // 12..: Page objects & content streams
    for (i in 0...pages.length) {
      final page = pages[i];
      final pageId = firstPageId + i * 2;
      final contentId = pageId + 1;
      final wPt = pdfNum(page.width * PT_PER_MM);
      final hPt = pdfNum(page.height * PT_PER_MM);
      writeObj(pageId,
        '<< /Type /Page /Parent $pagesId 0 R /MediaBox [ 0 0 $wPt $hPt ] /Resources << /Font << /F1 $type0Id 0 R >> >> /Contents $contentId 0 R >>');
      writeStreamObj(contentId, '/Filter /FlateDecode', pageStreams[i]);
    }

    // Deterministic trailer /ID derived via SHA-256 of the body bytes before xref.
    final idHex = Hex.encodeUpper(Sha256.digest(out.getBytes()).sub(0, 16));

    // Exact 20-byte xref table entries (`nnnnnnnnnn ggggg n \n` = 10+1+5+1+1+1+1 = 20 bytes).
    final xrefOffset = out.length;
    out.addString('xref\n0 ${totalObjects + 1}\n');
    out.addString("0000000000 65535 f \n");
    for (id in 1...(totalObjects + 1)) {
      out.addString(pad10(offsets[id]) + " 00000 n \n");
    }

    out.addString('trailer\n<< /Size ${totalObjects + 1} /Root $catalogId 0 R /Info $infoId 0 R /ID [<$idHex> <$idHex>] >>\nstartxref\n$xrefOffset\n%%EOF\n');

    return out.getBytes();
  }

  static function renderPageStream(page:Sheet, font:PdfFont, directGids:Map<Int, Int>,
      fallbackGids:Map<Int, Int>):String {
    final out = new StringBuilder();
    final pageH = page.height * 1.0;

    inline function toX(mmX:Float):Float return mmX * PT_PER_MM;
    inline function toY(mmY:Float):Float return (pageH - mmY) * PT_PER_MM;

    function applyStrokeStyle(color:RgbColor, strokeMm:Float, style:Null<MarkStyle>):Void {
      out.append('${pdfNum(color.r)} ${pdfNum(color.g)} ${pdfNum(color.b)} RG ');
      out.append('${pdfNum(strokeMm * PT_PER_MM)} w ');
      if (style != null) {
        final cap = style.lineCap;
        if (cap != null) {
          final capCode = switch cap.toLowerCase() {
            case "round": 1;
            case "square": 2;
            default: 0;
          };
          out.append('$capCode J ');
        }
        final dash = style.dashArray;
        if (dash != null && dash.trim() != "") {
          final parsed = parseDashArray(dash);
          if (parsed.length > 0) {
            out.append("[");
            for (i in 0...parsed.length) {
              if (i > 0) out.append(" ");
              out.append(pdfNum(parsed[i] * PT_PER_MM));
            }
            out.append("] 0 d ");
          }
        }
      }
    }

    function hasExtraLineState(style:Null<MarkStyle>):Bool {
      if (style == null) return false;
      final cap = style.lineCap;
      final dash = style.dashArray;
      return (cap != null && cap != "") || (dash != null && dash.trim() != "");
    }

    function appendCirclePath(pcx:Float, pcy:Float, rp:Float):Void {
      final kr = rp * CIRCLE_KAPPA;
      out.append('${pdfNum(pcx + rp)} ${pdfNum(pcy)} m ');
      out.append('${pdfNum(pcx + rp)} ${pdfNum(pcy + kr)} ${pdfNum(pcx + kr)} ${pdfNum(pcy + rp)} ${pdfNum(pcx)} ${pdfNum(pcy + rp)} c ');
      out.append('${pdfNum(pcx - kr)} ${pdfNum(pcy + rp)} ${pdfNum(pcx - rp)} ${pdfNum(pcy + kr)} ${pdfNum(pcx - rp)} ${pdfNum(pcy)} c ');
      out.append('${pdfNum(pcx - rp)} ${pdfNum(pcy - kr)} ${pdfNum(pcx - kr)} ${pdfNum(pcy - rp)} ${pdfNum(pcx)} ${pdfNum(pcy - rp)} c ');
      out.append('${pdfNum(pcx + kr)} ${pdfNum(pcy - rp)} ${pdfNum(pcx + rp)} ${pdfNum(pcy - kr)} ${pdfNum(pcx + rp)} ${pdfNum(pcy)} c h ');
    }

    function appendTextRuns(runs:Array<GlyphRun>):Void {
      for (run in runs) {
        final actual = run.actualText;
        if (actual != null) {
          out.append('/Span << /ActualText ${PdfFont.encodeUtf16BeHexString(actual)} >> BDC ');
          out.append('${PdfFont.encodeHexGids(run.gids)} Tj EMC ');
        } else {
          out.append('${PdfFont.encodeHexGids(run.gids)} Tj ');
        }
      }
    }

    function drawMarks(marks:Array<Mark>, styles:Map<Int, MarkStyle>, ox:Float, oy:Float):Void {
      for (index in 0...marks.length) {
        final style = styles.get(index);
        switch marks[index] {
          case Line(x1, y1, x2, y2, ink, stroke):
            if (!Math.isFinite(x1) || !Math.isFinite(y1) || !Math.isFinite(x2) || !Math.isFinite(y2)
              || !Math.isFinite(stroke) || stroke <= 0) {
              continue;
            }
            final color = parseColor(ink);
            if (color == null) continue;
            final wrap = hasExtraLineState(style);
            if (wrap) out.append("q ");
            applyStrokeStyle(color, stroke, style);
            out.append('${pdfNum(toX(ox + x1))} ${pdfNum(toY(oy + y1))} m ${pdfNum(toX(ox + x2))} ${pdfNum(toY(oy + y2))} l S');
            out.append(wrap ? " Q\n" : "\n");

          case Box(x, y, w, h, ink, stroke):
            if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(w) || !Math.isFinite(h)
              || w <= 0 || h <= 0) {
              continue;
            }
            final fillCol = parseColor(ink);
            final strokeCol = stroke > 0 && Math.isFinite(stroke) ? parseColor(Sheet.dark) : null;
            if (fillCol == null && strokeCol == null) continue;
            final wrap = strokeCol != null && hasExtraLineState(style);
            if (wrap) out.append("q ");
            if (fillCol != null) {
              out.append('${pdfNum(fillCol.r)} ${pdfNum(fillCol.g)} ${pdfNum(fillCol.b)} rg ');
            }
            if (strokeCol != null) {
              applyStrokeStyle(strokeCol, stroke, style);
            }
            final rx = toX(ox + x);
            final ry = toY(oy + y + h);
            final rw = w * PT_PER_MM;
            final rh = h * PT_PER_MM;
            final op = fillCol != null && strokeCol != null ? "B" : fillCol != null ? "f" : "S";
            out.append('${pdfNum(rx)} ${pdfNum(ry)} ${pdfNum(rw)} ${pdfNum(rh)} re $op');
            out.append(wrap ? " Q\n" : "\n");

          case Polygon(points, ink, stroke):
            if (points.length < 2) continue;
            var allFinite = true;
            for (p in points) {
              if (!Math.isFinite(p.x) || !Math.isFinite(p.y)) {
                allFinite = false;
                break;
              }
            }
            if (!allFinite) continue;
            final fillCol = parseColor(ink);
            final strokeCol = stroke > 0 && Math.isFinite(stroke) ? parseColor(Sheet.dark) : null;
            if (fillCol == null && strokeCol == null) continue;
            final wrap = strokeCol != null && hasExtraLineState(style);
            if (wrap) out.append("q ");
            if (fillCol != null) {
              out.append('${pdfNum(fillCol.r)} ${pdfNum(fillCol.g)} ${pdfNum(fillCol.b)} rg ');
            }
            if (strokeCol != null) {
              applyStrokeStyle(strokeCol, stroke, style);
            }
            out.append('${pdfNum(toX(ox + points[0].x))} ${pdfNum(toY(oy + points[0].y))} m ');
            for (i in 1...points.length) {
              out.append('${pdfNum(toX(ox + points[i].x))} ${pdfNum(toY(oy + points[i].y))} l ');
            }
            final op = fillCol != null && strokeCol != null ? "B" : fillCol != null ? "f" : "S";
            out.append('h $op');
            out.append(wrap ? " Q\n" : "\n");

          case Circle(cx, cy, r, ink, stroke):
            if (!Math.isFinite(cx) || !Math.isFinite(cy) || !Math.isFinite(r) || r <= 1e-6) continue;
            final fillStr = style?.fill;
            final fillCol = fillStr != null && fillStr != "" ? parseColor(fillStr) : null;
            final strokeCol = stroke > 0 && Math.isFinite(stroke) ? parseColor(ink) : null;
            if (fillCol == null && strokeCol == null) continue;
            final wrap = strokeCol != null && hasExtraLineState(style);
            if (wrap) out.append("q ");
            if (fillCol != null) {
              out.append('${pdfNum(fillCol.r)} ${pdfNum(fillCol.g)} ${pdfNum(fillCol.b)} rg ');
            }
            if (strokeCol != null) {
              applyStrokeStyle(strokeCol, stroke, style);
            }
            appendCirclePath(toX(ox + cx), toY(oy + cy), r * PT_PER_MM);
            final op = fillCol != null && strokeCol != null ? "B" : fillCol != null ? "f" : "S";
            out.append(op);
            out.append(wrap ? " Q\n" : "\n");

          case Arc(cx, cy, r, startDeg, sweepDeg, ink, stroke):
            if (!Math.isFinite(cx) || !Math.isFinite(cy) || !Math.isFinite(r) || r <= 1e-6
              || !Math.isFinite(startDeg) || !Math.isFinite(sweepDeg) || !Math.isFinite(stroke) || stroke <= 0) {
              continue;
            }
            final absSweep = Math.abs(sweepDeg);
            if (absSweep <= 1e-5) continue;
            final strokeCol = parseColor(ink);
            if (strokeCol == null) continue;
            final wrap = hasExtraLineState(style);
            if (wrap) out.append("q ");
            applyStrokeStyle(strokeCol, stroke, style);
            final pcx = toX(ox + cx);
            final pcy = toY(oy + cy);
            final rp = r * PT_PER_MM;
            if (absSweep >= 359.999) {
              appendCirclePath(pcx, pcy, rp);
              out.append("S");
            } else {
              // Paper angle 0° = +X, 90° = +Y (down) => PDF Y-up angle phi = -paperAngle.
              final segments = Math.ceil(absSweep / 90.0);
              final totalPhi = -sweepDeg * Math.PI / 180.0;
              final step = totalPhi / segments;
              final alpha = (4.0 / 3.0) * Math.tan(step * 0.25);
              var phi = -startDeg * Math.PI / 180.0;
              final sx = pcx + rp * Math.cos(phi);
              final sy = pcy + rp * Math.sin(phi);
              out.append('${pdfNum(sx)} ${pdfNum(sy)} m ');
              for (_ in 0...segments) {
                final nextPhi = phi + step;
                final cos0 = Math.cos(phi);
                final sin0 = Math.sin(phi);
                final cos1 = Math.cos(nextPhi);
                final sin1 = Math.sin(nextPhi);
                final c1x = pcx + rp * (cos0 - alpha * sin0);
                final c1y = pcy + rp * (sin0 + alpha * cos0);
                final c2x = pcx + rp * (cos1 + alpha * sin1);
                final c2y = pcy + rp * (sin1 - alpha * cos1);
                final ex = pcx + rp * cos1;
                final ey = pcy + rp * sin1;
                out.append('${pdfNum(c1x)} ${pdfNum(c1y)} ${pdfNum(c2x)} ${pdfNum(c2y)} ${pdfNum(ex)} ${pdfNum(ey)} c ');
                phi = nextPhi;
              }
              out.append("S");
            }
            out.append(wrap ? " Q\n" : "\n");

          case Label(x, y, text, size, ink):
            if (text == "" || !Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(size) || size <= 0) {
              continue;
            }
            final color = parseColor(ink);
            if (color == null) continue;
            final fontSizePt = size * PT_PER_MM;
            final widthPt = font.measureWidth(text, fontSizePt);
            final anchorShift = switch style?.textAnchor {
              case "start" | "left": 0.0;
              case "end" | "right": widthPt;
              default: widthPt * 0.5;
            };
            final tx = toX(ox + x) - anchorShift;
            final ty = toY(oy + y + size * 0.34);
            final runs = font.encodeRuns(text, directGids, fallbackGids);
            if (runs.length == 0) continue;
            out.append('${pdfNum(color.r)} ${pdfNum(color.g)} ${pdfNum(color.b)} rg ');
            out.append('BT /F1 ${pdfNum(fontSizePt)} Tf 1 0 0 1 ${pdfNum(tx)} ${pdfNum(ty)} Tm ');
            appendTextRuns(runs);
            out.append("ET\n");

          case VerticalLabel(x, y, text, size, ink):
            if (text == "" || !Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(size) || size <= 0) {
              continue;
            }
            final color = parseColor(ink);
            if (color == null) continue;
            final fontSizePt = size * PT_PER_MM;
            final widthPt = font.measureWidth(text, fontSizePt);
            final anchorShift = switch style?.textAnchor {
              case "start" | "left": 0.0;
              case "end" | "right": widthPt;
              default: widthPt * 0.5;
            };
            // Matches SVG `translate(x y) rotate(-90)` with baseline `y = size * 0.34`.
            final tx = toX(ox + x + size * 0.34);
            final ty = toY(oy + y) - anchorShift;
            final runs = font.encodeRuns(text, directGids, fallbackGids);
            if (runs.length == 0) continue;
            out.append('${pdfNum(color.r)} ${pdfNum(color.g)} ${pdfNum(color.b)} rg ');
            out.append('BT /F1 ${pdfNum(fontSizePt)} Tf 0 1 -1 0 ${pdfNum(tx)} ${pdfNum(ty)} Tm ');
            appendTextRuns(runs);
            out.append("ET\n");
        }
      }
    }

    drawMarks(page.marks, page.markStyles, 0.0, 0.0);
    for (view in page.views) {
      drawMarks(view.marks, view.markStyles, view.x, view.y);
    }
    return out.toString();
  }

  static function parseColor(raw:String):Null<RgbColor> {
    final s = raw.trim().toLowerCase();
    if (s == "" || s == "none" || s == "transparent") return null;
    if (s.startsWith("#")) {
      final hex = s.substring(1);
      if (hex.length == 6) {
        final r = hexByte(hex, 0);
        final g = hexByte(hex, 2);
        final b = hexByte(hex, 4);
        if (r >= 0 && g >= 0 && b >= 0) return new RgbColor(r / 255.0, g / 255.0, b / 255.0);
      } else if (hex.length == 3) {
        final r = hexNibble(hex.charCodeAt(0) ?? -1);
        final g = hexNibble(hex.charCodeAt(1) ?? -1);
        final b = hexNibble(hex.charCodeAt(2) ?? -1);
        if (r >= 0 && g >= 0 && b >= 0) return new RgbColor((r * 17) / 255.0, (g * 17) / 255.0, (b * 17) / 255.0);
      }
      return null;
    }
    return switch s {
      case "black": new RgbColor(0.0, 0.0, 0.0);
      case "white": new RgbColor(1.0, 1.0, 1.0);
      case "red": new RgbColor(1.0, 0.0, 0.0);
      case "green": new RgbColor(0.0, 0.50196, 0.0);
      case "blue": new RgbColor(0.0, 0.0, 1.0);
      case "gray" | "grey": new RgbColor(0.50196, 0.50196, 0.50196);
      default: new RgbColor(0.0, 0.0, 0.0);
    };
  }

  static inline function hexByte(hex:String, idx:Int):Int {
    final hi = hexNibble(hex.charCodeAt(idx) ?? -1);
    final lo = hexNibble(hex.charCodeAt(idx + 1) ?? -1);
    return hi >= 0 && lo >= 0 ? (hi << 4) | lo : -1;
  }

  static inline function hexNibble(code:Int):Int {
    if (code >= "0".code && code <= "9".code) return code - "0".code;
    if (code >= "a".code && code <= "f".code) return code - "a".code + 10;
    if (code >= "A".code && code <= "F".code) return code - "A".code + 10;
    return -1;
  }

  static function parseDashArray(raw:String):Array<Float> {
    final out:Array<Float> = [];
    final normalized = raw.replace(",", " ").trim();
    if (normalized == "" || normalized.toLowerCase() == "none") return out;
    for (part in normalized.split(" ")) {
      final token = part.trim();
      if (token == "") continue;
      switch Float.parse(token) {
        case Ok(v) if (v.isFinite() && v >= 0.0): out.push(v);
        default:
      }
    }
    return out;
  }

  static function pdfNum(value:Float):String {
    if (!value.isFinite()) return "0";
    final fixed = Numbers.fixed(value, 4);
    final dot = fixed.indexOf(".");
    if (dot < 0) return fixed == "-0" ? "0" : fixed;
    var end = fixed.length;
    while (end > dot + 1 && fixed.charCodeAt(end - 1) == "0".code) end--;
    if (end == dot + 1) end = dot;
    final trimmed = end == fixed.length ? fixed : fixed.substring(0, end);
    return trimmed == "-0" ? "0" : trimmed;
  }

  static function pdfTextString(text:String):String {
    var ascii = true;
    for (cp in text.codePoints()) {
      if (cp < 0x20 || cp > 0x7E) {
        ascii = false;
        break;
      }
    }
    if (!ascii) return PdfFont.encodeUtf16BeHexString(text);
    final out = new StringBuilder();
    out.appendChar("(".code);
    for (cp in text.codePoints()) {
      if (cp == "\\".code || cp == "(".code || cp == ")".code) out.appendChar("\\".code);
      out.appendChar(cp);
    }
    out.appendChar(")".code);
    return out.toString();
  }

  static function xmlEscape(text:String):String
    return text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace('"', "&quot;");

  static function buildXmpMetadata(title:String, xmpDate:String):Bytes {
    final out = new StringBuilder();
    // Standard XMP packet header with UTF-8 BOM (EF BB BF).
    out.append('<?xpacket begin="');
    out.appendChar(0xFEFF);
    out.append('" id="W5M0MpCehiHzreSzNTczkc9d"?>\n');
    out.append('<x:xmpmeta xmlns:x="adobe:ns:meta/">\n');
    out.append('  <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">\n');
    out.append('    <rdf:Description rdf:about=""\n');
    out.append('      xmlns:dc="http://purl.org/dc/elements/1.1/"\n');
    out.append('      xmlns:xmp="http://ns.adobe.com/xap/1.0/"\n');
    out.append('      xmlns:pdfaid="http://www.aiim.org/pdfa/ns/id/">\n');
    out.append('      <pdfaid:part>2</pdfaid:part>\n');
    out.append('      <pdfaid:conformance>B</pdfaid:conformance>\n');
    out.append('      <dc:title><rdf:Alt><rdf:li xml:lang="x-default">${xmlEscape(title)}</rdf:li></rdf:Alt></dc:title>\n');
    out.append('      <xmp:CreatorTool>Materia</xmp:CreatorTool>\n');
    out.append('      <xmp:CreateDate>$xmpDate</xmp:CreateDate>\n');
    out.append('      <xmp:ModifyDate>$xmpDate</xmp:ModifyDate>\n');
    out.append('    </rdf:Description>\n');
    out.append('  </rdf:RDF>\n');
    out.append('</x:xmpmeta>\n');
    out.append('<?xpacket end="w"?>');
    return Bytes.ofString(out.toString());
  }

  static function pad2(v:Int):String return '$v'.padStart(2, "0");
  static function pad4(v:Int):String return '$v'.padStart(4, "0");
  static function pad10(v:Int):String return '$v'.padStart(10, "0");

  static function formatXmpUtc(dt:DateTime):String {
    return '${pad4(dt.year())}-${pad2(dt.month())}-${pad2(dt.day())}T${pad2(dt.hour())}:${pad2(dt.minute())}:${pad2(dt.second())}+00:00';
  }

  static function formatPdfUtc(dt:DateTime):String {
    return 'D:${pad4(dt.year())}${pad2(dt.month())}${pad2(dt.day())}${pad2(dt.hour())}${pad2(dt.minute())}${pad2(dt.second())}+00\'00\'';
  }
}
