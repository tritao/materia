package materia.drawing;

import materia.drawing.ZipArchive.ZipEntry;
import std.bytes.Bytes;
import std.text.StringBuilder;
import std.time.DateTime;

/**
 * Portable entry-name sanitizer for batch PDF sheet exports, delegating PKZIP encoding to `ZipArchive`.
 * Works identically on host, `wasm32`, and `wasm-gc`.
 */
internal class PdfZip {
  /** Produce a portable, case-insensitively unique `.pdf` archive entry name from `label`. */
  public static function uniqueName(label:String, used:Map<String, Bool>):String {
    final sanitized = StringBuilder();
    var lastWasSpace = true;
    for (cp in label.codePoints()) {
      final isSpace = cp == " ".code || cp == "\t".code || cp == "\r".code || cp == "\n".code;
      if (isSpace) {
        if (!lastWasSpace) {
          sanitized.appendChar(" ".code);
          lastWasSpace = true;
        }
        continue;
      }
      final forbidden = cp < 0x20 || cp == "<".code || cp == ">".code || cp == ":".code || cp == '"'.code
        || cp == "/".code || cp == "\\".code || cp == "|".code || cp == "?".code || cp == "*".code;
      sanitized.appendChar(forbidden ? "-".code : cp);
      lastWasSpace = false;
    }

    var stem = trimSpaceAndDot(sanitized.toString());
    stem = truncateUtf8(stem, 220);
    stem = trimTrailingSpaceAndDot(stem);
    if (stem == "") stem = "Sheet";
    if (isWindowsReserved(stem)) stem = "_" + stem;

    var candidate = stem;
    var index = 2;
    while (used.exists(candidate.toLowerCase())) {
      candidate = '$stem ($index)';
      index++;
    }
    used.set(candidate.toLowerCase(), true);
    return candidate + ".pdf";
  }

  /** Build a standard PKZIP archive containing `entries` with the UTC timestamp `now`. */
  public static function build(entries:Array<ZipEntry>, now:DateTime):Bytes
    return ZipArchive.build(entries, now);

  static function trimSpaceAndDot(text:String):String {
    final trimmed = trimTrailingSpaceAndDot(text);
    final cps = [for (cp in trimmed.codePoints()) cp];
    var start = 0;
    while (start < cps.length && (cps[start] == " ".code || cps[start] == ".".code)) start++;
    if (start == 0) return trimmed;
    final out = StringBuilder();
    for (i in start...cps.length) out.appendChar(cps[i]);
    return out.toString();
  }

  static function trimTrailingSpaceAndDot(text:String):String {
    final cps = [for (cp in text.codePoints()) cp];
    var end = cps.length;
    while (end > 0 && (cps[end - 1] == " ".code || cps[end - 1] == ".".code)) end--;
    if (end == cps.length) return text;
    final out = StringBuilder();
    for (i in 0...end) out.appendChar(cps[i]);
    return out.toString();
  }

  static function truncateUtf8(text:String, maxBytes:Int):String {
    if (text.byteLength() <= maxBytes) return text;
    final out = StringBuilder();
    var byteCount = 0;
    for (cp in text.codePoints()) {
      final cpBytes = if (cp <= 0x7F) 1 else if (cp <= 0x7FF) 2 else if (cp <= 0xFFFF) 3 else 4;
      if (byteCount + cpBytes > maxBytes) break;
      out.appendChar(cp);
      byteCount += cpBytes;
    }
    return out.toString();
  }

  static function isWindowsReserved(stem:String):Bool {
    final dot = stem.find(".");
    final head = (dot == null ? stem : stem.slice(stem.startIndex(), dot)).toUpperCase();
    return switch head {
      case "CON" | "PRN" | "AUX" | "NUL" | "COM1" | "COM2" | "COM3" | "COM4" | "COM5" | "COM6" | "COM7" | "COM8"
        | "COM9" | "LPT1" | "LPT2" | "LPT3" | "LPT4" | "LPT5" | "LPT6" | "LPT7" | "LPT8" | "LPT9": true;
      default: false;
    };
  }
}
