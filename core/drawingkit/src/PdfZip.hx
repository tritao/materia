package drawingkit;

import std.bytes.Bytes;
import std.bytes.BytesBuffer;
import std.compression.Deflate;
import std.compression.Gzip;
import std.text.StringBuilder;
import std.time.DateTime;

internal struct ZipEntry {
  public final name:String;
  public final data:Bytes;
}

internal struct ZipCentralRecord {
  public final nameBytes:Bytes;
  public final method:Int;
  public final dosTime:Int;
  public final dosDate:Int;
  public final crc:Int;
  public final compressedSize:Int;
  public final uncompressedSize:Int;
  public final localHeaderOffset:Int;
}

/**
 * Pure-Haxe PKZIP writer and portable entry-name sanitizer for batch PDF sheet exports.
 * Works identically on host, `wasm32`, and `wasm-gc` with UTF-8 filenames (bit 11) and raw DEFLATE compression.
 */
internal class PdfZip {
  static inline final LOCAL_FILE_HEADER_SIG = 0x04034B50;
  static inline final CENTRAL_DIR_HEADER_SIG = 0x02014B50;
  static inline final END_OF_CENTRAL_DIR_SIG = 0x06054B50;
  static inline final UTF8_FLAG = 0x0800;
  static inline final METHOD_STORE = 0;
  static inline final METHOD_DEFLATE = 8;

  /** Produce a portable, case-insensitively unique `.pdf` archive entry name from `label`. */
  public static function uniqueName(label:String, used:Map<String, Bool>):String {
    final sanitized = new StringBuilder();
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
  public static function build(entries:Array<ZipEntry>, now:DateTime):Bytes {
    final dos = toDosTimestamp(now);
    final out = new BytesBuffer(4096);
    final records:Array<ZipCentralRecord> = [];

    for (entry in entries) {
      final nameBytes = Bytes.ofString(entry.name);
      final data = entry.data;
      final crc = Gzip.crc32(data);
      final deflated = Deflate.compress(data);
      final useDeflate = deflated.length < data.length;
      final method = useDeflate ? METHOD_DEFLATE : METHOD_STORE;
      final payload = useDeflate ? deflated : data;
      final localOffset = out.length;

      out.addInt32(LOCAL_FILE_HEADER_SIG);
      out.addUInt16(20); // Version needed to extract (2.0)
      out.addUInt16(UTF8_FLAG);
      out.addUInt16(method);
      out.addUInt16(dos.time);
      out.addUInt16(dos.date);
      out.addInt32(crc);
      out.addInt32(payload.length);
      out.addInt32(data.length);
      out.addUInt16(nameBytes.length);
      out.addUInt16(0); // Extra field length
      out.add(nameBytes);
      out.add(payload);

      records.push(new ZipCentralRecord(nameBytes, method, dos.time, dos.date, crc, payload.length, data.length,
        localOffset));
    }

    final cdOffset = out.length;
    for (rec in records) {
      out.addInt32(CENTRAL_DIR_HEADER_SIG);
      out.addUInt16(0x0314); // Version made by: Unix, 2.0
      out.addUInt16(20); // Version needed to extract: 2.0
      out.addUInt16(UTF8_FLAG);
      out.addUInt16(rec.method);
      out.addUInt16(rec.dosTime);
      out.addUInt16(rec.dosDate);
      out.addInt32(rec.crc);
      out.addInt32(rec.compressedSize);
      out.addInt32(rec.uncompressedSize);
      out.addUInt16(rec.nameBytes.length);
      out.addUInt16(0); // Extra field length
      out.addUInt16(0); // File comment length
      out.addUInt16(0); // Disk number start
      out.addUInt16(0); // Internal file attributes
      out.addInt32(0x81A40000); // External file attributes (-rw-r--r--)
      out.addInt32(rec.localHeaderOffset);
      out.add(rec.nameBytes);
    }
    final cdSize = out.length - cdOffset;

    out.addInt32(END_OF_CENTRAL_DIR_SIG);
    out.addUInt16(0); // Disk number
    out.addUInt16(0); // Start disk
    out.addUInt16(records.length);
    out.addUInt16(records.length);
    out.addInt32(cdSize);
    out.addInt32(cdOffset);
    out.addUInt16(0); // Comment length

    return out.getBytes();
  }

  static function toDosTimestamp(now:DateTime):{time:Int, date:Int} {
    var year = now.year();
    var month = now.month();
    var day = now.day();
    var hour = now.hour();
    var minute = now.minute();
    var second = now.second();
    if (year < 1980) {
      year = 1980;
      month = 1;
      day = 1;
      hour = 0;
      minute = 0;
      second = 0;
    } else if (year > 2107) {
      year = 2107;
    }
    final dosTime = ((hour & 0x1F) << 11) | ((minute & 0x3F) << 5) | ((second >>> 1) & 0x1F);
    final dosDate = (((year - 1980) & 0x7F) << 9) | ((month & 0x0F) << 5) | (day & 0x1F);
    return {time: dosTime, date: dosDate};
  }

  static function trimSpaceAndDot(text:String):String {
    final trimmed = trimTrailingSpaceAndDot(text);
    final cps = [for (cp in trimmed.codePoints()) cp];
    var start = 0;
    while (start < cps.length && (cps[start] == " ".code || cps[start] == ".".code)) start++;
    if (start == 0) return trimmed;
    final out = new StringBuilder();
    for (i in start...cps.length) out.appendChar(cps[i]);
    return out.toString();
  }

  static function trimTrailingSpaceAndDot(text:String):String {
    final cps = [for (cp in text.codePoints()) cp];
    var end = cps.length;
    while (end > 0 && (cps[end - 1] == " ".code || cps[end - 1] == ".".code)) end--;
    if (end == cps.length) return text;
    final out = new StringBuilder();
    for (i in 0...end) out.appendChar(cps[i]);
    return out.toString();
  }

  static function truncateUtf8(text:String, maxBytes:Int):String {
    if (text.byteLength() <= maxBytes) return text;
    final out = new StringBuilder();
    var byteCount = 0;
    for (cp in text.codePoints()) {
      final cpBytes = cp <= 0x7F ? 1 : cp <= 0x7FF ? 2 : cp <= 0xFFFF ? 3 : 4;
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
