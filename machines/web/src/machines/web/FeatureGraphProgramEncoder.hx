package machines.web;

import componentkit.Blueprint.BlueprintFeature;
import std.Int64;
import std.collections.ReadonlyArray;
import std.document.Block;
import std.document.Document;
import std.expression.Evaluator;
import std.expression.Expression;
import std.expression.Units;
import std.expression.Value;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.schema.HxonPath;

/** Flat POD FeatureGraph operation matching `cad_feature_op` in `core/cadkit/core/include/cadkit.h`. */
struct EncodedFeatureOp {
  public final opcode:Int;
  public final flags:Int;
  public final target:Int;
  public final tool:Int;
  public final ax:Float;
  public final ay:Float;
  public final az:Float;
  public final bx:Float;
  public final by:Float;
  public final bz:Float;
  public final cx:Float;
  public final cy:Float;
  public final cz:Float;
  public final p0:Float;
  public final p1:Float;
  public final p2:Float;
  public final p3:Float;
  public final profileLoopOffset:Int;
  public final profileLoopCount:Int;
}

/** Complete local-space FeatureGraph program ready for Manifold-WASM execution. */
struct EncodedFeatureProgram {
  public final ops:Array<EncodedFeatureOp>;
  public final profileXy:Array<Float>;
  public final profileLoopCounts:Array<Int>;
  public final outputOpIndex:Int;
}

private typedef Vec3 = {
  x:Float,
  y:Float,
  z:Float
}

private typedef Pt2 = {
  x:Float,
  y:Float
}

private typedef LocalPlane = {
  origin:Vec3,
  xDir:Vec3,
  yDir:Vec3,
  normal:Vec3
}

private typedef LoweredProfile = {
  plane:LocalPlane,
  shapeKind:String,
  isRectangle:Bool,
  isCircle:Bool,
  width:Float,
  height:Float,
  radius:Float,
  outer:Array<Pt2>,
  holes:Array<Array<Pt2>>
}

private typedef FaceHoleRecord = {
  u:Float,
  v:Float,
  r:Float
}

private typedef BoxTrackMeta = {
  xmin:Float,
  xmax:Float,
  ymin:Float,
  ymax:Float,
  zmin:Float,
  zmax:Float,
  faceHoles:Map<String, Array<FaceHoleRecord>>
}

/**
 * Pure-data encoder from `FeatureGraph` blueprints and `.part.hxon` documents into
 * flat `cad_feature_op` + 2D profile side-table programs for zero-OCCT Manifold-WASM.
 */
class FeatureGraphProgramEncoder {
  public static inline final OP_BOX = 1;
  public static inline final OP_CYLINDER = 2;
  public static inline final OP_HOLE = 3;
  public static inline final OP_FUSE = 4;
  public static inline final OP_CUT = 5;
  public static inline final OP_COMMON = 6;
  public static inline final OP_TRANSLATE = 7;
  public static inline final OP_TRANSFORM = 8;
  public static inline final OP_SPHERE = 9;
  public static inline final OP_FILLET_ALL = 10;
  public static inline final OP_CHAMFER_ALL = 11;
  public static inline final OP_EXTRUDE = 12;
  public static inline final OP_REVOLVE = 13;
  public static inline final OP_LINEAR_PATTERN = 14;
  public static inline final OP_CIRCULAR_PATTERN = 15;
  public static inline final FLAG_CIRCULAR_NO_ORIENT = 1;
  public static inline final MAX_PATTERN_INSTANCES = 256;
  public static inline final DEFAULT_PROFILE_SEGMENTS = 64;
  public static inline final NO_INPUT = -1;

