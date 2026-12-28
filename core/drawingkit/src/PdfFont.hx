package drawingkit;

import std.bytes.Bytes;
import std.compression.Deflate;
import std.encoding.Base64;
import std.text.StringBuilder;

internal struct TtfTableRef {
  public final offset:Int;
  public final length:Int;
}

internal struct CmapFormat4 {
  public final segCount:Int;
  public final endCodes:Array<Int>;
  public final startCodes:Array<Int>;
  public final idDeltas:Array<Int>;
  public final idRangeOffsets:Array<Int>;
  public final idRangeOffsetBase:Int;
}

internal struct CmapFormat12Group {
  public final startCharCode:Int;
  public final endCharCode:Int;
  public final startGlyphId:Int;
}

internal struct GlyphRun {
  public final gids:Array<Int>;
  public final actualText:Null<String>;
}

private typedef PdfFontBinary = {
  postScriptName:String,
  rawTtf:Bytes,
  compressedTtf:Bytes
}

private typedef PdfFontMetrics = {
  unitsPerEm:Int,
  numGlyphs:Int,
  fontBBox:Array<Int>,
  ascent:Int,
  descent:Int,
  capHeight:Int,
  italicAngle:Float,
  stemV:Int,
  flags:Int
}

private typedef PdfFontGlyphMap = {
  advanceWidthsPdf:Array<Int>,
  cmap4:Null<CmapFormat4>,
  cmap12:Null<Array<CmapFormat12Group>>,
  spaceGid:Int,
  questionGid:Int
}

/**
 * Pure-Haxe TrueType (SFNT) font parser and PDF Type0 / CIDFontType2 helper.
 * Parses the embedded `LiberationSans-Regular.ttf` directly from `Bytes` so text measurement,
 * glyph ID mapping, `/W` width arrays, and `/ToUnicode` CMaps work identically on host and Wasm.
 */
internal class PdfFont {
  @:processWide("the parsed constant Liberation Sans font metrics and compressed stream, published whole and never changed")
  static var cached:Null<PdfFont> = null;

  public final postScriptName:String;
  public final rawTtf:Bytes;
  public final compressedTtf:Bytes;
  public final unitsPerEm:Int;
  public final numGlyphs:Int;
  public final fontBBox:Array<Int>;
  public final ascent:Int;
  public final descent:Int;
  public final capHeight:Int;
  public final italicAngle:Float;
  public final stemV:Int;
  public final flags:Int;
  final advanceWidthsPdf:Array<Int>;
  final cmap4:Null<CmapFormat4>;
  final cmap12:Null<Array<CmapFormat12Group>>;
  final spaceGid:Int;
  final questionGid:Int;

  function new(binary:PdfFontBinary, metrics:PdfFontMetrics, glyphs:PdfFontGlyphMap) {
    postScriptName = binary.postScriptName;
    rawTtf = binary.rawTtf;
    compressedTtf = binary.compressedTtf;
    unitsPerEm = metrics.unitsPerEm;
    numGlyphs = metrics.numGlyphs;
    fontBBox = metrics.fontBBox;
    ascent = metrics.ascent;
    descent = metrics.descent;
    capHeight = metrics.capHeight;
    italicAngle = metrics.italicAngle;
    stemV = metrics.stemV;
    flags = metrics.flags;
    advanceWidthsPdf = glyphs.advanceWidthsPdf;
    cmap4 = glyphs.cmap4;
    cmap12 = glyphs.cmap12;
    spaceGid = glyphs.spaceGid;
    questionGid = glyphs.questionGid;
  }

  /** Load and cache the embedded Liberation Sans TrueType font. */
  public static function load():Result<PdfFont, String> {
    final existing = cached;
    if (existing != null) return Ok(existing);
    final raw = switch Base64.decode(Embed.text("../assets/LiberationSans-Regular.ttf.base64")) {
      case Ok(bytes): bytes;
      case Err(e): return Err('Cannot decode embedded font: $e');
    };
    final parsed = parse("LiberationSans", raw)?;
    cached = parsed;
    return Ok(parsed);
  }

