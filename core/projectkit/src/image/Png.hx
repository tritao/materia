package materia.image;

import std.bytes.Bytes;
import std.compression.Deflate;
import std.compression.Gzip;

/** Pure-Haxe PNG writer for RGBA8 images backed by RFC 1950 zlib compression. */
class Png {
  public static function rgba(width:Int, height:Int, pixels:Bytes):Bytes {
    final rowStride = width * 4;
    final raw = Bytes.alloc(height * (rowStride + 1));
    for (y in 0...height) {
      final dst = y * (rowStride + 1);
      raw.set(dst, 0);
      raw.blit(dst + 1, pixels, y * rowStride, rowStride);
    }
    final zlib = Deflate.compressZlib(raw);
    final header = Bytes.alloc(13);
    bigEndian(header, 0, width);
    bigEndian(header, 4, height);
    header.set(8, 8);
    header.set(9, 6);
    final chunks = [chunk("IHDR", header), chunk("IDAT", zlib), chunk("IEND", Bytes.alloc(0))];
    var length = 8;
    for (piece in chunks) length += piece.length;
    final out = Bytes.alloc(length);
    final signature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
    for (index in 0...signature.length) out.set(index, signature[index]);
    var position = 8;
    for (piece in chunks) {
      out.blit(position, piece, 0, piece.length);
      position += piece.length;
    }
    return out;
  }

  static function chunk(type:String, data:Bytes):Bytes {
    final out = Bytes.alloc(12 + data.length);
    bigEndian(out, 0, data.length);
    final typeBytes = type.utf8Bytes();
    for (index in 0...4) out.set(4 + index, typeBytes.get(index));
    out.blit(8, data, 0, data.length);
    final crcInput = out.sub(4, 4 + data.length);
    bigEndian(out, 8 + data.length, Gzip.crc32(crcInput));
    return out;
  }

  static function bigEndian(bytes:Bytes, offset:Int, value:Int):Void {
    bytes.set(offset, (value >>> 24) & 0xff);
    bytes.set(offset + 1, (value >>> 16) & 0xff);
    bytes.set(offset + 2, (value >>> 8) & 0xff);
    bytes.set(offset + 3, value & 0xff);
  }
}