  /** Encode a `BlueprintFeature` graph into a flat Manifold-ready program. */
  public static function encodeFeatures(features:ReadonlyArray<BlueprintFeature>,
      ?explicitOutputId:String):Null<EncodedFeatureProgram> {
    if (features.length == 0) return null;

    final ops:Array<EncodedFeatureOp> = [];
    final profileXy:Array<Float> = [];
    final profileLoopCounts:Array<Int> = [];
    final idToOpIndex = new Map<String, Int>();
    var lastSolidIdx = -1;

    for (f in features) {
      final kind = f.kind.trim().toLowerCase();
      final fields = f.fields;
      var opIndex = -1;

      switch kind {
        case "box", "block":
          final op = packBoxOp(fields);
          if (op == null) continue;
          opIndex = ops.length;
          ops.push(op);

        case "cylinder":
          final op = packCylinderOp(fields);
          if (op == null) continue;
          opIndex = ops.length;
          ops.push(op);

        case "sphere":
          final rOpt = readOptionalNum(fields, ["radius"]);
          final dOpt = readOptionalNum(fields, ["diameter"]);
          final radius = rOpt != null ? rOpt : (dOpt != null ? dOpt * 0.5 : 0.0);
          if (!(radius > 0.0)) continue;
          final ox = readNum(fields, ["x", "ox", "origin_x", "cx"], 0.0);
          final oy = readNum(fields, ["y", "oy", "origin_y", "cy"], 0.0);
          final oz = readNum(fields, ["z", "oz", "origin_z", "cz"], 0.0);
          opIndex = ops.length;
          ops.push(makeOp(OP_SPHERE, NO_INPUT, NO_INPUT, ox, oy, oz, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, radius, 0.0, 0.0,
            0.0, 0, 0));

        case "cut", "fuse", "add", "union", "common", "intersect", "boolean":
          final opName = kind == "boolean" ? (readStr(fields, ["operation"]) ?? "fuse") : kind;
          final opcode = switch opName.toLowerCase() {
            case "fuse", "add", "union": OP_FUSE;
            case "cut", "subtract": OP_CUT;
            case "common", "intersect": OP_COMMON;
            default: 0;
          };
          if (opcode == 0) continue;
          final firstId = readStr(fields, ["first", "target"]);
          final secondId = readStr(fields, ["second", "tool"]);
          final firstIdx = firstId != null ? (idToOpIndex.get(firstId) ?? -1) : lastSolidIdx;
          if (firstIdx < 0) continue;
          var secondIdx = -1;
          if (secondId != null) {
            secondIdx = idToOpIndex.get(secondId) ?? -1;
          } else if (readOptionalNum(fields, ["x", "width"]) != null) {
            final toolBox = packBoxOp(fields);
            if (toolBox != null) {
              secondIdx = ops.length;
              ops.push(toolBox);
            }
          }
          if (secondIdx < 0) continue;
          opIndex = ops.length;
          ops.push(makeOp(opcode, firstIdx, secondIdx, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
            0, 0));

        case "hole":
          final targetId = readStr(fields, ["target", "first"]);
          final targetIdx = targetId != null ? (idToOpIndex.get(targetId) ?? -1) : lastSolidIdx;
          if (targetIdx < 0) continue;
          final rOpt = readOptionalNum(fields, ["radius"]);
          final dOpt = readOptionalNum(fields, ["diameter"]);
          final radius = rOpt != null ? rOpt : (dOpt != null ? dOpt * 0.5 : 0.0);
          if (!(radius > 0.0)) continue;
          final ox = readNum(fields, ["x", "ox", "origin_x"], 0.0);
          final oy = readNum(fields, ["y", "oy", "origin_y"], 0.0);
          final oz = readNum(fields, ["z", "oz", "origin_z"], 0.0);
          final axis = readVec3(fields, ["axis"], {x: 0.0, y: 0.0, z: 1.0});
          final depthOpt = readOptionalNum(fields, ["depth", "length", "height"]);
          var fromVal = readNum(fields, ["from"], depthOpt == null ? -1000.0 : 0.0);
          var toVal = readNum(fields, ["to"], depthOpt ?? 1000.0);
          if (toVal < fromVal) {
            final tmp = fromVal;
            fromVal = toVal;
            toVal = tmp;
          }
          if (!(toVal > fromVal)) continue;
          opIndex = ops.length;
          ops.push(makeOp(OP_HOLE, targetIdx, NO_INPUT, ox, oy, oz, axis.x, axis.y, axis.z, 0.0, 0.0, 0.0, fromVal,
            toVal, radius, 0.0, 0, 0));

        case "place", "translate":
          final srcId = readStr(fields, ["source", "target"]);
          final srcIdx = srcId != null ? (idToOpIndex.get(srcId) ?? -1) : lastSolidIdx;
          if (srcIdx < 0) continue;
          final ox = readNum(fields, ["x", "ox", "dx"], 0.0);
          final oy = readNum(fields, ["y", "oy", "dy"], 0.0);
          final oz = readNum(fields, ["z", "oz", "dz"], 0.0);
          if (fields.exists("x_axis") || fields.exists("z_axis")) {
            final xDir = readVec3(fields, ["x_axis"], {x: 1.0, y: 0.0, z: 0.0});
            final zDir = readVec3(fields, ["z_axis"], {x: 0.0, y: 0.0, z: 1.0});
            opIndex = ops.length;
            ops.push(makeOp(OP_TRANSFORM, srcIdx, NO_INPUT, ox, oy, oz, xDir.x, xDir.y, xDir.z, zDir.x, zDir.y, zDir.z,
              0.0, 0.0, 0.0, 0.0, 0, 0));
          } else {
            opIndex = ops.length;
            ops.push(makeOp(OP_TRANSLATE, srcIdx, NO_INPUT, ox, oy, oz, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
              0.0, 0, 0));
          }

        case "fillet":
          final srcId = readStr(fields, ["source", "target"]);
          final srcIdx = srcId != null ? (idToOpIndex.get(srcId) ?? -1) : lastSolidIdx;
          final radius = readOptionalNum(fields, ["radius"]);
          if (srcIdx < 0 || radius == null || !(radius > 0.0)) continue;
          opIndex = ops.length;
          ops.push(makeOp(OP_FILLET_ALL, srcIdx, NO_INPUT, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, radius, 0.0,
            0.0, 0.0, 0, 0));

        case "chamfer":
          final srcId = readStr(fields, ["source", "target"]);
          final srcIdx = srcId != null ? (idToOpIndex.get(srcId) ?? -1) : lastSolidIdx;
          final dist = readOptionalNum(fields, ["distance"]);
          if (srcIdx < 0 || dist == null || !(dist > 0.0)) continue;
          opIndex = ops.length;
          ops.push(makeOp(OP_CHAMFER_ALL, srcIdx, NO_INPUT, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, dist, 0.0, 0.0,
            0.0, 0, 0));

        case "extrude":
          final outer = readProfileLoop(fields, false, DEFAULT_PROFILE_SEGMENTS);
          if (outer == null || outer.length < 3) continue;
          final holeLoops:Array<Array<Pt2>> = [];
          final holesVal = fields.get("holes");
          if (holesVal != null) {
            if (holesVal is List(items)) {
              for (item in items) {
                final loop = readHoleLoop(item, DEFAULT_PROFILE_SEGMENTS);
                if (loop != null && loop.length >= 3) holeLoops.push(loop);
              }
            }
          }
          final shapeKindOpt = readStr(fields, ["shape"]);
          final extrudeHeightKeys = if (shapeKindOpt != null) {
            switch shapeKindOpt.trim().toLowerCase() {
              case "rect", "rectangle", "rounded_rect", "rounded-rect", "rounded-rectangle", "rounded_rectangle":
                ["amount", "depth", "thickness", "extrudeHeight", "extrude_height", "length"];
              case "slot", "capsule", "stadium":
                ["amount", "depth", "thickness", "extrudeHeight", "extrude_height", "height"];
              default:
                ["amount", "depth", "thickness", "extrudeHeight", "extrude_height", "height", "length"];
            }
          } else {
            ["height", "amount", "depth", "thickness", "length"];
          };
          final height = readOptionalNum(fields, extrudeHeightKeys);
          if (height == null || !Math.isFinite(height) || Math.abs(height) <= 1e-12) continue;
          final ox = readNum(fields, ["x", "ox", "origin_x"], 0.0);
          final oy = readNum(fields, ["y", "oy", "origin_y"], 0.0);
          final oz = readNum(fields, ["z", "oz", "origin_z"], 0.0);
          final zDir = readVec3(fields, ["axis", "zAxis", "z_axis", "normal"], {x: 0.0, y: 0.0, z: 1.0});
          final xDir = (fields.exists("xAxis") || fields.exists("x_axis"))
            ? readVec3(fields, ["xAxis", "x_axis"], {x: 1.0, y: 0.0, z: 0.0})
            : canonicalPerpX(zDir);
          final loopOffset = profileLoopCounts.length;
          appendLoop(profileXy, profileLoopCounts, normalizeLoopWinding(outer, true));
          for (hl in holeLoops) appendLoop(profileXy, profileLoopCounts, normalizeLoopWinding(hl, false));
          opIndex = ops.length;
          ops.push(makeOp(OP_EXTRUDE, NO_INPUT, NO_INPUT, ox, oy, oz, xDir.x, xDir.y, xDir.z, zDir.x, zDir.y, zDir.z,
            height, 0.0, 0.0, 0.0, loopOffset, 1 + holeLoops.length));

        case "revolve":
          final outer = readProfileLoop(fields, false, DEFAULT_PROFILE_SEGMENTS);
          if (outer == null || outer.length < 3) continue;
          final holeLoops:Array<Array<Pt2>> = [];
          final holesVal = fields.get("holes");
          if (holesVal != null) {
            if (holesVal is List(items)) {
              for (item in items) {
                final loop = readHoleLoop(item, DEFAULT_PROFILE_SEGMENTS);
                if (loop != null && loop.length >= 3) holeLoops.push(loop);
              }
            }
          }
          final angleDeg = readAngleDeg(fields, ["angle", "angleDeg", "angle_deg"], 360.0);
          if (!Math.isFinite(angleDeg) || angleDeg <= 1e-6 || angleDeg > 360.0 + 1e-9) continue;
          final segs = readOptionalNum(fields, ["segments", "circularSegments", "circular_segments"]) ?? 0.0;
          final ox = readNum(fields, ["x", "ox", "origin_x"], 0.0);
          final oy = readNum(fields, ["y", "oy", "origin_y"], 0.0);
          final oz = readNum(fields, ["z", "oz", "origin_z"], 0.0);
          final axisDir = readVec3(fields, ["axis", "zAxis", "z_axis"], {x: 0.0, y: 0.0, z: 1.0});
          final hasX = fields.exists("xAxis") || fields.exists("x_axis") || fields.exists("radialAxis")
            || fields.exists("radial_axis");
          final xDir = hasX
            ? readVec3(fields, ["xAxis", "x_axis", "radialAxis", "radial_axis"], {x: 1.0, y: 0.0, z: 0.0})
            : {x: 0.0, y: 0.0, z: 0.0};
          final loopOffset = profileLoopCounts.length;
          appendLoop(profileXy, profileLoopCounts, normalizeLoopWinding(outer, true));
          for (hl in holeLoops) appendLoop(profileXy, profileLoopCounts, normalizeLoopWinding(hl, false));
          opIndex = ops.length;
          ops.push(makeOp(OP_REVOLVE, NO_INPUT, NO_INPUT, ox, oy, oz, axisDir.x, axisDir.y, axisDir.z, xDir.x, xDir.y,
            xDir.z, angleDeg, segs, 0.0, 0.0, loopOffset, 1 + holeLoops.length));

        case "linear_pattern", "linearpattern", "linear-pattern":
          final srcId = readStr(fields, ["source", "target"]);
          final srcIdx = srcId != null ? (idToOpIndex.get(srcId) ?? -1) : lastSolidIdx;
          if (srcIdx < 0) continue;
          final count1 = readPatternCount(fields, ["count", "count_x", "count1"]);
          if (count1 == null) continue;
          final count2Opt = readPatternCount(fields, ["count_y", "count2", "secondCount", "second_count", "rows"]);
          final count2 = count2Opt ?? 1;
          if (count1 * count2 > MAX_PATTERN_INSTANCES) continue;
          final step1 = readLinearStep(fields, ["step", "step1", "delta"], ["direction"], ["spacing"],
            ["dx", "dy", "dz"], count1 > 1);
          if (step1 == null) continue;
          final step2 = readLinearStep(fields, ["step2", "step_y"],
            ["direction2", "secondDirection", "second_direction"],
            ["spacing2", "secondSpacing", "second_spacing"], [], count2 > 1);
          if (step2 == null) continue;
          final explicitOffset = readRawVec3(fields, ["offset", "baseOffset", "base_offset"],
            {x: 0.0, y: 0.0, z: 0.0});
          final centered = readBool(fields, ["centered", "centred"], false);
          final baseOffset = if (centered) {
            sub3(sub3(explicitOffset, scale3(step1, 0.5 * (count1 - 1))), scale3(step2, 0.5 * (count2 - 1)));
          } else {
            explicitOffset;
          };
          opIndex = ops.length;
          ops.push(makeOp(OP_LINEAR_PATTERN, srcIdx, NO_INPUT, step1.x, step1.y, step1.z, step2.x, step2.y, step2.z,
            baseOffset.x, baseOffset.y, baseOffset.z, count1, count2, 0.0, 0.0, 0, 0));

        case "circular_pattern", "circularpattern", "circular-pattern", "polar_pattern":
          final srcId = readStr(fields, ["source", "target"]);
          final srcIdx = srcId != null ? (idToOpIndex.get(srcId) ?? -1) : lastSolidIdx;
          if (srcIdx < 0) continue;
          final count = readPatternCount(fields, ["count"]);
          if (count == null) continue;
          final origin = if (fields.exists("origin")) {
            readRawVec3(fields, ["origin"], {x: 0.0, y: 0.0, z: 0.0});
          } else {
            {
              x: readNum(fields, ["x", "ox", "origin_x"], 0.0),
              y: readNum(fields, ["y", "oy", "origin_y"], 0.0),
              z: readNum(fields, ["z", "oz", "origin_z"], 0.0)
            };
          };
          final axisDir = readVec3(fields, ["axis"], {x: 0.0, y: 0.0, z: 1.0});
          final angleDeg = readAngleDeg(fields, ["angle", "angle_deg", "angleDeg", "span"], 360.0);
          if (!Math.isFinite(angleDeg) || angleDeg <= 1e-6 || angleDeg > 360.0 + 1e-9) continue;
          final startAngleDeg = readAngleDeg(fields, ["startAngle", "start_angle", "start"], 0.0);
          if (!Math.isFinite(startAngleDeg)) continue;
          final radius = readNum(fields, ["radius"], 0.0);
          if (!Math.isFinite(radius) || radius < 0.0) continue;
          final radialDir = fields.exists("radial")
            ? readVec3(fields, ["radial"], {x: 1.0, y: 0.0, z: 0.0})
            : {x: 0.0, y: 0.0, z: 0.0};
          final orient = readBool(fields, ["orient"], true);
          final opFlags = orient ? 0 : FLAG_CIRCULAR_NO_ORIENT;
          opIndex = ops.length;
          ops.push(makeOp(OP_CIRCULAR_PATTERN, srcIdx, NO_INPUT, origin.x, origin.y, origin.z, axisDir.x, axisDir.y,
            axisDir.z, radialDir.x, radialDir.y, radialDir.z, count, angleDeg, startAngleDeg, radius, 0, 0, opFlags));

        default:
          continue;
      }

      if (opIndex >= 0) {
        if (f.id != "") idToOpIndex.set(f.id, opIndex);
        lastSolidIdx = opIndex;
      }
    }

    if (ops.length == 0) return null;
    var outputOpIndex = -1;
    if (explicitOutputId != null) {
      final resolved = idToOpIndex.get(explicitOutputId);
      if (resolved != null) outputOpIndex = resolved;
    }
    return new EncodedFeatureProgram(ops, profileXy, profileLoopCounts, outputOpIndex);
  }