  /** Parse a TrueType SFNT binary stream into PDF Type0/CIDFontType2 metrics and glyph tables. */
  public static function parse(postScriptName:String, raw:Bytes):Result<PdfFont, String> {
    if (raw.length < 12) return Err("TrueType font is truncated");
    final numTables = u16(raw, 4);
    if (12 + numTables * 16 > raw.length) return Err("TrueType table directory is truncated");

    final tables:Map<String, TtfTableRef> = [];
    for (i in 0...numTables) {
      final rec = 12 + i * 16;
      final tag = raw.getString(rec, 4);
      final off = u32(raw, rec + 8);
      final len = u32(raw, rec + 12);
      if (off >= 0 && len >= 0 && off <= raw.length && len <= raw.length - off) {
        tables.set(tag, TtfTableRef(off, len));
      }
    }

    final head = tables.get("head");
    final hhea = tables.get("hhea");
    final maxp = tables.get("maxp");
    final hmtx = tables.get("hmtx");
    final cmap = tables.get("cmap");
    if (head == null || head.length < 54) return Err("TrueType font missing valid 'head' table");
    if (hhea == null || hhea.length < 36) return Err("TrueType font missing valid 'hhea' table");
    if (maxp == null || maxp.length < 6) return Err("TrueType font missing valid 'maxp' table");
    if (hmtx == null || hmtx.length < 4) return Err("TrueType font missing valid 'hmtx' table");
    if (cmap == null || cmap.length < 4) return Err("TrueType font missing valid 'cmap' table");

    final upem = u16(raw, head.offset + 18);
    if (upem <= 0) return Err("TrueType font has invalid unitsPerEm");
    final xMin = scale1000(i16(raw, head.offset + 36), upem);
    final yMin = scale1000(i16(raw, head.offset + 38), upem);
    final xMax = scale1000(i16(raw, head.offset + 40), upem);
    final yMax = scale1000(i16(raw, head.offset + 42), upem);

    final ascentRaw = i16(raw, hhea.offset + 4);
    final descentRaw = i16(raw, hhea.offset + 6);
    final numHMetrics = u16(raw, hhea.offset + 34);
    final numGlyphs = u16(raw, maxp.offset + 4);
    if (numGlyphs <= 0 || numHMetrics <= 0) return Err("TrueType font has no glyphs");

    final ascent = scale1000(ascentRaw, upem);
    final descent = scale1000(descentRaw, upem);
    var capHeight = scale1000(((ascentRaw * 72 + 50) / 100).toInt(), upem);
    final os2 = tables.get("OS/2");
    if (os2 != null && os2.length >= 90) {
      final os2Version = u16(raw, os2.offset);
      if (os2Version >= 2) {
        final rawCap = i16(raw, os2.offset + 88);
        if (rawCap > 0) capHeight = scale1000(rawCap, upem);
      }
    }

    var italicAngle = 0.0;
    var flags = 32; // Nonsymbolic
    final post = tables.get("post");
    if (post != null && post.length >= 16) {
      italicAngle = i32(raw, post.offset + 4) / 65536.0;
      if (u32(raw, post.offset + 12) != 0) flags |= 1; // FixedPitch
      if (italicAngle != 0.0) flags |= 64; // Italic
    }

    final advanceWidthsPdf:Array<Int> = [];
    advanceWidthsPdf.resize(numGlyphs, 0);
    final readableMetrics = numHMetrics < numGlyphs ? numHMetrics : numGlyphs;
    var lastAdvance = 0;
    for (i in 0...readableMetrics) {
      final off = hmtx.offset + i * 4;
      if (off + 2 <= hmtx.offset + hmtx.length) {
        lastAdvance = scale1000(u16(raw, off), upem);
      }
      advanceWidthsPdf[i] = lastAdvance;
    }
    for (i in readableMetrics...numGlyphs) {
      advanceWidthsPdf[i] = lastAdvance;
    }

    final cmapNumSub = u16(raw, cmap.offset + 2);
    var cmap4:Null<CmapFormat4> = null;
    var cmap12:Null<Array<CmapFormat12Group>> = null;
    for (i in 0...cmapNumSub) {
      final subRec = cmap.offset + 4 + i * 8;
      if (subRec + 8 > cmap.offset + cmap.length) break;
      final pid = u16(raw, subRec);
      final eid = u16(raw, subRec + 2);
      final subRel = u32(raw, subRec + 4);
      final subOff = cmap.offset + subRel;
      if (subRel < 0 || subOff + 2 > raw.length) continue;
      final fmt = u16(raw, subOff);
      final isUnicode12 = fmt == 12 && ((pid == 3 && eid == 10) || (pid == 0 && eid == 4));
      final isUnicode4 = fmt == 4 && ((pid == 3 && eid == 1) || (pid == 0 && eid == 3));
      if (isUnicode12 && cmap12 == null) {
        cmap12 = parseCmap12(raw, subOff);
      } else if (isUnicode4 && cmap4 == null) {
        cmap4 = parseCmap4(raw, subOff);
      }
    }
    if (cmap4 == null && cmap12 == null) return Err("TrueType font has no Unicode cmap subtable");

    final sp = lookupGlyph(raw, numGlyphs, cmap4, cmap12, " ".code);
    final spaceGid = sp > 0 ? sp : 1;
    final qm = lookupGlyph(raw, numGlyphs, cmap4, cmap12, "?".code);
    final questionGid = qm > 0 ? qm : spaceGid;

    final compressed = Deflate.compressZlib(raw);
    return Ok(PdfFont({
      postScriptName: postScriptName,
      rawTtf: raw,
      compressedTtf: compressed
    }, {
      unitsPerEm: upem,
      numGlyphs: numGlyphs,
      fontBBox: [xMin, yMin, xMax, yMax],
      ascent: ascent,
      descent: descent,
      capHeight: capHeight,
      italicAngle: italicAngle,
      stemV: 80,
      flags: flags
    }, {
      advanceWidthsPdf: advanceWidthsPdf,
      cmap4: cmap4,
      cmap12: cmap12,
      spaceGid: spaceGid,
      questionGid: questionGid
    }));
  }

