package materia.cad.ir;

import materia.cad.ir.FeatureGraphCurveOps.Vec3;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphOpCode;
import std.collections.ReadonlyArray;
import std.expression.Value;

/** Internal `BlueprintFeature` field readers and selector-flag parsers for `FeatureGraphProgram`. */
class FeatureGraphFieldReader {
  public static function requireLength(fields:Map<String, Value>, keys:Array<String>,
      owner:String):Result<Float, String> {
    final found = readOptionalLength(fields, keys);
    if (found == null) return Err('$owner missing required length field (${keys.join("/")})');
    return Ok(found);
  }

  public static function readLength(fields:Map<String, Value>, keys:Array<String>, fallback:Float):Float
    return readOptionalLength(fields, keys) ?? fallback;

  public static function readOptionalLength(fields:Map<String, Value>, keys:Array<String>):Null<Float> {
    for (key in keys) {
      final v = fields.get(key);
      if (v == null) continue;
      if (v is Number(n, dim)) {
        if ((dim == "" || dim == "length") && Math.isFinite(n)) return n;
      }
    }
    return null;
  }

  public static function readOptionalScalar(fields:Map<String, Value>, keys:Array<String>):Null<Float> {
    for (key in keys) {
      final v = fields.get(key);
      if (v == null) continue;
      if (v is Number(n, dim)) {
        if (dim == "" && Math.isFinite(n)) return n;
      }
    }
    return null;
  }

  public static function readString(fields:Map<String, Value>, keys:Array<String>):Null<String> {
    for (key in keys) {
      final v = fields.get(key);
      if (v == null) continue;
      if (v is Text(s)) return s;
    }
    return null;
  }

  public static function readStringList(fields:Map<String, Value>, keys:Array<String>):Null<Array<String>> {
    for (key in keys) {
      final v = fields.get(key);
      if (v == null) continue;
      if (v is List(items)) {
        final out:Array<String> = [];
        for (item in items) {
          if (item is Text(s)) out.push(s) else return null;
        }
        return out;
      }
    }
    return null;
  }

  public static function readBool(fields:Map<String, Value>, keys:Array<String>, fallback:Bool):Bool {
    for (key in keys) {
      final v = fields.get(key);
      if (v == null) continue;
      if (v is Boolean(b)) return b;
    }
    return fallback;
  }

  public static function decodeVec3Items(items:ReadonlyArray<Value>, owner:String):Result<Vec3, String> {
    if (items.length != 3) return Err('$owner must be a 3-element vector');
    final nums:Array<Float> = [];
    for (item in items) {
      if (item is Number(n, dim)) {
        if ((dim == "" || dim == "length") && Math.isFinite(n)) {
          nums.push(n);
        } else {
          return Err('$owner requires 3 finite numeric components');
        }
      } else {
        return Err('$owner requires 3 finite numeric components');
      }
    }
    return Ok({x: nums[0], y: nums[1], z: nums[2]});
  }

  public static function readUnitVec3(fields:Map<String, Value>, keys:Array<String>, fallback:Vec3,
      owner:String):Result<Vec3, String> {
    for (key in keys) {
      final v = fields.get(key);
      if (v == null) continue;
      if (v is List(items)) {
        if (items.length != 3) return Err('$owner must be a 3-element vector');
        final nums:Array<Float> = [];
        for (item in items) {
          if (item is Number(n, _)) {
            if (!Math.isFinite(n)) return Err('$owner requires numeric components');
            nums.push(n);
          } else {
            return Err('$owner requires numeric components');
          }
        }
        final len = Math.sqrt(nums[0] * nums[0] + nums[1] * nums[1] + nums[2] * nums[2]);
        if (len < 1e-12) return Err('$owner must not be zero');
        return Ok({x: nums[0] / len, y: nums[1] / len, z: nums[2] / len});
      }
      return Err('$owner must be a 3-element vector');
    }
    return Ok(fallback);
  }