  /**
   * Lower a pure-data `.part.hxon` source string (`block`, `cylinder`, `sketch`/`profile` +
   * `extrude`/`revolve`, `hole` plain/counterbore, `boolean` fuse/cut/common) into an exact
   * `EncodedFeatureProgram` without OCCT.
   */
  public static function lowerHxonPart(source:String):Null<EncodedFeatureProgram> {
    final doc = switch Document.parse(source) {
      case Ok(parsed): parsed;
      case Err(_): return null;
    };
    if (doc.roots.length != 1 || doc.roots[0].kind != "part") return null;
    final root = doc.roots[0];

    final bindings = new Map<String, Expression>();
    final aliases = new Map<String, String>();
    final prefixOf = new Map<Block, String>();
    final counts = new Map<String, Int>();
    final allNodes:Array<Block> = [];

    // Flatten root children and optional `body` children for key generation.
    final queue:Array<Block> = [root];
    var qIdx = 0;
    while (qIdx < queue.length) {
      final b = queue[qIdx++];
      allNodes.push(b);
      final base = HxonPath.blockPath(b);
      counts.set(base, (counts.get(base) ?? 0) + 1);
      for (ch in b.children) queue.push(ch);
    }
    final seen = new Map<String, Int>();
    for (b in allNodes) {
      final base = HxonPath.blockPath(b);
      final total = counts.get(base) ?? 1;
      final prefix = if (total == 1) {
        base;
      } else {
        final idx = (seen.get(base) ?? 0) + 1;
        seen.set(base, idx);
        '$base~$idx';
      };
      prefixOf.set(b, prefix);
      if (b.id != null) aliases.set(b.id, prefix);
      for (field in b.fields) {
        bindings.set('$prefix.${field.name}', field.expression);
      }
    }

    final eval = new Evaluator(Units.metricMm(), bindings, aliases);

    // Collect feature nodes and 2D profile definitions.
    final profileLookup = new Map<String, LoweredProfile>();
    final solidNodes:Array<{node:Block, prefix:String}> = [];
    final nodeByRef = new Map<String, {node:Block, prefix:String}>();

    function collectBlock(node:Block):Void {
      final prefix = prefixOf.get(node) ?? HxonPath.blockPath(node);
      if (!resolveBool(eval, '$prefix.active', true)) return;

      switch node.kind {
        case "sketch":
          final prof = lowerSketchBlock(eval, prefix);
          if (prof != null) {
            profileLookup.set(prefix, prof);
            if (node.id != null) profileLookup.set(node.id, prof);
          }
        case "profile":
          final prof = lowerProfileBlock(eval, node, prefix, prefixOf);
          if (prof != null) {
            profileLookup.set(prefix, prof);
            if (node.id != null) profileLookup.set(node.id, prof);
          }
        case "block", "cylinder", "extrude", "revolve", "hole", "boolean", "linearPattern", "circularPattern":
          final rec = {node: node, prefix: prefix};
          solidNodes.push(rec);
          nodeByRef.set(prefix, rec);
          if (node.id != null) nodeByRef.set(node.id, rec);
        default:
      }
    }

    for (child in root.children) {
      if (child.kind == "body") {
        final bPrefix = prefixOf.get(child) ?? HxonPath.blockPath(child);
        if (!resolveBool(eval, '$bPrefix.active', true)) continue;
        for (sub in child.children) collectBlock(sub);
      } else {
        collectBlock(child);
      }
    }

    if (solidNodes.length == 0) return null;

    final loweredFeatures:Array<BlueprintFeature> = [];
    final idByPrefix = new Map<String, String>();
    final idByRef = new Map<String, String>();
    final boxMetaById = new Map<String, BoxTrackMeta>();
    final visiting = new Map<String, Bool>();

    var lowerNode:({node: Block, prefix: String}) -> Null<String> = _ -> null;

    function resolveRef(key:Null<String>):Null<String> {
      if (key == null) return null;
      final existing = idByRef.get(key);
      if (existing != null) return existing;
      final targetRec = nodeByRef.get(key);
      if (targetRec == null) return null;
      return lowerNode(targetRec);
    }

    lowerNode = function(rec:{node:Block, prefix:String}):Null<String> {
      final existing = idByPrefix.get(rec.prefix);
      if (existing != null) return existing;
      if (visiting.exists(rec.prefix)) return null;
      visiting.set(rec.prefix, true);

      final node = rec.node;
      final prefix = rec.prefix;
      final featId = node.id ?? prefix;
      var ok = false;

      switch node.kind {
        case "block":
          final sx = resolveNum(eval, '$prefix.x', 0.0);
          final sy = resolveNum(eval, '$prefix.y', 0.0);
          final sz = resolveNum(eval, '$prefix.z', 0.0);
          if (sx > 0.0 && sy > 0.0 && sz > 0.0) {
            final align = resolveStringList(eval, '$prefix.align') ?? ["centre", "centre", "min"];
            final a0 = align.length == 3 ? align[0] : "centre";
            final a1 = align.length == 3 ? align[1] : "centre";
            final a2 = align.length == 3 ? align[2] : "min";
            final x0 = alignStart(sx, a0);
            final y0 = alignStart(sy, a1);
            final z0 = alignStart(sz, a2);
            final ox = resolveNum(eval, '$prefix.x0', resolveNum(eval, '$prefix.ox', 0.0));
            final oy = resolveNum(eval, '$prefix.y0', resolveNum(eval, '$prefix.oy', 0.0));
            final oz = resolveNum(eval, '$prefix.z0', resolveNum(eval, '$prefix.oz', 0.0));
            loweredFeatures.push(new BlueprintFeature(featId, "box", [
              "x" => Number(sx, "length"),
              "y" => Number(sy, "length"),
              "z" => Number(sz, "length"),
              "ox" => Number(ox, "length"),
              "oy" => Number(oy, "length"),
              "oz" => Number(oz, "length"),
              "align" => List([Text(a0), Text(a1), Text(a2)])
            ]));
            boxMetaById.set(featId, {
              xmin: x0 + ox,
              xmax: x0 + ox + sx,
              ymin: y0 + oy,
              ymax: y0 + oy + sy,
              zmin: z0 + oz,
              zmax: z0 + oz + sz,
              faceHoles: new Map()
            });
            ok = true;
          }

        case "cylinder":
          final radius = eval.hasBinding('$prefix.radius')
            ? resolveNum(eval, '$prefix.radius', 0.0)
            : resolveNum(eval, '$prefix.diameter', 0.0) * 0.5;
          var fromVal = resolveNum(eval, '$prefix.from', 0.0);
          var toVal = eval.hasBinding('$prefix.to')
            ? resolveNum(eval, '$prefix.to', 0.0)
            : fromVal + resolveNum(eval, '$prefix.length', 0.0);
          if (toVal < fromVal) {
            final tmp = fromVal;
            fromVal = toVal;
            toVal = tmp;
          }
          if (radius > 0.0 && toVal - fromVal > 1e-9) {
            final ox = resolveNum(eval, '$prefix.origin_x', resolveNum(eval, '$prefix.ox',
              resolveNum(eval, '$prefix.x', 0.0)));
            final oy = resolveNum(eval, '$prefix.origin_y', resolveNum(eval, '$prefix.oy',
              resolveNum(eval, '$prefix.y', 0.0)));
            final oz = resolveNum(eval, '$prefix.origin_z', resolveNum(eval, '$prefix.oz',
              resolveNum(eval, '$prefix.z', 0.0)));
            final axis = resolveVec3(eval, '$prefix.axis', {x: 0.0, y: 0.0, z: 1.0});
            loweredFeatures.push(new BlueprintFeature(featId, "cylinder", [
              "radius" => Number(radius, "length"),
              "from" => Number(fromVal, "length"),
              "to" => Number(toVal, "length"),
              "origin_x" => Number(ox, "length"),
              "origin_y" => Number(oy, "length"),
              "origin_z" => Number(oz, "length"),
              "axis" => List([Number(axis.x, ""), Number(axis.y, ""), Number(axis.z, "")])
            ]));
            ok = true;
          }

        case "extrude":
          final srcField = node.field("source");
          final srcKey = srcField != null ? extractRefId(srcField.expression) : null;
          final prof = srcKey != null ? profileLookup.get(srcKey) : null;
          final amount = resolveNum(eval, '$prefix.amount', 0.0);
          if (prof != null && Math.isFinite(amount) && Math.abs(amount) > 1e-9) {
            final plane = prof.plane;
            final reversed = resolveBool(eval, '$prefix.reversed', false);
            final symmetric = resolveBool(eval, '$prefix.symmetric', false);
            final rawDir = resolveVec3(eval, '$prefix.direction', plane.normal);
            final sign = (reversed ? -1.0 : 1.0) * (amount < 0.0 ? -1.0 : 1.0);
            final absAmt = Math.abs(amount);
            final extrudeDir = scale3(rawDir, sign);
            final snapped = snapCardinal(rawDir);
            if (prof.isRectangle && snapped != null && Math.abs(dot3(rawDir, plane.normal)) >= 1.0 - 1e-6) {
              final w = prof.width;
              final h = prof.height;
              final snappedExt = scale3(snapped, sign);
              final halfSpan = add3(scale3(plane.xDir, w * 0.5), scale3(plane.yDir, h * 0.5));
              final hx = Math.abs(halfSpan.x);
              final hy = Math.abs(halfSpan.y);
              final hz = Math.abs(halfSpan.z);
              final startV = symmetric ? scale3(snappedExt, -absAmt * 0.5) : {x: 0.0, y: 0.0, z: 0.0};
              final endV = symmetric ? scale3(snappedExt, absAmt * 0.5) : scale3(snappedExt, absAmt);
              final xmin = plane.origin.x - hx + Math.min(startV.x, endV.x);
              final xmax = plane.origin.x + hx + Math.max(startV.x, endV.x);
              final ymin = plane.origin.y - hy + Math.min(startV.y, endV.y);
              final ymax = plane.origin.y + hy + Math.max(startV.y, endV.y);
              final zmin = plane.origin.z - hz + Math.min(startV.z, endV.z);
              final zmax = plane.origin.z + hz + Math.max(startV.z, endV.z);
              loweredFeatures.push(new BlueprintFeature(featId, "box", [
                "x" => Number(xmax - xmin, "length"),
                "y" => Number(ymax - ymin, "length"),
                "z" => Number(zmax - zmin, "length"),
                "ox" => Number(xmin, "length"),
                "oy" => Number(ymin, "length"),
                "oz" => Number(zmin, "length"),
                "align" => List([Text("min"), Text("min"), Text("min")])
              ]));
              boxMetaById.set(featId, {
                xmin: xmin,
                xmax: xmax,
                ymin: ymin,
                ymax: ymax,
                zmin: zmin,
                zmax: zmax,
                faceHoles: new Map()
              });
              ok = true;
            } else if (prof.isCircle) {
              final radius = prof.width;
              final fVal = symmetric ? -absAmt * 0.5 : 0.0;
              final tVal = symmetric ? absAmt * 0.5 : absAmt;
              loweredFeatures.push(new BlueprintFeature(featId, "cylinder", [
                "radius" => Number(radius, "length"),
                "from" => Number(fVal, "length"),
                "to" => Number(tVal, "length"),
                "origin_x" => Number(plane.origin.x, "length"),
                "origin_y" => Number(plane.origin.y, "length"),
                "origin_z" => Number(plane.origin.z, "length"),
                "axis" => List([Number(extrudeDir.x, ""), Number(extrudeDir.y, ""), Number(extrudeDir.z, "")])
              ]));
              ok = true;
            } else if (prof.shapeKind == "rounded_rect" || prof.shapeKind == "slot") {
              final signedNormalDir = dot3(extrudeDir, plane.normal) >= 0.0 ? 1.0 : -1.0;
              final origin = symmetric
                ? add3(plane.origin, scale3(plane.normal, -absAmt * 0.5))
                : plane.origin;
              final heightVal = symmetric ? absAmt : absAmt * signedNormalDir;
              final featFields:Map<String, Value> = [
                "height" => Number(heightVal, "length"),
                "x" => Number(origin.x, "length"),
                "y" => Number(origin.y, "length"),
                "z" => Number(origin.z, "length"),
                "xAxis" => List([Number(plane.xDir.x, ""), Number(plane.xDir.y, ""), Number(plane.xDir.z, "")]),
                "axis" => List([Number(plane.normal.x, ""), Number(plane.normal.y, ""), Number(plane.normal.z, "")])
              ];
              if (prof.shapeKind == "rounded_rect") {
                featFields.set("profile", Record([
                  "shape" => Text("rounded_rect"),
                  "width" => Number(prof.width, "length"),
                  "height" => Number(prof.height, "length"),
                  "radius" => Number(prof.radius, "length")
                ]));
              } else {
                featFields.set("shape", Text("slot"));
                featFields.set("length", Number(prof.width, "length"));
                featFields.set("width", Number(prof.height, "length"));
              }
              loweredFeatures.push(new BlueprintFeature(featId, "extrude", featFields));
              ok = true;
            } else if (prof.outer.length >= 3) {
              final signedNormalDir = dot3(extrudeDir, plane.normal) >= 0.0 ? 1.0 : -1.0;
              final origin = symmetric
                ? add3(plane.origin, scale3(plane.normal, -absAmt * 0.5))
                : plane.origin;
              final heightVal = symmetric ? absAmt : absAmt * signedNormalDir;
              final featFields:Map<String, Value> = [
                "points" => encodePt2List(prof.outer),
                "height" => Number(heightVal, "length"),
                "x" => Number(origin.x, "length"),
                "y" => Number(origin.y, "length"),
                "z" => Number(origin.z, "length"),
                "xAxis" => List([Number(plane.xDir.x, ""), Number(plane.xDir.y, ""), Number(plane.xDir.z, "")]),
                "axis" => List([Number(plane.normal.x, ""), Number(plane.normal.y, ""), Number(plane.normal.z, "")])
              ];
              if (prof.holes.length > 0) {
                featFields.set("holes", List([for (hl in prof.holes) encodePt2List(hl)]));
              }
              loweredFeatures.push(new BlueprintFeature(featId, "extrude", featFields));
              ok = true;
            }
          }

        case "revolve":
          final srcField = node.field("source");
          final srcKey = srcField != null ? extractRefId(srcField.expression) : null;
          final prof = srcKey != null ? profileLookup.get(srcKey) : null;
          final profOuter:Array<Pt2> = if (prof == null) {
            [];
          } else if (prof.outer.length >= 3) {
            prof.outer;
          } else if (prof.shapeKind == "rounded_rect") {
            tessellateRoundedRect(prof.width, prof.height, prof.radius);
          } else if (prof.shapeKind == "slot") {
            tessellateSlot(prof.width, prof.height);
          } else if (prof.shapeKind == "circle") {
            tessellateCircle(prof.width);
          } else {
            [];
          };
          if (prof != null && profOuter.length >= 3) {
            var axisDir = resolveVec3(eval, '$prefix.axis', {x: 0.0, y: 0.0, z: 1.0});
            var angleDeg = resolveAngleDeg(eval, '$prefix.angle', 360.0);
            if (angleDeg < 0.0) {
              axisDir = scale3(axisDir, -1.0);
              angleDeg = -angleDeg;
            }
            if (angleDeg > 360.0) angleDeg = 360.0;
            final axOrigin = {
              x: resolveNum(eval, '$prefix.origin_x', 0.0),
              y: resolveNum(eval, '$prefix.origin_y', 0.0),
              z: resolveNum(eval, '$prefix.origin_z', 0.0)
            };
            final plane = prof.plane;
            if (angleDeg > 1e-6 && Math.abs(dot3(axisDir, plane.normal)) <= 1e-6) {
              var radialDir = norm3(cross3(plane.normal, axisDir));
              var allNonNeg = true;
              var allNonPos = true;
              final rawOuter:Array<Pt2> = [];
              for (pt in profOuter) {
                final world = add3(add3(plane.origin, scale3(plane.xDir, pt.x)), scale3(plane.yDir, pt.y));
                final rel = sub3(world, axOrigin);
                final r = dot3(rel, radialDir);
                final z = dot3(rel, axisDir);
                if (r < -1e-9) allNonNeg = false;
                if (r > 1e-9) allNonPos = false;
                rawOuter.push({x: r, y: z});
              }
              if (allNonNeg || allNonPos) {
                final flip = !allNonNeg && allNonPos;
                if (flip) radialDir = scale3(radialDir, -1.0);
                final rzOuter:Array<Pt2> = [];
                for (pt in rawOuter) {
                  final r = flip ? -pt.x : pt.x;
                  rzOuter.push({x: r < 0.0 ? 0.0 : r, y: pt.y});
                }
                loweredFeatures.push(new BlueprintFeature(featId, "revolve", [
                  "points" => encodePt2List(rzOuter),
                  "angle" => Number(angleDeg, ""),
                  "x" => Number(axOrigin.x, "length"),
                  "y" => Number(axOrigin.y, "length"),
                  "z" => Number(axOrigin.z, "length"),
                  "axis" => List([Number(axisDir.x, ""), Number(axisDir.y, ""), Number(axisDir.z, "")]),
                  "xAxis" => List([Number(radialDir.x, ""), Number(radialDir.y, ""), Number(radialDir.z, "")])
                ]));
                ok = true;
              }
            }
          }

        case "hole":
          final targetField = node.field("target");
          final targetKey = targetField != null ? extractRefId(targetField.expression) : null;
          final targetId = resolveRef(targetKey);
          final targetBox = targetId != null ? boxMetaById.get(targetId) : null;
          final doCut = resolveBool(eval, '$prefix.cut', true);
          if (targetId != null && targetBox != null && doCut) {
            final style = resolveText(eval, '$prefix.style', "plain").toLowerCase();
            final mode = resolveText(eval, '$prefix.mode', "through-all").toLowerCase();
            final facePos = resolveText(eval, '$prefix.face_position', "max").toLowerCase();
            final rawAxis = resolveVec3(eval, '$prefix.face_axis', {x: 0.0, y: 0.0, z: 1.0});
            final snappedAxis = snapCardinal(rawAxis) ?? rawAxis;
            final normal = facePos == "min" ? scale3(snappedAxis, -1.0) : snappedAxis;
            final oppNormal = scale3(normal, -1.0);
            final faceKey = cardinalKey(normal);
            final oppFaceKey = cardinalKey(oppNormal);

            final cx = (targetBox.xmin + targetBox.xmax) * 0.5;
            final cy = (targetBox.ymin + targetBox.ymax) * 0.5;
            final cz = (targetBox.zmin + targetBox.zmax) * 0.5;
            final hx = (targetBox.xmax - targetBox.xmin) * 0.5;
            final hy = (targetBox.ymax - targetBox.ymin) * 0.5;
            final hz = (targetBox.zmax - targetBox.zmin) * 0.5;

            final xDir = holeXDir(normal);
            final yDir = cross3(normal, xDir);
            final faceCenter = {x: cx + normal.x * hx, y: cy + normal.y * hy, z: cz + normal.z * hz};
            final halfU = Math.abs(xDir.x) * hx + Math.abs(xDir.y) * hy + Math.abs(xDir.z) * hz;
            final halfV = Math.abs(yDir.x) * hx + Math.abs(yDir.y) * hy + Math.abs(yDir.z) * hz;
            final span = 2.0 * (Math.abs(normal.x) * hx + Math.abs(normal.y) * hy + Math.abs(normal.z) * hz);

            final isCounterbore = style == "counterbore";
            final diameter = resolveNum(eval, '$prefix.diameter', 0.0);
            final hr = diameter * 0.5;
            final depth = resolveNum(eval, '$prefix.depth', span);
            final recessDia = isCounterbore ? resolveNum(eval, '$prefix.recess_diameter', 0.0) : 0.0;
            final recessDepth = isCounterbore ? resolveNum(eval, '$prefix.recess_depth', 0.0) : 0.0;
            final rr = recessDia * 0.5;
            final hxOff = resolveNum(eval, '$prefix.x', 0.0);
            final hyOff = resolveNum(eval, '$prefix.y', 0.0);

            if (hr > 0.0 && span > 1e-6) {
              // Exact area-weighted centroid of trimmed planar face (matches FeatureGraphLowerer).
              final existingHoles = targetBox.faceHoles.get(faceKey) ?? [];
              final faceArea = 4.0 * halfU * halfV;
              var removedArea = 0.0;
              var sumAu = 0.0;
              var sumAv = 0.0;
              for (h in existingHoles) {
                final a = Math.PI * h.r * h.r;
                removedArea += a;
                sumAu += a * h.u;
                sumAv += a * h.v;
              }
              final remArea = faceArea - removedArea;
              final centroidU = remArea > 1e-6 ? -sumAu / remArea : 0.0;
              final centroidV = remArea > 1e-6 ? -sumAv / remArea : 0.0;
              final hu = centroidU + hxOff;
              final hv = centroidV + hyOff;
              final entryRadius = isCounterbore && rr > hr ? rr : hr;

              final margin = Math.max(0.01, span * 1e-4);
              final boreLength = mode == "blind" ? depth + margin : span + 2.0 * margin;
              final localOrigin = add3(add3(faceCenter, scale3(xDir, hu)), add3(scale3(yDir, hv),
                scale3(normal, margin)));

              if (isCounterbore && rr > hr && recessDepth > 0.0) {
                final boreId = featId + "$bore";
                loweredFeatures.push(new BlueprintFeature(boreId, "hole", [
                  "target" => Text(targetId),
                  "radius" => Number(hr, "length"),
                  "ox" => Number(localOrigin.x, "length"),
                  "oy" => Number(localOrigin.y, "length"),
                  "oz" => Number(localOrigin.z, "length"),
                  "axis" => List([Number(oppNormal.x, ""), Number(oppNormal.y, ""), Number(oppNormal.z, "")]),
                  "from" => Number(0.0, "length"),
                  "to" => Number(boreLength, "length")
                ]));
                loweredFeatures.push(new BlueprintFeature(featId, "hole", [
                  "target" => Text(boreId),
                  "radius" => Number(rr, "length"),
                  "ox" => Number(localOrigin.x, "length"),
                  "oy" => Number(localOrigin.y, "length"),
                  "oz" => Number(localOrigin.z, "length"),
                  "axis" => List([Number(oppNormal.x, ""), Number(oppNormal.y, ""), Number(oppNormal.z, "")]),
                  "from" => Number(0.0, "length"),
                  "to" => Number(recessDepth + margin, "length")
                ]));
              } else {
                loweredFeatures.push(new BlueprintFeature(featId, "hole", [
                  "target" => Text(targetId),
                  "radius" => Number(hr, "length"),
                  "ox" => Number(localOrigin.x, "length"),
                  "oy" => Number(localOrigin.y, "length"),
                  "oz" => Number(localOrigin.z, "length"),
                  "axis" => List([Number(oppNormal.x, ""), Number(oppNormal.y, ""), Number(oppNormal.z, "")]),
                  "from" => Number(0.0, "length"),
                  "to" => Number(boreLength, "length")
                ]));
              }

              final nextMeta = cloneBoxMeta(targetBox);
              final nextFaceList = nextMeta.faceHoles.get(faceKey) ?? [];
              nextFaceList.push({u: hu, v: hv, r: entryRadius});
              nextMeta.faceHoles.set(faceKey, nextFaceList);
              if (mode == "through-all") {
                final oppCenter = {x: cx + oppNormal.x * hx, y: cy + oppNormal.y * hy, z: cz + oppNormal.z * hz};
                final oppXDir = holeXDir(oppNormal);
                final oppYDir = cross3(oppNormal, oppXDir);
                final rel = sub3(add3(faceCenter, add3(scale3(xDir, hu), scale3(yDir, hv))), oppCenter);
                final oppList = nextMeta.faceHoles.get(oppFaceKey) ?? [];
                oppList.push({u: dot3(rel, oppXDir), v: dot3(rel, oppYDir), r: hr});
                nextMeta.faceHoles.set(oppFaceKey, oppList);
              }
              boxMetaById.set(featId, nextMeta);
              ok = true;
            }
          }

        case "linearPattern":
          final srcField = node.field("source");
          final sourceId = resolveRef(srcField != null ? extractRefId(srcField.expression) : null);
          final rawCount = resolveNum(eval, '$prefix.count', 0.0);
          final spacing = resolveNum(eval, '$prefix.spacing', 0.0);
          final dir = resolveVec3(eval, '$prefix.direction', {x: 1.0, y: 0.0, z: 0.0});
          final centered = resolveBool(eval, '$prefix.centered', true);
          if (sourceId != null && Math.isFinite(rawCount) && Math.floor(rawCount) == rawCount && rawCount >= 1.0
            && rawCount <= MAX_PATTERN_INSTANCES && Math.isFinite(spacing)) {
            final step = scale3(dir, spacing);
            loweredFeatures.push(new BlueprintFeature(featId, "linear_pattern", [
              "source" => Text(sourceId),
              "count" => Number(rawCount, ""),
              "step" => List([Number(step.x, "length"), Number(step.y, "length"), Number(step.z, "length")]),
              "centered" => Boolean(centered)
            ]));
            ok = true;
          }

        case "circularPattern":
          final srcField = node.field("source");
          final sourceId = resolveRef(srcField != null ? extractRefId(srcField.expression) : null);
          final rawCount = resolveNum(eval, '$prefix.count', 0.0);
          final radius = resolveNum(eval, '$prefix.radius', 0.0);
          var spanDeg = resolveAngleDeg(eval, '$prefix.span', 360.0);
          var startDeg = resolveAngleDeg(eval, '$prefix.start', 0.0);
          var axis = resolveVec3(eval, '$prefix.axis', {x: 0.0, y: 0.0, z: 1.0});
          final rawRadial = eval.hasBinding('$prefix.radial')
            ? resolveVec3(eval, '$prefix.radial', {x: 1.0, y: 0.0, z: 0.0})
            : (Math.abs(axis.x) > 0.999 ? {x: 0.0, y: 1.0, z: 0.0} : {x: 1.0, y: 0.0, z: 0.0});
          final projRadial = sub3(rawRadial, scale3(axis, dot3(rawRadial, axis)));
          final projLen = Math.sqrt(dot3(projRadial, projRadial));
          final orient = resolveBool(eval, '$prefix.orient', true);
          if (sourceId != null && Math.isFinite(rawCount) && Math.floor(rawCount) == rawCount && rawCount >= 1.0
            && rawCount <= MAX_PATTERN_INSTANCES && Math.isFinite(radius) && radius >= 0.0
            && Math.isFinite(spanDeg) && Math.isFinite(startDeg) && Math.abs(spanDeg) > 1e-6
            && Math.abs(spanDeg) <= 360.0 + 1e-6 && projLen > 1e-9) {
            final radial = scale3(projRadial, 1.0 / projLen);
            if (spanDeg < 0.0) {
              axis = scale3(axis, -1.0);
              spanDeg = -spanDeg;
              startDeg = -startDeg;
            }
            if (spanDeg > 360.0) spanDeg = 360.0;
            loweredFeatures.push(new BlueprintFeature(featId, "circular_pattern", [
              "source" => Text(sourceId),
              "count" => Number(rawCount, ""),
              "angle" => Number(spanDeg, ""),
              "startAngle" => Number(startDeg, ""),
              "radius" => Number(radius, "length"),
              "axis" => List([Number(axis.x, ""), Number(axis.y, ""), Number(axis.z, "")]),
              "radial" => List([Number(radial.x, ""), Number(radial.y, ""), Number(radial.z, "")]),
              "orient" => Boolean(orient)
            ]));
            ok = true;
          }

        case "boolean":
          final opKind = resolveText(eval, '$prefix.operation', "fuse").toLowerCase();
          final firstField = node.field("first");
          final secondField = node.field("second");
          final firstId = resolveRef(firstField != null ? extractRefId(firstField.expression) : null);
          final secondId = resolveRef(secondField != null ? extractRefId(secondField.expression) : null);
          if (firstId != null && secondId != null
            && (opKind == "fuse" || opKind == "cut" || opKind == "common")) {
            loweredFeatures.push(new BlueprintFeature(featId, opKind, [
              "first" => Text(firstId),
              "second" => Text(secondId)
            ]));
            ok = true;
          }

        default:
      }

      visiting.remove(rec.prefix);
      if (!ok) return null;
      idByPrefix.set(prefix, featId);
      if (node.id != null) idByRef.set(node.id, featId);
      return featId;
    };

    for (rec in solidNodes) {
      lowerNode(rec);
    }

    if (loweredFeatures.length == 0) return null;

    var explicitOutputId:Null<String> = null;
    final outputField = root.field("output");
    if (outputField != null) {
      final refId = extractRefId(outputField.expression);
      if (refId != null) explicitOutputId = idByRef.get(refId);
    }

    return encodeFeatures(loweredFeatures, explicitOutputId);
  }