  /** Advance width of a glyph ID in 1000-unit PDF glyph space. */
  public function glyphWidthPdf(gid:Int):Int {
    if (gid < 0 || gid >= advanceWidthsPdf.length) return 0;
    return advanceWidthsPdf[gid];
  }

  /** Raw TrueType glyph ID for `cp`, or `0` if absent. */
  public function rawGlyphId(cp:Int):Int {
    return lookupGlyph(rawTtf, numGlyphs, cmap4, cmap12, cp);
  }

  static function lookupGlyph(rawTtf:Bytes, numGlyphs:Int, cmap4:Null<CmapFormat4>,
      cmap12:Null<Array<CmapFormat12Group>>, cp:Int):Int {
    if (cp < 0) return 0;
    final c12 = cmap12;
    if (c12 != null) {
      var lo = 0;
      var hi = c12.length - 1;
      while (lo <= hi) {
        final mid = (lo + hi) >> 1;
        final g = c12[mid];
        if (cp < g.startCharCode) {
          hi = mid - 1;
        } else if (cp > g.endCharCode) {
          lo = mid + 1;
        } else {
          final gid = g.startGlyphId + (cp - g.startCharCode);
          return gid >= 0 && gid < numGlyphs ? gid : 0;
        }
      }
    }
    final c4 = cmap4;
    if (c4 != null && cp <= 0xFFFF) {
      var lo = 0;
      var hi = c4.segCount - 1;
      while (lo <= hi) {
        final mid = (lo + hi) >> 1;
        if (cp > c4.endCodes[mid]) {
          lo = mid + 1;
        } else if (cp < c4.startCodes[mid]) {
          hi = mid - 1;
        } else {
          final rangeOffset = c4.idRangeOffsets[mid];
          final delta = c4.idDeltas[mid];
          final gid = if (rangeOffset == 0) {
            (cp + delta) & 0xFFFF;
          } else {
            final addr = c4.idRangeOffsetBase + mid * 2 + rangeOffset + (cp - c4.startCodes[mid]) * 2;
            if (addr < 0 || addr + 2 > rawTtf.length) {
              0;
            } else {
              final rawGid = u16(rawTtf, addr);
              rawGid == 0 ? 0 : (rawGid + delta) & 0xFFFF;
            }
          };
          return gid >= 0 && gid < numGlyphs ? gid : 0;
        }
      }
    }
    return 0;
  }

  /**
   * Resolve a non-`.notdef` glyph ID for `cp` (PDF/A-2b forbids referencing GID 0 in text operators).
   * Returns `{gid, substituted}` where `substituted` is true when a visual fallback glyph was used.
   */
  public function resolveGlyph(cp:Int):{gid:Int, substituted:Bool} {
    final direct = rawGlyphId(cp);
    if (direct > 0) return {gid: direct, substituted: false};
    final fallbackCp = fallbackCodePoint(cp);
    final fb = rawGlyphId(fallbackCp);
    if (fb > 0) return {gid: fb, substituted: true};
    final isSpace = cp == 0x20 || cp == 0x09 || cp == 0x0A || cp == 0x0D || cp == 0xA0 || cp == 0x2009 || cp == 0x202F;
    return {gid: isSpace ? spaceGid : questionGid, substituted: true};
  }

