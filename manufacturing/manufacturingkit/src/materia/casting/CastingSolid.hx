package materia.casting;

import std.json.JsonValue;

/** Solid primitive in its own frame: centred in XY, from Z=0 to height.
 * Insert bodies and design cuts share this geometry. Insert holes remain separate.
 * A cylinder is exact geometry, never its bounding box for box-only analysis.
 */
enum CastingSolid {
  Box(width:Float, depth:Float, height:Float);
  Cylinder(diameter:Float, height:Float);
}

/** One neutral encoding for solid primitives. The containing document owns versioning. */
class CastingSolidCodec {
  public static function copy(body:CastingSolid):CastingSolid return snapshot(record(body));

  public static function encode(body:CastingSolid):String return materia.project.CanonicalJson.write(record(body));

  public static function decode(text:String):CastingSolid return snapshot(CastingRecordCodec.parseJsonValue(text));

  /** Explicit box-only gate; never projects a round body onto a rectangular one. */
  public static function box(body:CastingSolid, id:String):{width:Float, depth:Float, height:Float} {
    validate(body);
    return switch body {
      case Box(width, depth, height):
        {width: width, depth: depth, height: height};
      case Cylinder(_, _):
        throw "Unsupported non-box solid: " + id;
    };
  }

  public static function height(body:CastingSolid):Float {
    validate(body);
    return switch body {
      case Box(_, _, height), Cylinder(_, height):
        height;
    };
  }

  public static function snapshot(raw:JsonValue):CastingSolid {
    final obj = CastingRecordCodec.requireObject(raw, "casting solid");
    final kind = CastingRecordCodec.jsonString(obj, "kind");
    final body = switch kind {
      case "box":
        CastingRecordCodec.jsonFields(obj, ["kind", "width", "depth", "height"]);
        Box(CastingRecordCodec.jsonNumber(obj, "width"),
          CastingRecordCodec.jsonNumber(obj, "depth"),
          CastingRecordCodec.jsonNumber(obj, "height"));
      case "cylinder":
        CastingRecordCodec.jsonFields(obj, ["kind", "diameter", "height"]);
        Cylinder(CastingRecordCodec.jsonNumber(obj, "diameter"), CastingRecordCodec.jsonNumber(obj, "height"));
      default:
        throw "Unsupported casting solid kind: " + kind;
    };
    validate(body);
    return body;
  }

  public static function record(body:CastingSolid):JsonValue {
    validate(body);
    return switch body {
      case Box(width, depth, height):
        materia.project.CanonicalJson.toJsonValue({kind: "box", width: width, depth: depth, height: height});
      case Cylinder(diameter, height):
        materia.project.CanonicalJson.toJsonValue({kind: "cylinder", diameter: diameter, height: height});
    };
  }

  public static function validate(body:CastingSolid):Void {
    if (body == null) throw "Missing casting solid";
    final dimensions = switch body {
      case Box(width, depth, height):
        [width, depth, height];
      case Cylinder(diameter, height):
        [diameter, height];
    };
    for (dimension in dimensions) {
      if (!Math.isFinite(dimension)
        || dimension <= 0) {
        throw "Casting solid dimensions must be finite and positive";
      }
    }
  }
}