  /** Encode a fallback box centered at `(cx, cy, cz)` with extents `(sx, sy, sz)`. */
  public static function encodeFallbackBox(sx:Float, sy:Float, sz:Float, cx:Float, cy:Float,
      cz:Float):EncodedFeatureProgram {
    final op = makeOp(OP_BOX, NO_INPUT, NO_INPUT, cx - sx * 0.5, cy - sy * 0.5, cz - sz * 0.5, sx, sy, sz, 0.0, 0.0,
      0.0, 0.0, 0.0, 0.0, 0.0, 0, 0);
    return new EncodedFeatureProgram([op], [], [], -1);
  }

  /** Serialize an `EncodedFeatureProgram` into compact JSON fields for `previewScene.parts`. */
  public static function programJsonFields(program:EncodedFeatureProgram):Array<JsonField> {
    final opsJson:Array<JsonValue> = [];
    for (op in program.ops) {
      opsJson.push(Object(JsonObject.of([
        new JsonField("opcode", Integer(Int64.ofInt(op.opcode))),
        new JsonField("flags", Integer(Int64.ofInt(op.flags))),
        new JsonField("target", Integer(Int64.ofInt(op.target))),
        new JsonField("tool", Integer(Int64.ofInt(op.tool))),
        new JsonField("a", List([num(op.ax), num(op.ay), num(op.az)])),
        new JsonField("b", List([num(op.bx), num(op.by), num(op.bz)])),
        new JsonField("c", List([num(op.cx), num(op.cy), num(op.cz)])),
        new JsonField("p0", num(op.p0)),
        new JsonField("p1", num(op.p1)),
        new JsonField("p2", num(op.p2)),
        new JsonField("p3", num(op.p3)),
        new JsonField("profileLoopOffset", Integer(Int64.ofInt(op.profileLoopOffset))),
        new JsonField("profileLoopCount", Integer(Int64.ofInt(op.profileLoopCount)))
      ])));
    }
    return [
      new JsonField("outputOpIndex", Integer(Int64.ofInt(program.outputOpIndex))),
      new JsonField("ops", List(opsJson)),
      new JsonField("profileXy", List([for (v in program.profileXy) num(v)])),
      new JsonField("profileLoopCounts", List([for (c in program.profileLoopCounts) Integer(Int64.ofInt(c))]))
    ];
  }