  /** Exact advance width of `text` in PDF points at `fontSizePt`. */
  public function measureWidth(text:String, fontSizePt:Float):Float {
    var totalUnits = 0;
    for (cp in text.codePoints()) {
      final resolved = resolveGlyph(cp);
      totalUnits += glyphWidthPdf(resolved.gid);
    }
    return totalUnits * fontSizePt / 1000.0;
  }

  /**
   * Encode `text` into glyph runs while tracking every used GID for `/W` and `/ToUnicode`.
   * Substituted fallback glyphs emit their own run carrying `/ActualText` so both visual rendering
   * (no `.notdef`) and Unicode text extraction stay exact even if two codepoints share a fallback glyph.
   */
  public function encodeRuns(text:String, directGids:Map<Int, Int>, fallbackGids:Map<Int, Int>):Array<GlyphRun> {
    final runs:Array<GlyphRun> = [];
    var currentDirect:Array<Int> = [];
    for (cp in text.codePoints()) {
      final resolved = resolveGlyph(cp);
      if (!resolved.substituted) {
        directGids.set(resolved.gid, cp);
        currentDirect.push(resolved.gid);
      } else {
        if (currentDirect.length > 0) {
          runs.push(GlyphRun(currentDirect, null));
          currentDirect = [];
        }
        if (!fallbackGids.exists(resolved.gid)) {
          fallbackGids.set(resolved.gid, cp);
        }
        runs.push(GlyphRun([resolved.gid], String.fromCharCode(cp)));
      }
    }
    if (currentDirect.length > 0) {
      runs.push(GlyphRun(currentDirect, null));
    }
    return runs;
  }

  /** Format a compact PDF `/W` widths array covering all used glyph IDs in ascending order. */
  public function buildWidthsArray(usedGids:Array<Int>):String {
    if (usedGids.length == 0) return "[]";
    final out = StringBuilder();
    out.append("[");
    var i = 0;
    while (i < usedGids.length) {
      final start = usedGids[i];
      if (i > 0) out.append(" ");
      out.append('$start [');
      var prev = start;
      out.append('${glyphWidthPdf(start)}');
      i++;
      while (i < usedGids.length && usedGids[i] == prev + 1) {
        prev = usedGids[i];
        out.append(' ${glyphWidthPdf(prev)}');
        i++;
      }
      out.append("]");
    }
    out.append("]");
    return out.toString();
  }

  /** Build the PDF `/ToUnicode` CMap stream bytes for all used `(gid -> unicode)` pairs. */
  public static function buildToUnicodeCMap(usedGids:Array<Int>, directGids:Map<Int, Int>,
      fallbackGids:Map<Int, Int>):Bytes {
    final out = StringBuilder();
    out.append("/CIDInit /ProcSet findresource begin\n");
    out.append("12 dict begin\n");
    out.append("begincmap\n");
    out.append("/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n");
    out.append("/CMapName /Adobe-Identity-UCS def\n");
    out.append("/CMapType 2 def\n");
    out.append("1 begincodespacerange\n");
    out.append("<0000> <FFFF>\n");
    out.append("endcodespacerange\n");

    final pairs:Array<{gid:Int, cp:Int}> = [];
    for (gid in usedGids) {
      final cp = directGids.get(gid) ?? fallbackGids.get(gid);
      if (cp != null) pairs.push({gid: gid, cp: cp});
    }

    var idx = 0;
    while (idx < pairs.length) {
      final end = idx + 100 < pairs.length ? idx + 100 : pairs.length;
      out.append('${end - idx} beginbfchar\n');
      for (j in idx...end) {
        final pair = pairs[j];
        out.append("<");
        appendHex16(out, pair.gid);
        out.append("> <");
        appendUtf16BeHex(out, pair.cp);
        out.append(">\n");
      }
      out.append("endbfchar\n");
      idx = end;
    }

    out.append("endcmap\n");
    out.append("CMapName currentdict /CMap defineresource pop\n");
    out.append("end\n");
    out.append("end\n");
    return Bytes.ofString(out.toString());
  }

  /** Format a list of 16-bit glyph IDs as an uppercase hex string `<XXXX...>`. */
  public static function encodeHexGids(gids:Array<Int>):String {
    final out = StringBuilder();
    out.append("<");
    for (gid in gids) appendHex16(out, gid);
    out.append(">");
    return out.toString();
  }

  /** Encode UTF-16BE with BOM as an uppercase PDF hex string `<FEFF...>`. */
  public static function encodeUtf16BeHexString(text:String):String {
    final out = StringBuilder();
    out.append("<FEFF");
    for (cp in text.codePoints()) appendUtf16BeHex(out, cp);
    out.append(">");
    return out.toString();
  }