  public static function readRawVec3(fields:Map<String, Value>, keys:Array<String>, fallback:Vec3,
      owner:String):Result<Vec3, String> {
    for (key in keys) {
      final v = fields.get(key);
      if (v == null) continue;
      if (v is List(items)) {
        if (items.length != 3) return Err('$owner must be a 3-element vector');
        final nums:Array<Float> = [];
        for (item in items) {
          if (item is Number(n, dim)) {
            if ((dim == "" || dim == "length") && Math.isFinite(n)) {
              nums.push(n);
            } else {
              return Err('$owner requires 3 finite numeric components');
            }
          } else {
            return Err('$owner requires 3 finite numeric components');
          }
        }
        return Ok({x: nums[0], y: nums[1], z: nums[2]});
      }
      return Err('$owner must be a 3-element vector');
    }
    return Ok(fallback);
  }

  public static function requireCount(fields:Map<String, Value>, keys:Array<String>,
      owner:String):Result<Int, String> {
    for (key in keys) {
      final v = fields.get(key);
      if (v == null) continue;
      if (v is Number(n, dim)) {
        if (dim == "" && Math.isFinite(n) && Math.floor(n) == n && n >= 1.0
          && n <= FeatureGraphOpCode.MAX_PATTERN_INSTANCES) {
          return Ok(n.toInt());
        }
      }
      return Err('$owner count must be an integer in [1, ${FeatureGraphOpCode.MAX_PATTERN_INSTANCES}]');
    }
    return Err('$owner missing required count field');
  }

  public static function readOptionalCount(fields:Map<String, Value>, keys:Array<String>, fallback:Int,
      owner:String):Result<Int, String> {
    for (key in keys) {
      final v = fields.get(key);
      if (v == null) continue;
      if (v is Number(n, dim)) {
        if (dim == "" && Math.isFinite(n) && Math.floor(n) == n && n >= 1.0
          && n <= FeatureGraphOpCode.MAX_PATTERN_INSTANCES) {
          return Ok(n.toInt());
        }
      }
      return Err('$owner count must be an integer in [1, ${FeatureGraphOpCode.MAX_PATTERN_INSTANCES}]');
    }
    return Ok(fallback);
  }

  public static function readLinearStep(fields:Map<String, Value>, vecKeys:Array<String>, dirKeys:Array<String>,
      spacingKeys:Array<String>, scalarKeys:Array<String>, required:Bool,
      owner:String):Result<Vec3, String> {
    for (key in vecKeys) {
      if (fields.exists(key)) return readRawVec3(fields, [key], {x: 0.0, y: 0.0, z: 0.0}, owner);
    }
    final spacingOpt = readOptionalLength(fields, spacingKeys);
    var hasDir = false;
    for (key in dirKeys) {
      if (fields.exists(key)) hasDir = true;
    }
    if (spacingOpt != null || hasDir) {
      final spacing = spacingOpt ?? {
        return Err('$owner requires spacing alongside direction');
      };
      if (!Math.isFinite(spacing)) return Err('$owner spacing must be finite');
      final dir = try readUnitVec3(fields, dirKeys, {x: 1.0, y: 0.0, z: 0.0}, owner);
      return Ok(FeatureGraphCurveOps.scale3(dir, spacing));
    }
    if (scalarKeys.length == 3 && (fields.exists(scalarKeys[0]) || fields.exists(scalarKeys[1])
      || fields.exists(scalarKeys[2]))) {
      return Ok({
        x: readLength(fields, [scalarKeys[0]], 0.0),
        y: readLength(fields, [scalarKeys[1]], 0.0),
        z: readLength(fields, [scalarKeys[2]], 0.0)
      });
    }
    if (!required) return Ok({x: 0.0, y: 0.0, z: 0.0});
    return Err('$owner requires step vector, dx/dy/dz, or direction + spacing');
  }

  public static function readOptionalAngleDeg(fields:Map<String, Value>, keys:Array<String>, fallbackDeg:Float,
      owner:String):Result<Float, String> {
    for (key in keys) {
      final v = fields.get(key);
      if (v == null) continue;
      return switch v {
        case Number(n, dim) if (dim == ""): Ok(n);
        case Number(n, dim) if (dim == "angle"): Ok(n * (180.0 / Math.PI));
        default: Err('$owner must be an angle or degree number');
      };
    }
    return Ok(fallbackDeg);
  }