  static function packBoxOp(fields:Map<String, Value>):Null<EncodedFeatureOp> {
    final sx = readOptionalNum(fields, ["x", "width"]);
    final sy = readOptionalNum(fields, ["y", "depth"]);
    final sz = readOptionalNum(fields, ["z", "height", "length"]);
    if (sx == null || sy == null || sz == null || !(sx > 0.0 && sy > 0.0 && sz > 0.0)) return null;
    final align = readStrList(fields, ["align"]) ?? ["centre", "centre", "min"];
    final a0 = align.length == 3 ? align[0] : "centre";
    final a1 = align.length == 3 ? align[1] : "centre";
    final a2 = align.length == 3 ? align[2] : "min";
    final startX = alignStart(sx, a0);
    final startY = alignStart(sy, a1);
    final startZ = alignStart(sz, a2);
    final ox = readNum(fields, ["ox", "origin_x", "cx"], 0.0);
    final oy = readNum(fields, ["oy", "origin_y", "cy"], 0.0);
    final oz = readNum(fields, ["oz", "origin_z", "cz", "zMin"], 0.0);
    return makeOp(OP_BOX, NO_INPUT, NO_INPUT, startX + ox, startY + oy, startZ + oz, sx, sy, sz, 0.0, 0.0, 0.0, 0.0,
      0.0, 0.0, 0.0, 0, 0);
  }

