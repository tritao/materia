package materia.drawing;

import std.bytes.Bytes;
import std.bytes.BytesBuffer;
import std.compression.Deflate;
import std.compression.Gzip;
import std.time.DateTime;

/** One entry inside a PKZIP archive built by `ZipArchive`. */
struct ZipEntry {
  public final name:String;
  public final data:Bytes;
}

private struct ZipCentralRecord {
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
 * Pure-Haxe PKZIP writer supporting UTF-8 filenames (bit 11) and raw DEFLATE compression
 * (automatically falling back to STORE when compression does not shrink an entry).
 * Works identically on host, `wasm32`, and `wasm-gc`.
 */
class ZipArchive {
  static inline final LOCAL_FILE_HEADER_SIG = 0x04034B50;
  static inline final CENTRAL_DIR_HEADER_SIG = 0x02014B50;
  static inline final END_OF_CENTRAL_DIR_SIG = 0x06054B50;
  static inline final UTF8_FLAG = 0x0800;
  static inline final METHOD_STORE = 0;
  static inline final METHOD_DEFLATE = 8;

  /** Create a UTF-8 text entry for `ZipArchive.build`. */
  public static function text(name:String, content:String):ZipEntry
    return ZipEntry(name, Bytes.ofString(content));

  /** Build a standard PKZIP archive containing `entries` with optional UTC timestamp `now`. */
  public static function build(entries:Array<ZipEntry>, ?now:DateTime):Bytes {
    final timestamp = now ?? DateTime.now();
    final dos = toDosTimestamp(timestamp);
    final out = BytesBuffer(4096);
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

      records.push(ZipCentralRecord(nameBytes, method, dos.time, dos.date, crc, payload.length, data.length,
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
}