  public static function parseEdgeSelectorToken(raw:String, owner:String):Result<Int, String> {
    return switch PartFeatureSemantics.parseEdgeSelectorToken(raw, true) {
      case Ok(SelectAll): Ok(FeatureGraphOpCode.EDGE_SELECT_ALL);
      case Ok(SelectTop): Ok(FeatureGraphOpCode.EDGE_SELECT_TOP);
      case Ok(SelectBottom): Ok(FeatureGraphOpCode.EDGE_SELECT_BOTTOM);
      case Ok(SelectVertical): Ok(FeatureGraphOpCode.EDGE_SELECT_VERTICAL);
      case Ok(SelectEnds): Ok(FeatureGraphOpCode.EDGE_SELECT_TOP | FeatureGraphOpCode.EDGE_SELECT_BOTTOM);
      case Err(reason): Err('$owner: $reason');
    };
  }

  public static function readEdgeSelectorFlags(fields:Map<String, Value>, owner:String):Result<Int, String> {
    for (key in ["edges", "selector", "edgeSelector", "edge_selector"]) {
      final v = fields.get(key);
      if (v == null) continue;
      return switch v {
        case Text(s):
          parseEdgeSelectorToken(s, owner);
        case List(items):
          if (items.length == 0) return Ok(FeatureGraphOpCode.EDGE_SELECT_ALL);
          var mask = 0;
          for (item in items) {
            if (item is Text(tok)) {
              final bit = try parseEdgeSelectorToken(tok, owner);
              mask = mask | bit;
            } else {
              return Err('$owner edge selector list must contain strings');
            }
          }
          Ok(mask);
        default:
          Err('$owner edge selector must be a string or list of strings');
      };
    }
    return Ok(FeatureGraphOpCode.EDGE_SELECT_ALL);
  }

  public static function parseFaceSelectorToken(raw:String, owner:String):Result<Int, String> {
    return switch PartFeatureSemantics.parseShellFaceToken(raw, true) {
      case Ok(Closed): Ok(FeatureGraphOpCode.FACE_SELECT_NONE);
      case Ok(AxisMax): Ok(FeatureGraphOpCode.FACE_SELECT_TOP);
      case Ok(AxisMin): Ok(FeatureGraphOpCode.FACE_SELECT_BOTTOM);
      case Ok(YMin): Ok(FeatureGraphOpCode.FACE_SELECT_FRONT);
      case Ok(YMax): Ok(FeatureGraphOpCode.FACE_SELECT_BACK);
      case Ok(XMin): Ok(FeatureGraphOpCode.FACE_SELECT_LEFT);
      case Ok(XMax): Ok(FeatureGraphOpCode.FACE_SELECT_RIGHT);
      case Ok(AxisEnds): Ok(FeatureGraphOpCode.FACE_SELECT_TOP | FeatureGraphOpCode.FACE_SELECT_BOTTOM);
      case Err(reason): Err('$owner: $reason');
    };
  }

  public static function readFaceSelectorFlags(fields:Map<String, Value>, owner:String):Result<Int, String> {
    for (key in ["openFaces", "open_faces", "faces", "selector"]) {
      final v = fields.get(key);
      if (v == null) continue;
      return switch v {
        case Text(s):
          parseFaceSelectorToken(s, owner);
        case List(items):
          if (items.length == 0) return Ok(FeatureGraphOpCode.FACE_SELECT_NONE);
          var mask = 0;
          for (item in items) {
            if (item is Text(tok)) {
              final bit = try parseFaceSelectorToken(tok, owner);
              mask = mask | bit;
            } else {
              return Err('$owner face selector list must contain strings');
            }
          }
          Ok(mask);
        default:
          Err('$owner face selector must be a string or list of strings');
      };
    }
    return Ok(FeatureGraphOpCode.FACE_SELECT_NONE);
  }
}