  static function packCylinderOp(fields:Map<String, Value>):Null<EncodedFeatureOp> {
    final rOpt = readOptionalNum(fields, ["radius"]);
    final dOpt = readOptionalNum(fields, ["diameter"]);
    final radius = rOpt != null ? rOpt : (dOpt != null ? dOpt * 0.5 : 0.0);
    if (!(radius > 0.0)) return null;
    var fromVal = readNum(fields, ["from", "zMin"], 0.0);
    final toOpt = readOptionalNum(fields, ["to"]);
    final hOpt = readOptionalNum(fields, ["height", "length"]);
    var toVal = toOpt != null ? toOpt : (hOpt != null ? fromVal + hOpt : fromVal);
    if (toVal < fromVal) {
      final tmp = fromVal;
      fromVal = toVal;
      toVal = tmp;
    }
    if (!(toVal - fromVal > 1e-9)) return null;
    final ox = readNum(fields, ["x", "ox", "origin_x"], 0.0);
    final oy = readNum(fields, ["y", "oy", "origin_y"], 0.0);
    final oz = readNum(fields, ["z", "oz", "origin_z"], 0.0);
    final axis = readVec3(fields, ["axis"], {x: 0.0, y: 0.0, z: 1.0});
    return makeOp(OP_CYLINDER, NO_INPUT, NO_INPUT, ox, oy, oz, axis.x, axis.y, axis.z, 0.0, 0.0, 0.0, fromVal, toVal,
      radius, 0.0, 0, 0);
  }

  static function lowerSketchBlock(eval:Evaluator, prefix:String):Null<LoweredProfile> {
    final profile = resolveText(eval, '$prefix.profile', "rectangle").toLowerCase();
    final planeName = resolveText(eval, '$prefix.plane', "XY").toUpperCase();
    final x = resolveNum(eval, '$prefix.x', 0.0);
    final y = resolveNum(eval, '$prefix.y', 0.0);
    final z = resolveNum(eval, '$prefix.z', 0.0);
    final plane = makePlane(planeName, x, y, z);
    if (plane == null) return null;
    switch profile {
      case "rectangle":
        final w = resolveNum(eval, '$prefix.width', 0.0);
        final h = resolveNum(eval, '$prefix.height', 0.0);
        if (!(w > 0.0 && h > 0.0)) return null;
        final hw = w * 0.5;
        final hh = h * 0.5;
        return {
          plane: plane,
          shapeKind: "rectangle",
          isRectangle: true,
          isCircle: false,
          width: w,
          height: h,
          radius: 0.0,
          outer: [
            {x: -hw, y: -hh},
            {x: hw, y: -hh},
            {x: hw, y: hh},
            {x: -hw, y: hh}
          ],
          holes: []
        };
      case "circle":
        final r = resolveNum(eval, '$prefix.width', 0.0);
        if (!(r > 0.0)) return null;
        return {
          plane: plane,
          shapeKind: "circle",
          isRectangle: false,
          isCircle: true,
          width: r,
          height: r,
          radius: r,
          outer: [],
          holes: []
        };
      case "rounded-rectangle", "rounded_rect", "rounded_rectangle":
        final w = resolveNum(eval, '$prefix.width', 0.0);
        final h = resolveNum(eval, '$prefix.height', 0.0);
        final r = resolveNum(eval, '$prefix.radius', 0.0);
        if (!(w > 0.0 && h > 0.0 && r > 0.0 && r * 2.0 < Math.min(w, h))) return null;
        return {
          plane: plane,
          shapeKind: "rounded_rect",
          isRectangle: false,
          isCircle: false,
          width: w,
          height: h,
          radius: r,
          outer: [],
          holes: []
        };
      case "slot":
        final w = resolveNum(eval, '$prefix.width', 0.0);
        final h = resolveNum(eval, '$prefix.height', 0.0);
        if (!(w > 0.0 && h > 0.0 && w >= h)) return null;
        if (Math.abs(w - h) <= 1e-9) {
          final r = h * 0.5;
          return {
            plane: plane,
            shapeKind: "circle",
            isRectangle: false,
            isCircle: true,
            width: r,
            height: r,
            radius: r,
            outer: [],
            holes: []
          };
        }
        return {
          plane: plane,
          shapeKind: "slot",
          isRectangle: false,
          isCircle: false,
          width: w,
          height: h,
          radius: 0.0,
          outer: [],
          holes: []
        };
      default:
        return null;
    }
  }

  static function lowerProfileBlock(eval:Evaluator, node:Block, prefix:String,
      prefixOf:Map<Block, String>):Null<LoweredProfile> {
    final planeName = resolveText(eval, '$prefix.plane', "XY").toUpperCase();
    final x = resolveNum(eval, '$prefix.x', 0.0);
    final y = resolveNum(eval, '$prefix.y', 0.0);
    final z = resolveNum(eval, '$prefix.z', 0.0);
    final plane = makePlane(planeName, x, y, z);
    if (plane == null) return null;
    final outer:Array<Pt2> = [];
    for (ch in node.children) {
      if (ch.kind != "vertex") continue;
      final vp = prefixOf.get(ch) ?? HxonPath.blockPath(ch);
      final u = resolveNum(eval, '$vp.u', 0.0);
      final v = resolveNum(eval, '$vp.v', 0.0);
      outer.push({x: u, y: v});
    }
    if (outer.length < 3) return null;
    return {
      plane: plane,
      shapeKind: "",
      isRectangle: false,
      isCircle: false,
      width: 0.0,
      height: 0.0,
      radius: 0.0,
      outer: outer,
      holes: []
    };
  }

  static function makePlane(name:String, x:Float, y:Float, z:Float):Null<LocalPlane> {
    final o:Vec3 = {x: x, y: y, z: z};
    return switch name {
      case "XY": {
        origin: o,
        xDir: {x: 1.0, y: 0.0, z: 0.0},
        yDir: {x: 0.0, y: 1.0, z: 0.0},
        normal: {x: 0.0, y: 0.0, z: 1.0}
      };
      case "XZ": {
        origin: o,
        xDir: {x: 1.0, y: 0.0, z: 0.0},
        yDir: {x: 0.0, y: 0.0, z: 1.0},
        normal: {x: 0.0, y: -1.0, z: 0.0}
      };
      case "YZ": {
        origin: o,
        xDir: {x: 0.0, y: 1.0, z: 0.0},
        yDir: {x: 0.0, y: 0.0, z: 1.0},
        normal: {x: 1.0, y: 0.0, z: 0.0}
      };
      default: null;
    };
  }

  static function makeOp(opcode:Int, target:Int, tool:Int, ax:Float, ay:Float, az:Float, bx:Float, by:Float, bz:Float,
      cx:Float, cy:Float, cz:Float, p0:Float, p1:Float, p2:Float, p3:Float, profileLoopOffset:Int,
      profileLoopCount:Int, flags:Int = 0):EncodedFeatureOp {
    return new EncodedFeatureOp(opcode, flags, target, tool, ax, ay, az, bx, by, bz, cx, cy, cz, p0, p1, p2, p3,
      profileLoopOffset, profileLoopCount);
  }

  static function alignStart(size:Float, align:String):Float {
    return switch align {
      case "min": 0.0;
      case "max": -size;
      default: -size * 0.5;
    };
  }

  static function readOptionalNum(fields:Map<String, Value>, keys:Array<String>):Null<Float> {
    for (k in keys) {
      final raw = fields.get(k);
      if (raw == null) continue;
      if (raw is Number(n, _)) {
        if (Math.isFinite(n)) return n;
      }
    }
    return null;
  }

  static function readNum(fields:Map<String, Value>, keys:Array<String>, fallback:Float):Float {
    return readOptionalNum(fields, keys) ?? fallback;
  }

  static function readAngleDeg(fields:Map<String, Value>, keys:Array<String>, fallback:Float):Float {
    for (k in keys) {
      final raw = fields.get(k);
      if (raw == null) continue;
      if (raw is Number(n, dim)) {
        if (Math.isFinite(n)) {
          return dim == "angle" ? n * (180.0 / Math.PI) : n;
        }
      }
    }
    return fallback;
  }

  static function readStr(fields:Map<String, Value>, keys:Array<String>):Null<String> {
    for (k in keys) {
      final raw = fields.get(k);
      if (raw == null) continue;
      if (raw is Text(s)) return s;
    }
    return null;
  }

  static function readStrList(fields:Map<String, Value>, keys:Array<String>):Null<Array<String>> {
    for (k in keys) {
      final raw = fields.get(k);
      if (raw == null) continue;
      if (raw is List(items)) {
        final out:Array<String> = [];
        for (it in items) if (it is Text(s)) out.push(s);
        return out;
      }
    }
    return null;
  }

  static function readVec3(fields:Map<String, Value>, keys:Array<String>, fallback:Vec3):Vec3 {
    for (k in keys) {
      final raw = fields.get(k);
      if (raw == null) continue;
      if (raw is List(items)) {
        if (items.length == 3) {
          final vx = extractFloat(items[0], fallback.x);
          final vy = extractFloat(items[1], fallback.y);
          final vz = extractFloat(items[2], fallback.z);
          return norm3({x: vx, y: vy, z: vz});
        }
      }
    }
    return fallback;
  }

  static function readPt2List(val:Value, curveSegments:Int = DEFAULT_PROFILE_SEGMENTS):Null<Array<Pt2>> {
    if (val is List(items)) {
      final rawPts:Array<{x:Float, y:Float, bulge:Float}> = [];
      for (item in items) {
        if (item is List(pair)) {
          if (pair.length != 2 && pair.length != 3) return null;
          final px = extractFloat(pair[0], Math.NaN);
          final py = extractFloat(pair[1], Math.NaN);
          final bulge = pair.length == 3 ? extractFloat(pair[2], Math.NaN) : 0.0;
          if (!Math.isFinite(px) || !Math.isFinite(py) || !Math.isFinite(bulge)) return null;
          rawPts.push({x: px, y: py, bulge: bulge});
        } else {
          return null;
        }
      }
      if (rawPts.length >= 2) {
        final first = rawPts[0];
        final last = rawPts[rawPts.length - 1];
        final dx = last.x - first.x;
        final dy = last.y - first.y;
        if (dx * dx + dy * dy <= 1e-18) rawPts.pop();
      }
      if (rawPts.length < 2) return null;
      var hasBulge = false;
      for (pt in rawPts) {
        if (Math.abs(pt.bulge) > 1e-9) {
          hasBulge = true;
          break;
        }
      }
      final pts = hasBulge ? tessellateBulgeLoop(rawPts, curveSegments) : [for (pt in rawPts) {x: pt.x, y: pt.y}];
      return pts.length >= 3 ? pts : null;
    }
    return null;
  }

