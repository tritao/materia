package cadkit.sketch;

import std.bytes.Bytes;

/**
  How a part is recognised across solves (see `CachedPart`, `PartStructure`):
  its structure as a compact 128-bit digest string, and the numbers its
  solution depends on, compared exactly rather than through strings.
 */
class SketchSolveCache {
  static inline final FNV_OFFSET_1:Int64 = 0xcbf29ce484222325;
  static inline final FNV_PRIME_1:Int64 = 0x100000001b3;
  static inline final FNV_OFFSET_2:Int64 = 0x84222325cbf29ce4;
  static inline final FNV_PRIME_2:Int64 = 0x00000100000001f5;

  static inline function mixByte(state:Hash128, byte:Int):Void {
    var b:Int64 = byte & 0xFF;
    state.h1 = (state.h1 ^ b) * FNV_PRIME_1;
    state.h2 = (state.h2 ^ (b + 0x9e3779b9)) * FNV_PRIME_2;
  }

  static inline function mixInt(state:Hash128, value:Int):Void {
    var v:Int64 = value;
    state.h1 = (state.h1 ^ v) * FNV_PRIME_1;
    state.h2 = (state.h2 ^ (v ^ 0x517cc1b7)) * FNV_PRIME_2;
  }

  static function mixString(state:Hash128, text:String):Void {
    final bytes = text.utf8Bytes();
    mixInt(state, bytes.length);
    for (i in 0...bytes.length) {
      var code:Int64 = bytes.get(i);
      state.h1 = (state.h1 ^ code) * FNV_PRIME_1;
      state.h2 = (state.h2 ^ ((code << 1) ^ 0x2545f491)) * FNV_PRIME_2;
    }
  }

  static inline function mixRef(state:Hash128, layout:SketchLayout, id:Null<String>):Void {
    mixByte(state, 1);
    if (id == null) {
      mixByte(state, 0);
      return;
    }
    mixByte(state, 2);
    mixString(state, id);
    var e = layout.entities.get(id);
    if (e != null) {
      mixByte(state, 3);
      mixString(state, e.kind);
      mixString(state, e.first);
      var second = e.second;
      if (second == null) {
        mixByte(state, 0);
      }
      else {
        mixByte(state, 1);
        mixString(state, second);
      }
    }
  }

  /** A 128-bit digest of the part's variables in order, constraint IDs, kinds and references, and the entities they reach. */
  public static function key(layout:SketchLayout, part:SketchPart):String {
    var state = new Hash128(FNV_OFFSET_1, FNV_OFFSET_2);
    var pts = layout.sketch.viewPoints();
    var pointVarEnd = pts.length * 2;
    var radiusIds = layout.radiusEntityIds;
    for (variable in part.variables) {
      if (variable < pointVarEnd) {
        mixString(state, pts[variable >> 1].id);
        mixByte(state, (variable & 1) == 0 ? 10 : 11);
      } else {
        mixString(state, radiusIds[variable - pointVarEnd]);
        mixByte(state, 12);
      }
      mixByte(state, 1);
    }
    mixByte(state, 2);
    for (index in part.constraints) {
      var c = layout.constraintList[index];
      mixString(state, c.id);
      mixByte(state, 1);
      mixString(state, c.kind);
      mixRef(state, layout, c.first);
      mixRef(state, layout, c.second);
      mixRef(state, layout, c.third);
      mixByte(state, 2);
    }
    var bytes = Bytes.alloc(16);
    bytes.setInt64(0, state.h1);
    bytes.setInt64(8, state.h2);
    return bytes.toHex();
  }

  /** Everything numeric a part's solution depends on besides its seed: settings, scale, dimension values, fixed positions. */
  public static function values(layout:SketchLayout, part:SketchPart):Array<Float> {
    var settings = layout.sketch.settings;
    var values:Array<Float> = [];
    values.reserve(5 + part.constraints.length);
    values.push(settings.tolerance);
    values.push(settings.rankTolerance);
    values.push(settings.maxIterations);
    values.push(settings.initialDamping);
    values.push(layout.normalizationScale);
    for (index in part.constraints) {
      var c = layout.constraintList[index];
      values.push(c.value);
      if (c.kind == "fixed") {
        var p = layout.points.get(c.first);
        if (p != null) {
          values.push(p.x);
          values.push(p.y);
        }
      }
    }
    return values;
  }

  public static function sameValues(a:Array<Float>, b:Array<Float>):Bool {
    if (a.length != b.length) return false;
    for (i in 0...a.length) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

private class Hash128 {
  public var h1:Int64;
  public var h2:Int64;

  public inline function new(h1:Int64, h2:Int64) {
    this.h1 = h1;
    this.h2 = h2;
  }
}
