package archkit;

import std.document.Block;
import std.document.Document;

/** Monotonic `a<N>` ID allocator. Never reuses previously deleted IDs. */
internal class IdAllocator {
  /** Largest numeric suffix among all `a<N>` block IDs currently in the document tree, or 0 if none. */
  public static function maxSerial(document:Document):Int {
    var highest = 0;
    function visit(block:Block):Void {
      final id = block.id;
      if (id != null) {
        final n = parseSerial(id);
        if (n > highest) highest = n;
      }
      if (block.kind == "note") {
        final target = block.field("target");
        if (target != null) switch target.expression {
          case Text(t):
            final n = parseSerial(t);
            if (n > highest) highest = n;
          default:
        }
      }
      for (child in block.children) visit(child);
    }
    for (root in document.roots) visit(root);
    return highest;
  }

  static function parseSerial(id:String):Int {
    final bytes = id.utf8Bytes();
    if (bytes.length < 2 || bytes.get(0) != "a".code) return 0;
    final first = bytes.get(1);
    if (first < "1".code || first > "9".code) return 0;
    for (i in 2...bytes.length) {
      final c = bytes.get(i);
      if (c < "0".code || c > "9".code) return 0;
    }
    return switch Int.parse(id.slice(id.indexAfter(id.startIndex()))) {
      case Ok(n) if (n > 0): n;
      default: 0;
    };
  }

  /** Allocate fresh monotonic IDs strictly above `maxSerial(document)` and `minSerial`. */
  public static function reserve(document:Document, minSerial:Int = 0):Void->String {
    var serial = maxSerial(document).max(minSerial) + 1;
    return () -> {
      while (document.byId("a" + serial) != null) serial++;
      return "a" + serial++;
    };
  }
}