  /** Deterministic CCW tessellation for `[x, y, bulge]` polyline/arc loops (matches BlueprintCompiler). */
  public static function tessellateBulgeLoop(rawPts:Array<{x:Float, y:Float, bulge:Float}>,
      segs:Int = DEFAULT_PROFILE_SEGMENTS):Array<{
        x:Float,
        y:Float
      }> {
    final effectiveSegs = segs < 8 ? 8 : (segs > 512 ? 512 : segs);
    final out:Array<{x:Float, y:Float}> = [];
    final n = rawPts.length;
    for (i in 0...n) {
      final p0 = rawPts[i];
      final p1 = rawPts[(i + 1) % n];
      out.push({x: p0.x, y: p0.y});
      final b = p0.bulge;
      if (Math.abs(b) <= 1e-9) continue;
      final dx = p1.x - p0.x;
      final dy = p1.y - p0.y;
      final chord = Math.sqrt(dx * dx + dy * dy);
      if (chord <= 1e-12) continue;
      final sweep = 4.0 * Math.atan(b);
      final radius = chord * (1.0 + b * b) / (4.0 * Math.abs(b));
      final mx = (p0.x + p1.x) * 0.5;
      final my = (p0.y + p1.y) * 0.5;
      final nx = -dy / chord;
      final ny = dx / chord;
      final d = chord * (1.0 - b * b) / (4.0 * b);
      final cx = mx + nx * d;
      final cy = my + ny * d;
      final a0 = Math.atan2(p0.y - cy, p0.x - cx);
      var arcSteps = Math.ceil(Math.abs(sweep) / (2.0 * Math.PI) * effectiveSegs);
      if (arcSteps < 2) arcSteps = 2;
      if (arcSteps > 512) arcSteps = 512;
      for (k in 1...arcSteps) {
        final ang = a0 + sweep * (k / arcSteps);
        out.push({x: cx + radius * Math.cos(ang), y: cy + radius * Math.sin(ang)});
      }
    }
    return out;
  }

  /** Deterministic CCW rounded-rectangle loop hitting exact cardinal tangent points. */
  public static function tessellateRoundedRect(width:Float, height:Float, radius:Float,
      segs:Int = DEFAULT_PROFILE_SEGMENTS):Array<{
        x:Float,
        y:Float
      }> {
    final hx = width * 0.5;
    final hy = height * 0.5;
    var qSegs = Math.round(segs / 4.0);
    if (qSegs < 2) qSegs = 2;
    final corners = [
      {cx: hx - radius, cy: -hy + radius, a0: -Math.PI * 0.5},
      {cx: hx - radius, cy: hy - radius, a0: 0.0},
      {cx: -hx + radius, cy: hy - radius, a0: Math.PI * 0.5},
      {cx: -hx + radius, cy: -hy + radius, a0: Math.PI}
    ];
    final pts:Array<{x:Float, y:Float}> = [];
    for (corner in corners) {
      for (k in 0...(qSegs + 1)) {
        final ang = corner.a0 + (Math.PI * 0.5) * (k / qSegs);
        pts.push({x: corner.cx + radius * Math.cos(ang), y: corner.cy + radius * Math.sin(ang)});
      }
    }
    return pts;
  }

  /** Deterministic CCW horizontal slot (capsule) loop hitting exact ±length/2 and ±width/2 bounds. */
  public static function tessellateSlot(length:Float, width:Float,
      segs:Int = DEFAULT_PROFILE_SEGMENTS):Array<{
        x:Float,
        y:Float
      }> {
    final r = width * 0.5;
    final c = (length - width) * 0.5;
    var halfSegs = ((segs + 3) >> 2) * 2;
    if (halfSegs < 4) halfSegs = 4;
    final pts:Array<{x:Float, y:Float}> = [];
    for (k in 0...(halfSegs + 1)) {
      final ang = -Math.PI * 0.5 + Math.PI * (k / halfSegs);
      pts.push({x: c + r * Math.cos(ang), y: r * Math.sin(ang)});
    }
    for (k in 0...(halfSegs + 1)) {
      final ang = Math.PI * 0.5 + Math.PI * (k / halfSegs);
      pts.push({x: -c + r * Math.cos(ang), y: r * Math.sin(ang)});
    }
    return pts;
  }

  /** Deterministic CCW circle loop with vertex count divisible by 4 for exact cardinal bounds. */
  public static function tessellateCircle(radius:Float,
      segs:Int = DEFAULT_PROFILE_SEGMENTS):Array<{x:Float, y:Float}> {
    var n = ((segs + 3) >> 2) * 4;
    if (n < 8) n = 8;
    final pts:Array<{x:Float, y:Float}> = [];
    for (k in 0...n) {
      final ang = 2.0 * Math.PI * k / n;
      pts.push({x: radius * Math.cos(ang), y: radius * Math.sin(ang)});
    }
    return pts;
  }

  static function resolveCurveSegments(fields:Map<String, Value>, fallbackSegs:Int):Int {
    final raw = readOptionalNum(fields, ["segments", "circularSegments", "circular_segments"]);
    if (raw == null || !Math.isFinite(raw) || raw < 3.0 || raw > 4096.0) {
      return fallbackSegs > 0 ? fallbackSegs : DEFAULT_PROFILE_SEGMENTS;
    }
    return Math.round(raw);
  }

  static function readProfileLoop(fields:Map<String, Value>, allowXYOffset:Bool, defaultSegs:Int):Null<Array<Pt2>> {
    final segs = resolveCurveSegments(fields, defaultSegs);
    final ptsVal = fields.get("points");
    if (ptsVal != null) return readPt2List(ptsVal, segs);
    final shapeVal = readStr(fields, ["shape"]);
    if (shapeVal != null) return tessellateShape2D(shapeVal, fields, allowXYOffset, segs);
    final profVal = fields.get("profile");
    if (profVal != null) {
      return switch profVal {
        case Record(rec): readProfileLoop(rec, true, segs);
        case Text(shapeName): tessellateShape2D(shapeName, fields, allowXYOffset, segs);
        default: null;
      };
    }
    return null;
  }

  static function readHoleLoop(item:Value, defaultSegs:Int):Null<Array<Pt2>> {
    return switch item {
      case List(_): readPt2List(item, defaultSegs);
      case Record(rec): readProfileLoop(rec, true, defaultSegs);
      default: null;
    };
  }

  static function tessellateShape2D(shapeKind:String, fields:Map<String, Value>, allowXYOffset:Bool,
      segs:Int):Null<Array<Pt2>> {
    final effectiveSegs = segs < 8 ? 8 : (segs > 512 ? 512 : segs);
    final cx = allowXYOffset
      ? readNum(fields, ["cx", "x", "ox", "offset_x"], 0.0)
      : readNum(fields, ["cx", "offset_x", "offset_r"], 0.0);
    final cy = allowXYOffset
      ? readNum(fields, ["cy", "y", "oy", "offset_y"], 0.0)
      : readNum(fields, ["cy", "offset_y", "offset_z"], 0.0);
    if (!Math.isFinite(cx) || !Math.isFinite(cy)) return null;
    final rotKeys = allowXYOffset
      ? ["rotation", "rot", "angle", "shapeAngle", "shape_angle"]
      : ["rotation", "rot", "shapeAngle", "shape_angle"];
    final rotDeg = readAngleDeg(fields, rotKeys, 0.0);
    if (!Math.isFinite(rotDeg)) return null;

    final localPts:Null<Array<Pt2>> = switch shapeKind.trim().toLowerCase() {
      case "rect", "rectangle":
        final w = readOptionalNum(fields, ["width", "w"]);
        final h = readOptionalNum(fields, ["height", "h"]);
        if (w == null || h == null || !(w > 0.0 && h > 0.0)) return null;
        final hx = w * 0.5;
        final hy = h * 0.5;
        [{x: -hx, y: -hy}, {x: hx, y: -hy}, {x: hx, y: hy}, {x: -hx, y: hy}];

      case "rounded_rect", "rounded-rect", "rounded-rectangle", "rounded_rectangle":
        final w = readOptionalNum(fields, ["width", "w"]);
        final h = readOptionalNum(fields, ["height", "h"]);
        final r = readNum(fields, ["radius", "corner_radius", "cornerRadius", "r"], 0.0);
        if (w == null || h == null || !(w > 0.0 && h > 0.0) || !Math.isFinite(r) || r < 0.0) return null;
        if (r <= 1e-9) {
          final hx = w * 0.5;
          final hy = h * 0.5;
          [{x: -hx, y: -hy}, {x: hx, y: -hy}, {x: hx, y: hy}, {x: -hx, y: hy}];
        } else {
          if (r * 2.0 >= Math.min(w, h) - 1e-9) return null;
          tessellateRoundedRect(w, h, r, effectiveSegs);
        }

      case "slot", "capsule", "stadium":
        final lenOpt = readOptionalNum(fields, ["length", "l"]);
        final wOpt = readOptionalNum(fields, ["width", "w"]);
        final hOpt = readOptionalNum(fields, ["height", "h"]);
        var slotLength = 0.0;
        var slotWidth = 0.0;
        if (lenOpt != null) {
          final resolvedW = wOpt ?? hOpt;
          if (resolvedW == null) return null;
          slotLength = lenOpt;
          slotWidth = resolvedW;
        } else if (wOpt != null && hOpt != null) {
          slotLength = wOpt;
          slotWidth = hOpt;
        } else {
          return null;
        }
        if (!(slotWidth > 0.0) || slotLength < slotWidth - 1e-9) return null;
        if (slotLength <= slotWidth + 1e-9) {
          tessellateCircle(slotWidth * 0.5, effectiveSegs);
        } else {
          tessellateSlot(slotLength, slotWidth, effectiveSegs);
        }

      case "circle":
        final rOpt = readOptionalNum(fields, ["radius", "r"]);
        final dOpt = readOptionalNum(fields, ["diameter", "d"]);
        final r = rOpt != null ? rOpt : (dOpt != null ? dOpt * 0.5 : 0.0);
        if (!(r > 0.0)) return null;
        tessellateCircle(r, effectiveSegs);

      default:
        null;
    };
    if (localPts == null) return null;
    if (Math.abs(rotDeg) <= 1e-12 && cx == 0.0 && cy == 0.0) return localPts;
    final rotRad = rotDeg * (Math.PI / 180.0);
    final cosR = Math.cos(rotRad);
    final sinR = Math.sin(rotRad);
    final transformed:Array<Pt2> = [];
    for (pt in localPts) {
      transformed.push({
        x: cx + pt.x * cosR - pt.y * sinR,
        y: cy + pt.x * sinR + pt.y * cosR
      });
    }
    return transformed;
  }