  static function appendUtf16BeHex(out:StringBuilder, cp:Int):Void {
    if (cp <= 0xFFFF) {
      appendHex16(out, cp);
    } else {
      final adj = cp - 0x10000;
      appendHex16(out, 0xD800 + (adj >>> 10));
      appendHex16(out, 0xDC00 + (adj & 0x3FF));
    }
  }

  static function appendHex16(out:StringBuilder, v:Int):Void {
    appendHexDigit(out, (v >>> 12) & 0xF);
    appendHexDigit(out, (v >>> 8) & 0xF);
    appendHexDigit(out, (v >>> 4) & 0xF);
    appendHexDigit(out, v & 0xF);
  }

  static inline function appendHexDigit(out:StringBuilder, nibble:Int):Void {
    out.appendChar(nibble < 10 ? "0".code + nibble : "A".code + nibble - 10);
  }

  static function fallbackCodePoint(cp:Int):Int {
    return switch cp {
      case 0x2205: 0x00D8; // ∅ -> Ø (diameter symbol)
      case 0x2334: 0x0055; // ⌴ -> U (counterbore)
      case 0x2335: 0x0056; // ⌵ -> V (countersink)
      case 0x21A7: 0x2193; // ↧ -> ↓ (depth)
      case 0x2316 | 0x25CE | 0x232D | 0x25EF: 0x25CB; // ⌖ ◎ ⌭ ◯ -> ○
      case 0x22A5: 0x0054; // ⊥ -> T
      case 0x2225: 0x007C; // ∥ -> |
      case 0x23E5: 0x25A1; // ⏥ -> □
      case 0x25B3: 0x005E; // △ -> ^
      case 0x00A0 | 0x2009 | 0x202F | 0x0009 | 0x000A | 0x000D: 0x0020;
      default: 0x003F; // ?
    };
  }

  static function parseCmap4(raw:Bytes, subOff:Int):Null<CmapFormat4> {
    if (subOff + 14 > raw.length) return null;
    final segCount = u16(raw, subOff + 6) >>> 1;
    if (segCount <= 0) return null;
    final endBase = subOff + 14;
    final startBase = endBase + segCount * 2 + 2;
    final deltaBase = startBase + segCount * 2;
    final rangeBase = deltaBase + segCount * 2;
    if (rangeBase + segCount * 2 > raw.length) return null;

    final endCodes:Array<Int> = [];
    final startCodes:Array<Int> = [];
    final idDeltas:Array<Int> = [];
    final idRangeOffsets:Array<Int> = [];
    endCodes.resize(segCount, 0);
    startCodes.resize(segCount, 0);
    idDeltas.resize(segCount, 0);
    idRangeOffsets.resize(segCount, 0);
    for (i in 0...segCount) {
      endCodes[i] = u16(raw, endBase + i * 2);
      startCodes[i] = u16(raw, startBase + i * 2);
      idDeltas[i] = i16(raw, deltaBase + i * 2);
      idRangeOffsets[i] = u16(raw, rangeBase + i * 2);
    }
    return CmapFormat4(segCount, endCodes, startCodes, idDeltas, idRangeOffsets, rangeBase);
  }

  static function parseCmap12(raw:Bytes, subOff:Int):Null<Array<CmapFormat12Group>> {
    if (subOff + 16 > raw.length) return null;
    final numGroups = u32(raw, subOff + 12);
    if (numGroups <= 0 || subOff + 16 + numGroups * 12 > raw.length) return null;
    final groups:Array<CmapFormat12Group> = [];
    for (i in 0...numGroups) {
      final base = subOff + 16 + i * 12;
      groups.push(CmapFormat12Group(u32(raw, base), u32(raw, base + 4), u32(raw, base + 8)));
    }
    return groups;
  }

  static function scale1000(value:Int, upem:Int):Int {
    final scaled = value * 1000;
    final half = upem >>> 1;
    return scaled >= 0 ? ((scaled + half) / upem).toInt() : -((-scaled + half) / upem).toInt();
  }

  static inline function u16(b:Bytes, off:Int):Int return (b.get(off) << 8) | b.get(off + 1);

  static inline function i16(b:Bytes, off:Int):Int {
    final v = u16(b, off);
    return v >= 0x8000 ? v - 0x10000 : v;
  }

  static inline function u32(b:Bytes, off:Int):Int
    return (b.get(off) << 24) | (b.get(off + 1) << 16) | (b.get(off + 2) << 8) | b.get(off + 3);

  static inline function i32(b:Bytes, off:Int):Int return u32(b, off);
}