  static function signedArea2D(pts:Array<Pt2>):Float {
    var sum = 0.0;
    final n = pts.length;
    for (i in 0...n) {
      final a = pts[i];
      final b = pts[(i + 1) % n];
      sum += a.x * b.y - b.x * a.y;
    }
    return 0.5 * sum;
  }

  static function normalizeLoopWinding(pts:Array<Pt2>, wantCcw:Bool):Array<Pt2> {
    final area = signedArea2D(pts);
    final reverse = wantCcw ? (area < 0.0) : (area > 0.0);
    if (!reverse) return pts;
    final out:Array<Pt2> = [];
    var i = pts.length - 1;
    while (i >= 0) {
      out.push(pts[i]);
      i--;
    }
    return out;
  }

  static function readBool(fields:Map<String, Value>, keys:Array<String>, fallback:Bool):Bool {
    for (k in keys) {
      final raw = fields.get(k);
      if (raw == null) continue;
      if (raw is Boolean(b)) return b;
    }
    return fallback;
  }

  static function readPatternCount(fields:Map<String, Value>, keys:Array<String>):Null<Int> {
    for (k in keys) {
      final raw = fields.get(k);
      if (raw == null) continue;
      if (raw is Number(n, _)) {
        if (Math.isFinite(n) && Math.floor(n) == n && n >= 1.0 && n <= MAX_PATTERN_INSTANCES) {
          return n.toInt();
        }
      }
      return null;
    }
    return null;
  }

  static function readRawVec3(fields:Map<String, Value>, keys:Array<String>, fallback:Vec3):Vec3 {
    for (k in keys) {
      final raw = fields.get(k);
      if (raw == null) continue;
      if (raw is List(items)) {
        if (items.length == 3) {
          return {
            x: extractFloat(items[0], fallback.x),
            y: extractFloat(items[1], fallback.y),
            z: extractFloat(items[2], fallback.z)
          };
        }
      }
    }
    return fallback;
  }

  static function readLinearStep(fields:Map<String, Value>, vecKeys:Array<String>, dirKeys:Array<String>,
      spacingKeys:Array<String>, scalarKeys:Array<String>, required:Bool):Null<Vec3> {
    for (k in vecKeys) {
      if (fields.exists(k)) return readRawVec3(fields, [k], {x: 0.0, y: 0.0, z: 0.0});
    }
    final spacingOpt = readOptionalNum(fields, spacingKeys);
    var hasDir = false;
    for (k in dirKeys) if (fields.exists(k)) hasDir = true;
    if (spacingOpt != null || hasDir) {
      if (spacingOpt == null || !Math.isFinite(spacingOpt)) return null;
      final dir = readVec3(fields, dirKeys, {x: 1.0, y: 0.0, z: 0.0});
      return scale3(dir, spacingOpt);
    }
    if (scalarKeys.length == 3
      && (fields.exists(scalarKeys[0]) || fields.exists(scalarKeys[1]) || fields.exists(scalarKeys[2]))) {
      return {
        x: readNum(fields, [scalarKeys[0]], 0.0),
        y: readNum(fields, [scalarKeys[1]], 0.0),
        z: readNum(fields, [scalarKeys[2]], 0.0)
      };
    }
    return required ? null : {x: 0.0, y: 0.0, z: 0.0};
  }

  static function encodePt2List(pts:Array<Pt2>):Value {
    return List([for (p in pts) List([Number(p.x, "length"), Number(p.y, "length")])]);
  }

  static function appendLoop(xy:Array<Float>, counts:Array<Int>, loop:Array<Pt2>):Void {
    counts.push(loop.length);
    for (p in loop) {
      xy.push(p.x);
      xy.push(p.y);
    }
  }

  static function extractFloat(v:Value, fallback:Float):Float {
    if (v is Number(n, _)) {
      if (Math.isFinite(n)) return n;
    }
    return fallback;
  }

  static function resolveNum(eval:Evaluator, key:String, fallback:Float):Float {
    if (!eval.hasBinding(key)) return fallback;
    return switch eval.resolve(key) {
      case Ok(Number(n, _)) if (Math.isFinite(n)): n;
      default: fallback;
    };
  }

  static function resolveAngleDeg(eval:Evaluator, key:String, fallback:Float):Float {
    if (!eval.hasBinding(key)) return fallback;
    return switch eval.resolve(key) {
      case Ok(Number(n, dim)) if (Math.isFinite(n)):
        dim == "angle" ? n * (180.0 / Math.PI) : n;
      default: fallback;
    };
  }

  static function resolveBool(eval:Evaluator, key:String, fallback:Bool):Bool {
    if (!eval.hasBinding(key)) return fallback;
    return switch eval.resolve(key) {
      case Ok(Boolean(b)): b;
      default: fallback;
    };
  }

  static function resolveText(eval:Evaluator, key:String, fallback:String):String {
    if (!eval.hasBinding(key)) return fallback;
    return switch eval.resolve(key) {
      case Ok(Text(s)): s;
      default: fallback;
    };
  }

  static function resolveStringList(eval:Evaluator, key:String):Null<Array<String>> {
    if (!eval.hasBinding(key)) return null;
    final res = eval.resolve(key);
    if (res is Ok(List(items))) {
      final out:Array<String> = [];
      for (it in items) if (it is Text(s)) out.push(s);
      return out;
    }
    return null;
  }

  static function resolveVec3(eval:Evaluator, key:String, fallback:Vec3):Vec3 {
    if (!eval.hasBinding(key)) return fallback;
    final res = eval.resolve(key);
    if (res is Ok(List(items))) {
      if (items.length == 3) {
        final vx = extractFloat(items[0], fallback.x);
        final vy = extractFloat(items[1], fallback.y);
        final vz = extractFloat(items[2], fallback.z);
        return norm3({x: vx, y: vy, z: vz});
      }
    }
    return fallback;
  }

  static function extractRefId(expr:Expression):Null<String> {
    return switch expr {
      case Reference(id): id;
      case ReferencePath(id, _): id;
      default: null;
    };
  }

  static function cloneBoxMeta(meta:BoxTrackMeta):BoxTrackMeta {
    final copyHoles = new Map<String, Array<FaceHoleRecord>>();
    for (k => v in meta.faceHoles) copyHoles.set(k, v.copy());
    return {
      xmin: meta.xmin,
      xmax: meta.xmax,
      ymin: meta.ymin,
      ymax: meta.ymax,
      zmin: meta.zmin,
      zmax: meta.zmax,
      faceHoles: copyHoles
    };
  }

  static function add3(a:Vec3, b:Vec3):Vec3 return {x: a.x + b.x, y: a.y + b.y, z: a.z + b.z};
  static function sub3(a:Vec3, b:Vec3):Vec3 return {x: a.x - b.x, y: a.y - b.y, z: a.z - b.z};
  static function scale3(a:Vec3, s:Float):Vec3 return {x: a.x * s, y: a.y * s, z: a.z * s};
  static function dot3(a:Vec3, b:Vec3):Float return a.x * b.x + a.y * b.y + a.z * b.z;

  static function cross3(a:Vec3, b:Vec3):Vec3 {
    return {
      x: a.y * b.z - a.z * b.y,
      y: a.z * b.x - a.x * b.z,
      z: a.x * b.y - a.y * b.x
    };
  }

  static function norm3(v:Vec3):Vec3 {
    final len = Math.sqrt(dot3(v, v));
    return len > 1e-12 ? {x: v.x / len, y: v.y / len, z: v.z / len} : {x: 0.0, y: 0.0, z: 1.0};
  }

  static function canonicalPerpX(zDir:Vec3):Vec3 {
    final helper:Vec3 = Math.abs(zDir.z) < 0.9 ? {x: 0.0, y: 0.0, z: 1.0} : {x: 1.0, y: 0.0, z: 0.0};
    return norm3(sub3(helper, scale3(zDir, dot3(helper, zDir))));
  }

  static function holeXDir(normal:Vec3):Vec3 {
    final helper:Vec3 = Math.abs(normal.z) < 0.9 ? {x: 0.0, y: 0.0, z: 1.0} : {x: 1.0, y: 0.0, z: 0.0};
    return norm3(sub3(helper, scale3(normal, dot3(helper, normal))));
  }

  static function snapCardinal(v:Vec3):Null<Vec3> {
    if (Math.abs(Math.abs(v.x) - 1.0) <= 1e-6 && Math.abs(v.y) <= 1e-6 && Math.abs(v.z) <= 1e-6) {
      return {x: v.x >= 0.0 ? 1.0 : -1.0, y: 0.0, z: 0.0};
    }
    if (Math.abs(Math.abs(v.y) - 1.0) <= 1e-6 && Math.abs(v.x) <= 1e-6 && Math.abs(v.z) <= 1e-6) {
      return {x: 0.0, y: v.y >= 0.0 ? 1.0 : -1.0, z: 0.0};
    }
    if (Math.abs(Math.abs(v.z) - 1.0) <= 1e-6 && Math.abs(v.x) <= 1e-6 && Math.abs(v.y) <= 1e-6) {
      return {x: 0.0, y: 0.0, z: v.z >= 0.0 ? 1.0 : -1.0};
    }
    return null;
  }

  static function cardinalKey(n:Vec3):String {
    if (n.x > 0.5) return "+X";
    if (n.x < -0.5) return "-X";
    if (n.y > 0.5) return "+Y";
    if (n.y < -0.5) return "-Y";
    if (n.z > 0.5) return "+Z";
    return "-Z";
  }

  static function num(v:Float):JsonValue {
    final safe = Math.isFinite(v) ? v : 0.0;
    return Number(safe == 0.0 ? 0.0 : safe);
  }
}
