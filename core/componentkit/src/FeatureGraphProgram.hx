package componentkit;

import componentkit.Blueprint.BlueprintFeature;
import std.Int64;
import std.collections.ReadonlyArray;
import std.expression.Value;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Opcode and flag constants matching `cad_feature_op` in `core/cadkit/core/include/cadkit.h`. */
class FeatureGraphOpCode {
  public static inline final BOX = 1;
  public static inline final CYLINDER = 2;
  public static inline final HOLE = 3;
  public static inline final FUSE = 4;
  public static inline final CUT = 5;
  public static inline final COMMON = 6;
  public static inline final TRANSLATE = 7;
  public static inline final TRANSFORM = 8;
  public static inline final SPHERE = 9;
  public static inline final FILLET = 10;
  public static inline final CHAMFER = 11;
  public static inline final EXTRUDE = 12;
  public static inline final REVOLVE = 13;
  public static inline final LINEAR_PATTERN = 14;
  public static inline final CIRCULAR_PATTERN = 15;
  public static inline final MESH_INPUT = 16;
  public static inline final LOFT = 17;
  public static inline final SWEEP = 18;
  public static inline final SHELL = 19;
  public static inline final MIRROR = 20;
  public static inline final DRAFT = 21;
  public static inline final RIB = 22;
  public static inline final NO_INPUT = -1;
  public static inline final FLAG_CIRCULAR_NO_ORIENT = 1;
  public static inline final FLAG_LOFT_RULED = 1;
  public static inline final FLAG_SWEEP_CLOSED = 1;
  public static inline final FLAG_MIRROR_KEEP_ORIGINAL = 1;
  public static inline final RIB_FLAG_NONE = 0;
  public static inline final RIB_FLAG_OPEN_WEB = 1;
  public static inline final RIB_FLAG_SIDE_POSITIVE = 2;
  public static inline final RIB_FLAG_SIDE_NEGATIVE = 4;
  public static inline final DEFAULT_HELIX_SEGMENTS_PER_TURN = 24;
  public static inline final MIN_HELIX_SEGMENTS_PER_TURN = 8;
  public static inline final MAX_HELIX_SEGMENTS_PER_TURN = 128;
  public static inline final EDGE_SELECT_ALL = 0;
  public static inline final EDGE_SELECT_TOP = 1;
  public static inline final EDGE_SELECT_BOTTOM = 2;
  public static inline final EDGE_SELECT_VERTICAL = 4;
  public static inline final EDGE_SELECT_FEATURE_TAG = 8;
  public static inline final FACE_SELECT_NONE = 0;
  public static inline final FACE_SELECT_TOP = 1;
  public static inline final FACE_SELECT_BOTTOM = 2;
  public static inline final FACE_SELECT_FRONT = 4;
  public static inline final FACE_SELECT_BACK = 8;
  public static inline final FACE_SELECT_LEFT = 16;
  public static inline final FACE_SELECT_RIGHT = 32;
  public static inline final FACE_SELECT_FEATURE_TAG = 64;
  public static inline final FLAG_SHELL_OUTWARD = 128;
  public static inline final MAX_PATTERN_INSTANCES = 256;
  public static inline final MAX_LOFT_SECTIONS = 64;
  public static inline final MAX_SWEEP_PATH_POINTS = 1024;
  public static inline final DEFAULT_PROFILE_SEGMENTS = 64;
}

/** Pure-data FeatureGraph operation matching every field of C ABI `cad_feature_op` plus its feature tag. */
struct FeatureGraphOpData {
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
  public final tag:String;
}

/** Axis-aligned 3D bounding box in millimetres. */
struct FeatureGraphBounds {
  public final minX:Float;
  public final minY:Float;
  public final minZ:Float;
  public final maxX:Float;
  public final maxY:Float;
  public final maxZ:Float;
}

/** Complete backend-agnostic FeatureGraph IR program (ops, 2D profile & 3D path side-tables, and index metadata). */
struct FeatureGraphProgramData {
  public final ops:ReadonlyArray<FeatureGraphOpData>;
  public final profileXy:ReadonlyArray<Float>;
  public final profileLoopCounts:ReadonlyArray<Int>;
  public final profileLoopZ:ReadonlyArray<Float>;
  public final pathXyz:ReadonlyArray<Float>;
  public final pathPointCounts:ReadonlyArray<Int>;
  public final outputOpIndex:Int;
  public final idToOpIndex:Map<String, Int>;
  public final consumed:Map<Int, Bool>;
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

private typedef Frame3 = {
  dx:Vec3,
  dy:Vec3,
  dz:Vec3
}

private typedef RigidTransform3 = {
  rx:Vec3,
  ry:Vec3,
  rz:Vec3,
  t:Vec3
}

/**
 * Pure-data Layer-1 encoder, 2D profile tessellator, and conservative/exact AABB estimator for
 * `FeatureGraph` blueprints. Consumed identically by `cadkit` (OCCT + Manifold native),
 * `machines/web` (Wasm-GC + Manifold-WASM), and `simkit-assembly` (proxy bounds & inertia).
 */
class FeatureGraphProgram {
  /**
   * Encode a sequence of pure-data `BlueprintFeature`s into a flat `FeatureGraphProgramData`
   * command buffer with deterministic 2D profile tessellation and CCW/CW winding normalization.
   */
  public static function fromFeatures(features:ReadonlyArray<BlueprintFeature>, circularSegments:Int = 0,
      tagPrefix:String = "bp-", ?explicitOutputId:String,
      ownerLabel:String = "FeatureGraph"):Result<FeatureGraphProgramData, String> {
    if (features.length == 0) return Err('FeatureGraph for "$ownerLabel" has no features');

    final defaultCurveSegs = circularSegments > 0 ? circularSegments : FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS;
    final ops:Array<FeatureGraphOpData> = [];
    final profileXy:Array<Float> = [];
    final profileLoopCounts:Array<Int> = [];
    final profileLoopZ:Array<Float> = [];
    final pathXyz:Array<Float> = [];
    final pathPointCounts:Array<Int> = [];
    var totalPathPoints = 0;
    final idToOpIndex = new Map<String, Int>();
    final consumed = new Map<Int, Bool>();
    var lastSolidIdx = -1;

    for (f in features) {
      final kind = f.kind.trim().toLowerCase();
      final fields = f.fields;
      final tag = f.id != "" ? tagPrefix + f.id : "";
      var opIndex = -1;

      switch kind {
        case "box", "block":
          final op = try packBoxOp(fields, 'feature "${f.id}"', tag);
          opIndex = ops.length;
          ops.push(op);

        case "cylinder":
          final rOpt = readOptionalLength(fields, ["radius"]);
          final dOpt = readOptionalLength(fields, ["diameter"]);
          final radius = if (rOpt != null) rOpt else if (dOpt != null) dOpt * 0.5 else {
            return Err('FeatureGraph cylinder "${f.id}" requires radius or diameter');
          };
          final fromVal = readLength(fields, ["from", "zMin"], 0.0);
          final toOpt = readOptionalLength(fields, ["to"]);
          final hOpt = readOptionalLength(fields, ["height", "length"]);
          final toVal = if (toOpt != null) toOpt else if (hOpt != null) fromVal + hOpt else {
            return Err('FeatureGraph cylinder "${f.id}" requires height, length, or to');
          };
          final ox = readLength(fields, ["x", "ox", "origin_x"], 0.0);
          final oy = readLength(fields, ["y", "oy", "origin_y"], 0.0);
          final oz = readLength(fields, ["z", "oz", "origin_z"], 0.0);
          final axis = try readUnitVec3(fields, ["axis"], {x: 0.0, y: 0.0, z: 1.0}, 'cylinder "${f.id}" axis');
          opIndex = ops.length;
          ops.push(makeOp(FeatureGraphOpCode.CYLINDER, FeatureGraphOpCode.NO_INPUT, FeatureGraphOpCode.NO_INPUT,
            ox, oy, oz, axis.x, axis.y, axis.z, 0.0, 0.0, 0.0, fromVal, toVal, radius, 0.0, 0, 0, 0, tag));

        case "sphere":
          final rOpt = readOptionalLength(fields, ["radius"]);
          final dOpt = readOptionalLength(fields, ["diameter"]);
          final radius = if (rOpt != null) rOpt else if (dOpt != null) dOpt * 0.5 else {
            return Err('FeatureGraph sphere "${f.id}" requires radius or diameter');
          };
          final ox = readLength(fields, ["x", "ox", "origin_x", "cx"], 0.0);
          final oy = readLength(fields, ["y", "oy", "origin_y", "cy"], 0.0);
          final oz = readLength(fields, ["z", "oz", "origin_z", "cz"], 0.0);
          opIndex = ops.length;
          ops.push(makeOp(FeatureGraphOpCode.SPHERE, FeatureGraphOpCode.NO_INPUT, FeatureGraphOpCode.NO_INPUT,
            ox, oy, oz, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, radius, 0.0, 0.0, 0.0, 0, 0, 0, tag));

        case "cut", "fuse", "add", "union", "common", "intersect", "boolean":
          final opName = kind == "boolean" ? (readString(fields, ["operation"]) ?? "fuse") : kind;
          final opcode = switch opName.toLowerCase() {
            case "fuse", "add", "union": FeatureGraphOpCode.FUSE;
            case "cut", "subtract": FeatureGraphOpCode.CUT;
            case "common", "intersect": FeatureGraphOpCode.COMMON;
            case other:
              return Err('FeatureGraph boolean "${f.id}" has unknown operation "$other"');
          };
          final firstId = readString(fields, ["first", "target"]);
          final secondId = readString(fields, ["second", "tool"]);
          final firstIdx = firstId != null ? (idToOpIndex.get(firstId) ?? -1) : lastSolidIdx;
          if (firstIdx < 0) {
            return Err('FeatureGraph $kind "${f.id}" missing base feature');
          }
          var secondIdx = -1;
          if (secondId != null) {
            secondIdx = idToOpIndex.get(secondId) ?? -1;
          } else if (readOptionalLength(fields, ["x", "width"]) != null) {
            final toolBox = try packBoxOp(fields, 'feature "${f.id}"', "");
            secondIdx = ops.length;
            ops.push(toolBox);
          }
          if (secondIdx < 0) {
            return Err('FeatureGraph $kind "${f.id}" missing tool/second feature "$secondId"');
          }
          consumed.set(firstIdx, true);
          consumed.set(secondIdx, true);
          opIndex = ops.length;
          ops.push(makeOp(opcode, firstIdx, secondIdx, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
            0, 0, 0, tag));

        case "hole":
          final targetId = readString(fields, ["target", "first"]);
          final targetIdx = targetId != null ? (idToOpIndex.get(targetId) ?? -1) : lastSolidIdx;
          if (targetIdx < 0) {
            return Err('FeatureGraph hole "${f.id}" requires a target solid');
          }
          final rOpt = readOptionalLength(fields, ["radius"]);
          final dOpt = readOptionalLength(fields, ["diameter"]);
          final radius = if (rOpt != null) rOpt else if (dOpt != null) dOpt * 0.5 else {
            return Err('FeatureGraph hole "${f.id}" requires diameter or radius');
          };
          final ox = readLength(fields, ["x", "ox", "origin_x"], 0.0);
          final oy = readLength(fields, ["y", "oy", "origin_y"], 0.0);
          final oz = readLength(fields, ["z", "oz", "origin_z"], 0.0);
          final axis = try readUnitVec3(fields, ["axis"], {x: 0.0, y: 0.0, z: 1.0}, 'hole "${f.id}" axis');
          final depthOpt = readOptionalLength(fields, ["depth", "length", "height"]);
          final fromVal = readLength(fields, ["from"], depthOpt == null ? -1000.0 : 0.0);
          final toVal = readLength(fields, ["to"], depthOpt ?? 1000.0);
          consumed.set(targetIdx, true);
          opIndex = ops.length;
          ops.push(makeOp(FeatureGraphOpCode.HOLE, targetIdx, FeatureGraphOpCode.NO_INPUT,
            ox, oy, oz, axis.x, axis.y, axis.z, 0.0, 0.0, 0.0, fromVal, toVal, radius, 0.0, 0, 0, 0, tag));

        case "place", "translate":
          final srcId = readString(fields, ["source", "target"]);
          final srcIdx = srcId != null ? (idToOpIndex.get(srcId) ?? -1) : lastSolidIdx;
          if (srcIdx < 0) {
            return Err('FeatureGraph place "${f.id}" missing source feature');
          }
          final ox = readLength(fields, ["x", "ox", "dx"], 0.0);
          final oy = readLength(fields, ["y", "oy", "dy"], 0.0);
          final oz = readLength(fields, ["z", "oz", "dz"], 0.0);
          if (fields.exists("x_axis") || fields.exists("z_axis")) {
            final xDir = try readUnitVec3(fields, ["x_axis"], {x: 1.0, y: 0.0, z: 0.0}, 'place "${f.id}" x_axis');
            final zDir = try readUnitVec3(fields, ["z_axis"], {x: 0.0, y: 0.0, z: 1.0}, 'place "${f.id}" z_axis');
            consumed.set(srcIdx, true);
            opIndex = ops.length;
            ops.push(makeOp(FeatureGraphOpCode.TRANSFORM, srcIdx, FeatureGraphOpCode.NO_INPUT,
              ox, oy, oz, xDir.x, xDir.y, xDir.z, zDir.x, zDir.y, zDir.z, 0.0, 0.0, 0.0, 0.0, 0, 0, 0, tag));
          } else {
            consumed.set(srcIdx, true);
            opIndex = ops.length;
            ops.push(makeOp(FeatureGraphOpCode.TRANSLATE, srcIdx, FeatureGraphOpCode.NO_INPUT,
              ox, oy, oz, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0, 0, 0, tag));
          }

        case "fillet", "chamfer":
          final isFillet = kind == "fillet";
          final srcId = readString(fields, ["source", "target"]);
          final srcIdx = srcId != null ? (idToOpIndex.get(srcId) ?? -1) : lastSolidIdx;
          if (srcIdx < 0) {
            return Err('FeatureGraph $kind "${f.id}" missing source feature');
          }
          final amount = try requireLength(fields, isFillet ? ["radius"] : ["distance"], 'feature "${f.id}"');
          final selectorFlags = try readEdgeSelectorFlags(fields, '$kind "${f.id}"');
          final featureRef = readString(fields, ["feature", "featureTag", "feature_tag"]);
          var opFlags = selectorFlags;
          var toolIdx = FeatureGraphOpCode.NO_INPUT;
          if (featureRef != null && featureRef.trim() != "") {
            final resolvedTagIdx = idToOpIndex.get(featureRef.trim());
            if (resolvedTagIdx == null) {
              return Err('FeatureGraph $kind "${f.id}" unknown feature tag reference "$featureRef"');
            }
            toolIdx = resolvedTagIdx;
            opFlags = opFlags | FeatureGraphOpCode.EDGE_SELECT_FEATURE_TAG;
          }
          final hasAxis = fields.exists("axis");
          final axisDir = if (hasAxis) {
            try readUnitVec3(fields, ["axis"], {x: 0.0, y: 0.0, z: 1.0}, '$kind "${f.id}" axis');
          } else {
            {x: 0.0, y: 0.0, z: 0.0};
          };
          consumed.set(srcIdx, true);
          opIndex = ops.length;
          ops.push(makeOp(isFillet ? FeatureGraphOpCode.FILLET : FeatureGraphOpCode.CHAMFER, srcIdx, toolIdx,
            axisDir.x, axisDir.y, axisDir.z, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, amount, 0.0, 0.0, 0.0, 0, 0, opFlags, tag));

        case "loft":
          final sectionsVal = fields.get("sections");
          final sectionItems = switch sectionsVal {
            case List(arr): arr;
            default: return Err('FeatureGraph loft "${f.id}" requires a sections list of 2..64 profiles');
          };
          if (sectionItems.length < 2 || sectionItems.length > FeatureGraphOpCode.MAX_LOFT_SECTIONS) {
            return Err('FeatureGraph loft "${f.id}" requires between 2 and ${FeatureGraphOpCode.MAX_LOFT_SECTIONS} sections (got ${sectionItems.length})');
          }
          final loftSegs = try resolveCurveSegments(fields, defaultCurveSegs, 'loft "${f.id}"');
          final sectionLoops:Array<Array<Pt2>> = [];
          final explicitStations:Array<Null<Float>> = [];
          var anyExplicitZ = false;
          var allExplicitZ = true;
          for (idx in 0...sectionItems.length) {
            final secOwner = 'loft "${f.id}" sections[$idx]';
            switch sectionItems[idx] {
              case Record(secFields):
                final loop = try readProfileLoop(secFields, true, loftSegs, secOwner);
                sectionLoops.push(normalizeLoopWinding(loop, true));
                final zOpt = readOptionalLength(secFields, ["z", "station", "zStation", "z_station"]);
                if (zOpt != null) {
                  anyExplicitZ = true;
                  explicitStations.push(zOpt);
                } else {
                  allExplicitZ = false;
                  explicitStations.push(null);
                }
              case List(_):
                final loop = try readPoint2DList(sectionItems[idx], secOwner, loftSegs);
                sectionLoops.push(normalizeLoopWinding(loop, true));
                allExplicitZ = false;
                explicitStations.push(null);
              default:
                return Err('$secOwner must be a profile record or 2D point list');
            }
          }
          if (anyExplicitZ && !allExplicitZ) {
            return Err('FeatureGraph loft "${f.id}" must specify z/station on either all sections or none');
          }
          final stations:Array<Float> = [];
          if (anyExplicitZ) {
            for (z in explicitStations) stations.push(z ?? 0.0);
          } else {
            final zStart = readLength(fields, ["zStart", "z_start", "from"], 0.0);
            final zEndOpt = readOptionalLength(fields, ["zEnd", "z_end", "to"]);
            final hOpt = readOptionalLength(fields, ["height", "length", "amount"]);
            final zEnd = if (zEndOpt != null) zEndOpt else if (hOpt != null) zStart + hOpt else {
              return Err('FeatureGraph loft "${f.id}" requires per-section z or height/zEnd');
            };
            if (!Math.isFinite(zStart) || !Math.isFinite(zEnd) || Math.abs(zEnd - zStart) <= 1e-9) {
              return Err('FeatureGraph loft "${f.id}" requires finite zStart != zEnd');
            }
            final nSec = sectionLoops.length;
            for (k in 0...nSec) {
              if (k == 0) stations.push(zStart)
              else if (k == nSec - 1) stations.push(zEnd)
              else stations.push(zStart + (zEnd - zStart) * (k / (nSec - 1)));
            }
          }
          var inc = true;
          var dec = true;
          for (k in 0...(stations.length - 1)) {
            final dz = stations[k + 1] - stations[k];
            if (!Math.isFinite(dz)) return Err('FeatureGraph loft "${f.id}" station height overflow');
            if (!(dz > 1e-9)) inc = false;
            if (!(dz < -1e-9)) dec = false;
          }
          if (!inc && !dec) {
            return Err('FeatureGraph loft "${f.id}" section stations must be strictly monotonic');
          }
          final ox = readLength(fields, ["x", "ox", "origin_x"], 0.0);
          final oy = readLength(fields, ["y", "oy", "origin_y"], 0.0);
          final oz = readLength(fields, ["z", "oz", "origin_z"], 0.0);
          final zDir = try readUnitVec3(fields, ["axis", "zAxis", "z_axis", "normal"], {x: 0.0, y: 0.0, z: 1.0},
            'loft "${f.id}" axis');
          final hasXAxis = fields.exists("xAxis") || fields.exists("x_axis");
          final xDir = if (hasXAxis) {
            try readUnitVec3(fields, ["xAxis", "x_axis"], {x: 1.0, y: 0.0, z: 0.0}, 'loft "${f.id}" xAxis');
          } else {
            canonicalPerpendicularX(zDir);
          };
          final ruled = readBool(fields, ["ruled"], false);
          final opFlags = ruled ? FeatureGraphOpCode.FLAG_LOFT_RULED : 0;
          final loopOffset = profileLoopCounts.length;
          for (k in 0...sectionLoops.length) {
            appendProfileLoop(profileXy, profileLoopCounts, profileLoopZ, sectionLoops[k], stations[k]);
          }
          opIndex = ops.length;
          ops.push(makeOp(FeatureGraphOpCode.LOFT, FeatureGraphOpCode.NO_INPUT, FeatureGraphOpCode.NO_INPUT,
            ox, oy, oz, xDir.x, xDir.y, xDir.z, zDir.x, zDir.y, zDir.z, 0.0, 0.0, 0.0, 0.0, loopOffset,
            sectionLoops.length, opFlags, tag));

        case "sweep":
          final sweepSegs = try resolveCurveSegments(fields, defaultCurveSegs, 'sweep "${f.id}"');
          final outerLoop = try readProfileLoop(fields, false, sweepSegs, 'sweep "${f.id}"');
          final holeLoops:Array<Array<Pt2>> = [];
          final holesVal = fields.get("holes");
          if (holesVal != null) {
            if (holesVal is List(items)) {
              for (idx in 0...items.length) {
                holeLoops.push(try readHoleLoop(items[idx], sweepSegs, 'sweep "${f.id}" holes[$idx]'));
              }
            } else {
              return Err('FeatureGraph sweep "${f.id}" holes must be a list of 2D point loops or shape descriptors');
            }
          }
          final closed = readBool(fields, ["closed"], false);
          final pathPts = try readSweepPath3D(fields, closed, sweepSegs, 'sweep "${f.id}"');
          final hasXAxis = fields.exists("xAxis") || fields.exists("x_axis");
          final xHint = if (hasXAxis) {
            try readUnitVec3(fields, ["xAxis", "x_axis"], {x: 1.0, y: 0.0, z: 0.0}, 'sweep "${f.id}" xAxis');
          } else {
            {x: 0.0, y: 0.0, z: 0.0};
          };
          final loopOffset = profileLoopCounts.length;
          appendProfileLoop(profileXy, profileLoopCounts, profileLoopZ, normalizeLoopWinding(outerLoop, true), 0.0);
          for (holeLoop in holeLoops)
            appendProfileLoop(profileXy, profileLoopCounts, profileLoopZ, normalizeLoopWinding(holeLoop, false), 0.0);
          final pathOffset = totalPathPoints;
          for (pt in pathPts) {
            pathXyz.push(pt.x);
            pathXyz.push(pt.y);
            pathXyz.push(pt.z);
          }
          pathPointCounts.push(pathPts.length);
          totalPathPoints += pathPts.length;
          final opFlags = closed ? FeatureGraphOpCode.FLAG_SWEEP_CLOSED : 0;
          opIndex = ops.length;
          ops.push(makeOp(FeatureGraphOpCode.SWEEP, FeatureGraphOpCode.NO_INPUT, FeatureGraphOpCode.NO_INPUT,
            xHint.x, xHint.y, xHint.z, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, pathOffset, pathPts.length, 0.0, 0.0, loopOffset,
            1 + holeLoops.length, opFlags, tag));

        case "helix", "helix_sweep", "helix-sweep", "helixsweep":
          final helixOwner = 'helix "${f.id}"';
          final profileSegs = try resolveCurveSegments(fields, defaultCurveSegs, helixOwner);
          final radius = try requireLength(fields, [
            "radius",
            "majorRadius",
            "major_radius",
            "coilRadius",
            "coil_radius"
          ], helixOwner);
          if (!Math.isFinite(radius) || radius <= 1e-6) {
            return Err('FeatureGraph $helixOwner requires finite positive coil radius');
          }
          final endRadius = readOptionalLength(fields, ["endRadius", "end_radius", "topRadius", "top_radius"])
            ?? radius;
          if (!Math.isFinite(endRadius) || endRadius <= 1e-6) {
            return Err('FeatureGraph $helixOwner requires finite positive endRadius');
          }

          final profSpec = try readHelixProfile(fields, profileSegs, helixOwner);
          final outerLoop = profSpec.outer;
          final holeLoops = profSpec.holes;
          final consumedTopHeight = profSpec.consumedTopHeight;

          final turnsOpt = readOptionalScalar(fields, ["turns", "revolutions"]);
          final pitchOpt = readOptionalLength(fields, ["pitch", "lead"]);
          final heightKeys = consumedTopHeight
            ? ["helixHeight", "helix_height", "axialHeight", "axial_height", "length"]
            : ["helixHeight", "helix_height", "axialHeight", "axial_height", "height", "length"];
          final heightOpt = readOptionalLength(fields, heightKeys);

          var turns = 0.0;
          var pitch = 0.0;
          var height = 0.0;
          if (turnsOpt != null && pitchOpt != null && heightOpt != null) {
            turns = turnsOpt;
            pitch = pitchOpt;
            height = heightOpt;
            if (!Math.isFinite(turns) || !Math.isFinite(pitch) || !Math.isFinite(height) || turns <= 1e-6
              || pitch <= 1e-6 || height <= 1e-6) {
              return Err('FeatureGraph $helixOwner requires strictly positive finite turns, pitch, and height');
            }
            if (Math.abs(turns * pitch - height) > 1e-4 * Math.max(1.0, height)) {
              return Err('FeatureGraph $helixOwner inconsistent turns ($turns) * pitch ($pitch) != height ($height)');
            }
          } else if (turnsOpt != null && pitchOpt != null) {
            turns = turnsOpt;
            pitch = pitchOpt;
            height = turns * pitch;
          } else if (heightOpt != null && turnsOpt != null) {
            height = heightOpt;
            turns = turnsOpt;
            pitch = turns > 1e-12 ? height / turns : 0.0;
          } else if (heightOpt != null && pitchOpt != null) {
            height = heightOpt;
            pitch = pitchOpt;
            turns = pitch > 1e-12 ? height / pitch : 0.0;
          } else {
            return Err('FeatureGraph $helixOwner requires at least two of (turns, pitch, height)');
          }
          if (!Math.isFinite(turns) || !Math.isFinite(pitch) || !Math.isFinite(height) || turns <= 1e-6
            || pitch <= 1e-6 || height <= 1e-6) {
            return Err('FeatureGraph $helixOwner requires strictly positive finite turns, pitch, and height');
          }

          final helixOrigin:Vec3 = if (fields.exists("origin")) {
            try readRawVec3(fields, ["origin"], {x: 0.0, y: 0.0, z: 0.0}, '$helixOwner origin');
          } else {
            {
              x: readLength(fields, ["x", "ox", "origin_x"], 0.0),
              y: readLength(fields, ["y", "oy", "origin_y"], 0.0),
              z: readLength(fields, ["z", "oz", "origin_z"], 0.0)
            };
          };
          final helixAxis = try readUnitVec3(fields, ["axis", "zAxis", "z_axis"], {x: 0.0, y: 0.0, z: 1.0},
            '$helixOwner axis');
          final hasHelixX = fields.exists("xAxis") || fields.exists("x_axis");
          final helixXOpt:Null<Vec3> = if (hasHelixX) {
            try readUnitVec3(fields, ["xAxis", "x_axis"], {x: 1.0, y: 0.0, z: 0.0}, '$helixOwner xAxis');
          } else {
            null;
          };
          final startAngleDeg = try readOptionalAngleDeg(fields, ["startAngle", "start_angle", "start"], 0.0,
            '$helixOwner startAngle');
          if (!Math.isFinite(startAngleDeg)) {
            return Err('FeatureGraph $helixOwner startAngle must be finite');
          }
          final handedStr = readString(fields, ["handedness", "hand"]);
          final leftHanded = if (fields.exists("leftHanded") || fields.exists("left_handed")) {
            readBool(fields, ["leftHanded", "left_handed"], false);
          } else if (handedStr != null) {
            switch handedStr.trim().toLowerCase() {
              case "right", "rh", "right-handed", "right_handed": false;
              case "left", "lh", "left-handed", "left_handed": true;
              case other:
                return Err('FeatureGraph $helixOwner unknown handedness "$other" (expected right or left)');
            }
          } else {
            false;
          };
          final rawSegsPerTurn = readOptionalScalar(fields,
            ["segmentsPerTurn", "segments_per_turn", "helixSegments", "helix_segments"]);
          var segsPerTurn = FeatureGraphOpCode.DEFAULT_HELIX_SEGMENTS_PER_TURN;
          if (rawSegsPerTurn != null) {
            if (!Math.isFinite(rawSegsPerTurn) || rawSegsPerTurn <= 0.0) {
              return Err('FeatureGraph $helixOwner segmentsPerTurn must be positive');
            }
            segsPerTurn = Math.round(rawSegsPerTurn);
            if (segsPerTurn < FeatureGraphOpCode.MIN_HELIX_SEGMENTS_PER_TURN)
              segsPerTurn = FeatureGraphOpCode.MIN_HELIX_SEGMENTS_PER_TURN;
            if (segsPerTurn > FeatureGraphOpCode.MAX_HELIX_SEGMENTS_PER_TURN)
              segsPerTurn = FeatureGraphOpCode.MAX_HELIX_SEGMENTS_PER_TURN;
          }

          final generated = try generateHelixPath(helixOrigin.x, helixOrigin.y, helixOrigin.z, helixAxis.x,
            helixAxis.y, helixAxis.z, radius, endRadius, height, turns, startAngleDeg, leftHanded, segsPerTurn,
            helixXOpt?.x, helixXOpt?.y, helixXOpt?.z);
          final pathPts = generated.points;
          final xHint = generated.initialXAxis;

          final boolModeStr = readString(fields, ["boolean", "operation"]);
          final hasTargetField = fields.exists("target") || fields.exists("source") || fields.exists("first");
          final effectiveBool = if (boolModeStr != null && boolModeStr.trim() != "") {
            boolModeStr.trim().toLowerCase();
          } else if (hasTargetField) {
            "union";
          } else {
            "new";
          };
          final boolOpcode = switch effectiveBool {
            case "new", "none", "body": 0;
            case "union", "fuse", "add": FeatureGraphOpCode.FUSE;
            case "subtract", "cut": FeatureGraphOpCode.CUT;
            case "intersect", "common": FeatureGraphOpCode.COMMON;
            case other:
              return Err('FeatureGraph $helixOwner unknown boolean mode "$other"');
          };
          var targetIdx = FeatureGraphOpCode.NO_INPUT;
          if (boolOpcode != 0) {
            final targetId = readString(fields, ["target", "source", "first"]);
            targetIdx = targetId != null ? (idToOpIndex.get(targetId) ?? -1) : lastSolidIdx;
            if (targetIdx < 0) {
              return Err('FeatureGraph $helixOwner boolean "$effectiveBool" requires a valid target feature');
            }
          }

          final loopOffset = profileLoopCounts.length;
          appendProfileLoop(profileXy, profileLoopCounts, profileLoopZ, normalizeLoopWinding(outerLoop, true), 0.0);
          for (holeLoop in holeLoops)
            appendProfileLoop(profileXy, profileLoopCounts, profileLoopZ, normalizeLoopWinding(holeLoop, false), 0.0);
          final pathOffset = totalPathPoints;
          for (pt in pathPts) {
            pathXyz.push(pt.x);
            pathXyz.push(pt.y);
            pathXyz.push(pt.z);
          }
          pathPointCounts.push(pathPts.length);
          totalPathPoints += pathPts.length;
          final sweepIdx = ops.length;
          ops.push(makeOp(FeatureGraphOpCode.SWEEP, FeatureGraphOpCode.NO_INPUT, FeatureGraphOpCode.NO_INPUT,
            xHint.x, xHint.y, xHint.z, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, pathOffset, pathPts.length, 0.0, 0.0, loopOffset,
            1 + holeLoops.length, 0, boolOpcode == 0 ? tag : ""));
          if (boolOpcode != 0) {
            consumed.set(targetIdx, true);
            consumed.set(sweepIdx, true);
            opIndex = ops.length;
            ops.push(makeOp(boolOpcode, targetIdx, sweepIdx, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
              0.0, 0.0, 0, 0, 0, tag));
          } else {
            opIndex = sweepIdx;
          }

        case "rib", "gusset", "web_rib", "web-rib":
          final ribOwner = 'rib "${f.id}"';
          final ribSegs = try resolveCurveSegments(fields, defaultCurveSegs, ribOwner);
          final thickness = try requireLength(fields, ["thickness", "wallThickness", "wall_thickness"], ribOwner);
          if (!Math.isFinite(thickness) || thickness <= 1e-9) {
            return Err('FeatureGraph $ribOwner thickness must be finite and positive');
          }
          final draftDeg = try readOptionalAngleDeg(fields,
            ["draft", "draftDeg", "draft_deg", "taper", "taperDeg", "taper_deg"], 0.0, '$ribOwner draft');
          if (!Math.isFinite(draftDeg) || Math.abs(draftDeg) >= 85.0) {
            return Err('FeatureGraph $ribOwner draft angle must be finite and in (-85, 85) degrees (got $draftDeg)');
          }
          final sideFlag = try readRibSideFlag(fields, ribOwner);

          final planeToken = readString(fields, ["plane"]);
          var defaultX:Vec3 = {x: 1.0, y: 0.0, z: 0.0};
          var defaultZ:Vec3 = {x: 0.0, y: 0.0, z: 1.0};
          if (planeToken != null) {
            switch planeToken.trim().toUpperCase() {
              case "XY":
                defaultX = {x: 1.0, y: 0.0, z: 0.0};
                defaultZ = {x: 0.0, y: 0.0, z: 1.0};
              case "XZ":
                defaultX = {x: 1.0, y: 0.0, z: 0.0};
                defaultZ = {x: 0.0, y: -1.0, z: 0.0};
              case "YZ":
                defaultX = {x: 0.0, y: 1.0, z: 0.0};
                defaultZ = {x: 1.0, y: 0.0, z: 0.0};
              case other:
                return Err('FeatureGraph $ribOwner unknown plane "$other" (expected XY, XZ, or YZ)');
            }
          }
          final ribOrigin:Vec3 = if (fields.exists("origin")) {
            try readRawVec3(fields, ["origin"], {x: 0.0, y: 0.0, z: 0.0}, '$ribOwner origin');
          } else {
            {
              x: readLength(fields, ["x", "ox", "origin_x"], 0.0),
              y: readLength(fields, ["y", "oy", "origin_y"], 0.0),
              z: readLength(fields, ["z", "oz", "origin_z"], 0.0)
            };
          };
          final zDir = try readUnitVec3(fields, ["axis", "zAxis", "z_axis", "normal"], defaultZ, '$ribOwner axis');
          final hasXAxis = fields.exists("xAxis") || fields.exists("x_axis");
          final xDir = if (hasXAxis) {
            try readUnitVec3(fields, ["xAxis", "x_axis"], defaultX, '$ribOwner xAxis');
          } else if (planeToken != null) {
            defaultX;
          } else {
            canonicalPerpendicularX(zDir);
          };

          final modeStr = readString(fields, ["mode"]);
          final explicitOpen = readBool(fields, ["open", "openWeb", "open_web", "web"], false)
            || kind == "web_rib" || kind == "web-rib"
            || (modeStr != null && (modeStr.trim().toLowerCase() == "web"
            || modeStr.trim().toLowerCase() == "open"
            || modeStr.trim().toLowerCase() == "open_web"));
          final explicitClosed = modeStr != null && (modeStr.trim().toLowerCase() == "gusset"
            || modeStr.trim().toLowerCase() == "closed"
            || modeStr.trim().toLowerCase() == "profile");
          final hasPathField = fields.exists("path");
          final hasShapeOrProfile = fields.exists("shape") || fields.exists("profile");
          final depthOpt = readOptionalLength(fields,
            ["depth", "webHeight", "web_height", "extrudeHeight", "extrude_height", "height", "amount"]);
          final pointsIsTwoVerts = switch fields.get("points") {
            case List(arr) if (arr.length == 2): true;
            default: false;
          };
          final isOpenWeb = !explicitClosed
            && (hasPathField || explicitOpen || (!hasShapeOrProfile && (pointsIsTwoVerts || depthOpt != null)));

          final boolModeStr = readString(fields, ["boolean", "operation"]);
          final hasTargetField = fields.exists("target") || fields.exists("source") || fields.exists("first");
          final effectiveBool = if (boolModeStr != null && boolModeStr.trim() != "") {
            boolModeStr.trim().toLowerCase();
          } else if (hasTargetField) {
            "union";
          } else {
            "new";
          };
          final boolOpcode = switch effectiveBool {
            case "new", "none", "body": 0;
            case "union", "fuse", "add": FeatureGraphOpCode.FUSE;
            case "subtract", "cut": FeatureGraphOpCode.CUT;
            case "intersect", "common": FeatureGraphOpCode.COMMON;
            case other:
              return Err('FeatureGraph $ribOwner unknown boolean mode "$other"');
          };
          var targetIdx = FeatureGraphOpCode.NO_INPUT;
          if (boolOpcode != 0) {
            final targetId = readString(fields, ["target", "source", "first"]);
            targetIdx = targetId != null ? (idToOpIndex.get(targetId) ?? -1) : lastSolidIdx;
            if (targetIdx < 0) {
              return Err('FeatureGraph $ribOwner boolean "$effectiveBool" requires a valid target feature');
            }
          }

          final loopOffset = profileLoopCounts.length;
          var loopCount = 0;
          var ribFlags = sideFlag;
          var depthVal = 0.0;

          if (isOpenWeb) {
            final depth = depthOpt ?? {
              return Err('FeatureGraph $ribOwner open-web rib requires nonzero depth');
            };
            if (!Math.isFinite(depth) || Math.abs(depth) <= 1e-12) {
              return Err('FeatureGraph $ribOwner open-web rib depth must be finite and nonzero');
            }
            final polyVal = fields.get("path") ?? fields.get("points");
            if (polyVal == null) {
              return Err('FeatureGraph $ribOwner open-web rib requires path or points (at least 2 2D points)');
            }
            final openPoly = try readOpenPolyline2D(polyVal, '$ribOwner path');
            appendProfileLoop(profileXy, profileLoopCounts, profileLoopZ, openPoly, 0.0);
            loopCount = 1;
            ribFlags = ribFlags | FeatureGraphOpCode.RIB_FLAG_OPEN_WEB;
            depthVal = depth;
          } else {
            final outerLoop = try readProfileLoop(fields, false, ribSegs, ribOwner);
            final holeLoops:Array<Array<Pt2>> = [];
            final holesVal = fields.get("holes");
            if (holesVal != null) {
              if (holesVal is List(items)) {
                for (idx in 0...items.length) {
                  holeLoops.push(try readHoleLoop(items[idx], ribSegs, '$ribOwner holes[$idx]'));
                }
              } else {
                return Err('FeatureGraph $ribOwner holes must be a list of 2D point loops or shape descriptors');
              }
            }
            appendProfileLoop(profileXy, profileLoopCounts, profileLoopZ, normalizeLoopWinding(outerLoop, true), 0.0);
            for (holeLoop in holeLoops)
              appendProfileLoop(profileXy, profileLoopCounts, profileLoopZ, normalizeLoopWinding(holeLoop, false), 0.0);
            loopCount = 1 + holeLoops.length;
          }

          if (boolOpcode == FeatureGraphOpCode.FUSE && targetIdx >= 0) {
            consumed.set(targetIdx, true);
            opIndex = ops.length;
            ops.push(makeOp(FeatureGraphOpCode.RIB, targetIdx, FeatureGraphOpCode.NO_INPUT,
              ribOrigin.x, ribOrigin.y, ribOrigin.z, xDir.x, xDir.y, xDir.z, zDir.x, zDir.y, zDir.z,
              thickness, depthVal, draftDeg, 0.0, loopOffset, loopCount, ribFlags, tag));
          } else if (boolOpcode != 0 && targetIdx >= 0) {
            final ribIdx = ops.length;
            ops.push(makeOp(FeatureGraphOpCode.RIB, FeatureGraphOpCode.NO_INPUT, FeatureGraphOpCode.NO_INPUT,
              ribOrigin.x, ribOrigin.y, ribOrigin.z, xDir.x, xDir.y, xDir.z, zDir.x, zDir.y, zDir.z,
              thickness, depthVal, draftDeg, 0.0, loopOffset, loopCount, ribFlags, ""));
            consumed.set(targetIdx, true);
            consumed.set(ribIdx, true);
            opIndex = ops.length;
            ops.push(makeOp(boolOpcode, targetIdx, ribIdx, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
              0.0, 0.0, 0, 0, 0, tag));
          } else {
            opIndex = ops.length;
            ops.push(makeOp(FeatureGraphOpCode.RIB, FeatureGraphOpCode.NO_INPUT, FeatureGraphOpCode.NO_INPUT,
              ribOrigin.x, ribOrigin.y, ribOrigin.z, xDir.x, xDir.y, xDir.z, zDir.x, zDir.y, zDir.z,
              thickness, depthVal, draftDeg, 0.0, loopOffset, loopCount, ribFlags, tag));
          }

        case "shell":
          final srcId = readString(fields, ["source", "target"]);
          final srcIdx = srcId != null ? (idToOpIndex.get(srcId) ?? -1) : lastSolidIdx;
          if (srcIdx < 0) {
            return Err('FeatureGraph shell "${f.id}" missing source feature');
          }
          final thickness = try requireLength(fields, ["thickness", "wallThickness", "wall_thickness"],
            'shell "${f.id}"');
          if (!Math.isFinite(thickness) || thickness <= 1e-9) {
            return Err('FeatureGraph shell "${f.id}" thickness must be finite and positive');
          }
          var opFlags = try readFaceSelectorFlags(fields, 'shell "${f.id}"');
          final featureRef = readString(fields, ["feature", "featureTag", "feature_tag"]);
          var toolIdx = FeatureGraphOpCode.NO_INPUT;
          if (featureRef != null && featureRef.trim() != "") {
            final resolvedTagIdx = idToOpIndex.get(featureRef.trim());
            if (resolvedTagIdx == null) {
              return Err('FeatureGraph shell "${f.id}" unknown feature tag reference "$featureRef"');
            }
            toolIdx = resolvedTagIdx;
            opFlags = opFlags | FeatureGraphOpCode.FACE_SELECT_FEATURE_TAG;
          }
          if (readBool(fields, ["outward"], false)) {
            opFlags = opFlags | FeatureGraphOpCode.FLAG_SHELL_OUTWARD;
          }
          final hasAxis = fields.exists("axis") || fields.exists("zAxis") || fields.exists("z_axis");
          final zDir = if (hasAxis) {
            try readUnitVec3(fields, ["axis", "zAxis", "z_axis"], {x: 0.0, y: 0.0, z: 1.0}, 'shell "${f.id}" axis');
          } else {
            {x: 0.0, y: 0.0, z: 0.0};
          };
          final hasXAxis = fields.exists("xAxis") || fields.exists("x_axis");
          final xDir = if (hasXAxis) {
            try readUnitVec3(fields, ["xAxis", "x_axis"], {x: 1.0, y: 0.0, z: 0.0}, 'shell "${f.id}" xAxis');
          } else {
            {x: 0.0, y: 0.0, z: 0.0};
          };
          consumed.set(srcIdx, true);
          opIndex = ops.length;
          ops.push(makeOp(FeatureGraphOpCode.SHELL, srcIdx, toolIdx, zDir.x, zDir.y, zDir.z, xDir.x, xDir.y, xDir.z,
            0.0, 0.0, 0.0, thickness, 0.0, 0.0, 0.0, 0, 0, opFlags, tag));

        case "mirror":
          final srcId = readString(fields, ["source", "target"]);
          final srcIdx = srcId != null ? (idToOpIndex.get(srcId) ?? -1) : lastSolidIdx;
          if (srcIdx < 0) {
            return Err('FeatureGraph mirror "${f.id}" missing source feature');
          }
          final planeToken = readString(fields, ["plane"]);
          var defaultNormal:Vec3 = {x: 1.0, y: 0.0, z: 0.0};
          if (planeToken != null) {
            defaultNormal = switch planeToken.trim().toUpperCase() {
              case "XY": {x: 0.0, y: 0.0, z: 1.0};
              case "XZ": {x: 0.0, y: 1.0, z: 0.0};
              case "YZ": {x: 1.0, y: 0.0, z: 0.0};
              case other:
                return Err('FeatureGraph mirror "${f.id}" unknown plane "$other" (expected XY, XZ, or YZ)');
            };
          }
          final normal = try readUnitVec3(fields, ["normal", "axis"], defaultNormal, 'mirror "${f.id}" normal');
          final hasOriginVec = fields.exists("origin");
          final hasOriginScalar = fields.exists("x") || fields.exists("ox") || fields.exists("origin_x")
            || fields.exists("y") || fields.exists("oy") || fields.exists("origin_y")
            || fields.exists("z") || fields.exists("oz") || fields.exists("origin_z");
          final offsetOpt = readOptionalLength(fields, ["offset"]);
          final origin:Vec3 = if (hasOriginVec) {
            try readRawVec3(fields, ["origin"], {x: 0.0, y: 0.0, z: 0.0}, 'mirror "${f.id}" origin');
          } else if (hasOriginScalar) {
            {
              x: readLength(fields, ["x", "ox", "origin_x"], 0.0),
              y: readLength(fields, ["y", "oy", "origin_y"], 0.0),
              z: readLength(fields, ["z", "oz", "origin_z"], 0.0)
            };
          } else if (offsetOpt != null) {
            scale3(normal, offsetOpt);
          } else {
            {x: 0.0, y: 0.0, z: 0.0};
          };
          final modeStr = readString(fields, ["mode"]);
          final keepOriginal = if (fields.exists("keepOriginal") || fields.exists("keep_original")
            || fields.exists("join") || fields.exists("merge")) {
              readBool(fields, ["keepOriginal", "keep_original", "join", "merge"], false);
            } else if (modeStr != null) {
            switch modeStr.trim().toLowerCase() {
              case "copy": false;
              case "both", "fuse", "join": true;
              case other:
                return Err('FeatureGraph mirror "${f.id}" unknown mode "$other" (expected copy, both, or fuse)');
            }
          } else {
            false;
          };
          final opFlags = keepOriginal ? FeatureGraphOpCode.FLAG_MIRROR_KEEP_ORIGINAL : 0;
          consumed.set(srcIdx, true);
          opIndex = ops.length;
          ops.push(makeOp(FeatureGraphOpCode.MIRROR, srcIdx, FeatureGraphOpCode.NO_INPUT,
            origin.x, origin.y, origin.z, normal.x, normal.y, normal.z, 0.0, 0.0, 0.0,
            0.0, 0.0, 0.0, 0.0, 0, 0, opFlags, tag));

        case "draft":
          final srcId = readString(fields, ["source", "target"]);
          final srcIdx = srcId != null ? (idToOpIndex.get(srcId) ?? -1) : lastSolidIdx;
          if (srcIdx < 0) {
            return Err('FeatureGraph draft "${f.id}" missing source feature');
          }
          final angleKeys = ["angle", "angleDeg", "angle_deg", "draft", "draftDeg", "draft_deg"];
          var hasAngle = false;
          for (k in angleKeys) {
            if (fields.exists(k)) hasAngle = true;
          }
          if (!hasAngle) {
            return Err('FeatureGraph draft "${f.id}" requires angle');
          }
          final angleDeg = try readOptionalAngleDeg(fields, angleKeys, 0.0, 'draft "${f.id}" angle');
          if (!Math.isFinite(angleDeg) || Math.abs(angleDeg) <= 1e-6 || Math.abs(angleDeg) >= 85.0) {
            return Err('FeatureGraph draft "${f.id}" angle must be finite, nonzero, and in (-85, 85) degrees (got $angleDeg)');
          }
          final pull = try readUnitVec3(fields, ["pull", "axis", "direction"], {x: 0.0, y: 0.0, z: 1.0},
            'draft "${f.id}" pull');
          final hasNeutralVec = fields.exists("neutralOrigin") || fields.exists("neutral_origin")
            || fields.exists("origin");
          final hasNeutralScalar = fields.exists("x") || fields.exists("ox") || fields.exists("origin_x")
            || fields.exists("y") || fields.exists("oy") || fields.exists("origin_y")
            || fields.exists("z") || fields.exists("oz") || fields.exists("origin_z");
          final offsetOpt = readOptionalLength(fields, ["offset", "neutralOffset", "neutral_offset"]);
          final neutralOrigin:Vec3 = if (hasNeutralVec) {
            try readRawVec3(fields, ["neutralOrigin", "neutral_origin", "origin"], {x: 0.0, y: 0.0, z: 0.0},
              'draft "${f.id}" neutralOrigin');
          } else if (hasNeutralScalar) {
            {
              x: readLength(fields, ["x", "ox", "origin_x"], 0.0),
              y: readLength(fields, ["y", "oy", "origin_y"], 0.0),
              z: readLength(fields, ["z", "oz", "origin_z"], 0.0)
            };
          } else if (offsetOpt != null) {
            scale3(pull, offsetOpt);
          } else {
            {x: 0.0, y: 0.0, z: 0.0};
          };
          final featureRef = readString(fields, ["feature", "featureTag", "feature_tag"]);
          var opFlags = 0;
          var toolIdx = FeatureGraphOpCode.NO_INPUT;
          if (featureRef != null && featureRef.trim() != "") {
            final resolvedTagIdx = idToOpIndex.get(featureRef.trim());
            if (resolvedTagIdx == null) {
              return Err('FeatureGraph draft "${f.id}" unknown feature tag reference "$featureRef"');
            }
            toolIdx = resolvedTagIdx;
            opFlags = FeatureGraphOpCode.FACE_SELECT_FEATURE_TAG;
          }
          consumed.set(srcIdx, true);
          opIndex = ops.length;
          ops.push(makeOp(FeatureGraphOpCode.DRAFT, srcIdx, toolIdx,
            neutralOrigin.x, neutralOrigin.y, neutralOrigin.z, pull.x, pull.y, pull.z, 0.0, 0.0, 0.0,
            angleDeg, 0.0, 0.0, 0.0, 0, 0, opFlags, tag));

        case "extrude":
          final outerLoop = try readProfileLoop(fields, false, defaultCurveSegs, 'extrude "${f.id}"');
          final holeLoops:Array<Array<Pt2>> = [];
          final holesVal = fields.get("holes");
          if (holesVal != null) {
            if (holesVal is List(items)) {
              for (idx in 0...items.length) {
                holeLoops.push(try readHoleLoop(items[idx], defaultCurveSegs, 'extrude "${f.id}" holes[$idx]'));
              }
            } else {
              return Err('FeatureGraph extrude "${f.id}" holes must be a list of 2D point loops or shape descriptors');
            }
          }
          final shapeKindOpt = readString(fields, ["shape"]);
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
          final height = try requireLength(fields, extrudeHeightKeys, 'extrude "${f.id}"');
          if (!Math.isFinite(height) || Math.abs(height) <= 1e-12) {
            return Err('FeatureGraph extrude "${f.id}" requires finite nonzero height');
          }
          final draftDeg = try readOptionalAngleDeg(fields,
            ["draft", "draftDeg", "draft_deg", "taper", "taperDeg", "taper_deg"], 0.0, 'extrude "${f.id}" draft');
          if (!Math.isFinite(draftDeg) || Math.abs(draftDeg) >= 85.0) {
            return Err('FeatureGraph extrude "${f.id}" draft angle must be finite and in (-85, 85) degrees (got $draftDeg)');
          }
          final ox = readLength(fields, ["x", "ox", "origin_x"], 0.0);
          final oy = readLength(fields, ["y", "oy", "origin_y"], 0.0);
          final oz = readLength(fields, ["z", "oz", "origin_z"], 0.0);
          final zDir = try readUnitVec3(fields, ["axis", "zAxis", "z_axis", "normal"], {x: 0.0, y: 0.0, z: 1.0},
            'extrude "${f.id}" axis');
          final hasXAxis = fields.exists("xAxis") || fields.exists("x_axis");
          final xDir = if (hasXAxis) {
            try readUnitVec3(fields, ["xAxis", "x_axis"], {x: 1.0, y: 0.0, z: 0.0}, 'extrude "${f.id}" xAxis');
          } else {
            canonicalPerpendicularX(zDir);
          };
          final loopOffset = profileLoopCounts.length;
          appendProfileLoop(profileXy, profileLoopCounts, profileLoopZ, normalizeLoopWinding(outerLoop, true), 0.0);
          for (holeLoop in holeLoops)
            appendProfileLoop(profileXy, profileLoopCounts, profileLoopZ, normalizeLoopWinding(holeLoop, false), 0.0);
          opIndex = ops.length;
          ops.push(makeOp(FeatureGraphOpCode.EXTRUDE, FeatureGraphOpCode.NO_INPUT, FeatureGraphOpCode.NO_INPUT,
            ox, oy, oz, xDir.x, xDir.y, xDir.z, zDir.x, zDir.y, zDir.z, height, draftDeg, 0.0, 0.0, loopOffset,
            1 + holeLoops.length, 0, tag));

        case "revolve":
          final outerLoop = try readProfileLoop(fields, false, defaultCurveSegs, 'revolve "${f.id}"');
          final holeLoops:Array<Array<Pt2>> = [];
          final holesVal = fields.get("holes");
          if (holesVal != null) {
            if (holesVal is List(items)) {
              for (idx in 0...items.length) {
                holeLoops.push(try readHoleLoop(items[idx], defaultCurveSegs, 'revolve "${f.id}" holes[$idx]'));
              }
            } else {
              return Err('FeatureGraph revolve "${f.id}" holes must be a list of 2D point loops or shape descriptors');
            }
          }
          final angleDeg = try readOptionalAngleDeg(fields, ["angle", "angleDeg", "angle_deg"], 360.0,
            'revolve "${f.id}" angle');
          if (!Math.isFinite(angleDeg) || angleDeg <= 1e-6 || angleDeg > 360.0 + 1e-9) {
            return Err('FeatureGraph revolve "${f.id}" angle must be in (0, 360] degrees (got $angleDeg)');
          }
          final segs = readOptionalLength(fields, ["segments", "circularSegments", "circular_segments"]) ?? 0.0;
          final ox = readLength(fields, ["x", "ox", "origin_x"], 0.0);
          final oy = readLength(fields, ["y", "oy", "origin_y"], 0.0);
          final oz = readLength(fields, ["z", "oz", "origin_z"], 0.0);
          final axisDir = try readUnitVec3(fields, ["axis", "zAxis", "z_axis"], {x: 0.0, y: 0.0, z: 1.0},
            'revolve "${f.id}" axis');
          final hasXAxis = fields.exists("xAxis") || fields.exists("x_axis") || fields.exists("radialAxis")
            || fields.exists("radial_axis");
          final xDir = if (hasXAxis) {
            try readUnitVec3(fields, ["xAxis", "x_axis", "radialAxis", "radial_axis"], {x: 1.0, y: 0.0, z: 0.0},
              'revolve "${f.id}" xAxis');
          } else {
            {x: 0.0, y: 0.0, z: 0.0};
          };
          final loopOffset = profileLoopCounts.length;
          appendProfileLoop(profileXy, profileLoopCounts, profileLoopZ, normalizeLoopWinding(outerLoop, true), 0.0);
          for (holeLoop in holeLoops)
            appendProfileLoop(profileXy, profileLoopCounts, profileLoopZ, normalizeLoopWinding(holeLoop, false), 0.0);
          opIndex = ops.length;
          ops.push(makeOp(FeatureGraphOpCode.REVOLVE, FeatureGraphOpCode.NO_INPUT, FeatureGraphOpCode.NO_INPUT,
            ox, oy, oz, axisDir.x, axisDir.y, axisDir.z, xDir.x, xDir.y, xDir.z, angleDeg, segs, 0.0, 0.0,
            loopOffset, 1 + holeLoops.length, 0, tag));

        case "linear_pattern", "linearpattern", "linear-pattern":
          final srcId = readString(fields, ["source", "target"]);
          final srcIdx = srcId != null ? (idToOpIndex.get(srcId) ?? -1) : lastSolidIdx;
          if (srcIdx < 0) {
            return Err('FeatureGraph linear_pattern "${f.id}" missing source feature');
          }
          final count1 = try requireCount(fields, ["count", "count_x", "count1"], 'linear_pattern "${f.id}"');
          final count2 = try readOptionalCount(fields, ["count_y", "count2", "secondCount", "second_count", "rows"], 1,
            'linear_pattern "${f.id}"');
          if (count1 * count2 > FeatureGraphOpCode.MAX_PATTERN_INSTANCES) {
            return Err('FeatureGraph linear_pattern "${f.id}" total instances (${count1 * count2}) exceeds maximum ${FeatureGraphOpCode.MAX_PATTERN_INSTANCES}');
          }
          final step1 = try readLinearStep(fields, ["step", "step1", "delta"], ["direction"], ["spacing"],
            ["dx", "dy", "dz"], count1 > 1, 'linear_pattern "${f.id}" step');
          final step2 = try readLinearStep(fields, ["step2", "step_y"],
            ["direction2", "secondDirection", "second_direction"],
            ["spacing2", "secondSpacing", "second_spacing"], [], count2 > 1, 'linear_pattern "${f.id}" step2');
          final explicitOffset = try readRawVec3(fields, ["offset", "baseOffset", "base_offset"],
            {x: 0.0, y: 0.0, z: 0.0}, 'linear_pattern "${f.id}" offset');
          final centered = readBool(fields, ["centered", "centred"], false);
          final baseOffset = if (centered) {
            sub3(sub3(explicitOffset, scale3(step1, 0.5 * (count1 - 1))), scale3(step2, 0.5 * (count2 - 1)));
          } else {
            explicitOffset;
          };
          consumed.set(srcIdx, true);
          opIndex = ops.length;
          ops.push(makeOp(FeatureGraphOpCode.LINEAR_PATTERN, srcIdx, FeatureGraphOpCode.NO_INPUT,
            step1.x, step1.y, step1.z, step2.x, step2.y, step2.z, baseOffset.x, baseOffset.y, baseOffset.z,
            count1, count2, 0.0, 0.0, 0, 0, 0, tag));

        case "circular_pattern", "circularpattern", "circular-pattern", "polar_pattern":
          final srcId = readString(fields, ["source", "target"]);
          final srcIdx = srcId != null ? (idToOpIndex.get(srcId) ?? -1) : lastSolidIdx;
          if (srcIdx < 0) {
            return Err('FeatureGraph circular_pattern "${f.id}" missing source feature');
          }
          final count = try requireCount(fields, ["count"], 'circular_pattern "${f.id}"');
          final origin = if (fields.exists("origin")) {
            try readRawVec3(fields, ["origin"], {x: 0.0, y: 0.0, z: 0.0}, 'circular_pattern "${f.id}" origin');
          } else {
            {
              x: readLength(fields, ["x", "ox", "origin_x"], 0.0),
              y: readLength(fields, ["y", "oy", "origin_y"], 0.0),
              z: readLength(fields, ["z", "oz", "origin_z"], 0.0)
            };
          };
          final axisDir = try readUnitVec3(fields, ["axis"], {x: 0.0, y: 0.0, z: 1.0},
            'circular_pattern "${f.id}" axis');
          final angleDeg = try readOptionalAngleDeg(fields, ["angle", "angle_deg", "angleDeg", "span"], 360.0,
            'circular_pattern "${f.id}" angle');
          if (!Math.isFinite(angleDeg) || angleDeg <= 1e-6 || angleDeg > 360.0 + 1e-9) {
            return Err('FeatureGraph circular_pattern "${f.id}" angle must be in (0, 360] degrees (got $angleDeg)');
          }
          final startAngleDeg = try readOptionalAngleDeg(fields, ["startAngle", "start_angle", "start"], 0.0,
            'circular_pattern "${f.id}" startAngle');
          if (!Math.isFinite(startAngleDeg)) {
            return Err('FeatureGraph circular_pattern "${f.id}" startAngle must be finite');
          }
          final radius = readLength(fields, ["radius"], 0.0);
          if (!Math.isFinite(radius) || radius < 0.0) {
            return Err('FeatureGraph circular_pattern "${f.id}" radius must be finite and >= 0');
          }
          final hasRadial = fields.exists("radial");
          final radialDir = if (hasRadial) {
            try readUnitVec3(fields, ["radial"], {x: 1.0, y: 0.0, z: 0.0}, 'circular_pattern "${f.id}" radial');
          } else {
            {x: 0.0, y: 0.0, z: 0.0};
          };
          final orient = readBool(fields, ["orient"], true);
          final opFlags = orient ? 0 : FeatureGraphOpCode.FLAG_CIRCULAR_NO_ORIENT;
          consumed.set(srcIdx, true);
          opIndex = ops.length;
          ops.push(makeOp(FeatureGraphOpCode.CIRCULAR_PATTERN, srcIdx, FeatureGraphOpCode.NO_INPUT,
            origin.x, origin.y, origin.z, axisDir.x, axisDir.y, axisDir.z, radialDir.x, radialDir.y, radialDir.z,
            count, angleDeg, startAngleDeg, radius, 0, 0, opFlags, tag));

        default:
          return Err('FeatureGraph "$ownerLabel" has unsupported feature kind "${f.kind}"');
      }

      if (f.id != "") {
        idToOpIndex.set(f.id, opIndex);
      }
      lastSolidIdx = opIndex;
    }

    if (lastSolidIdx < 0) {
      return Err('FeatureGraph for "$ownerLabel" produced no solid feature');
    }

    var outputOpIndex = -1;
    if (explicitOutputId != null) {
      final resolvedOut = idToOpIndex.get(explicitOutputId);
      if (resolvedOut == null) {
        return Err('FeatureGraph "$ownerLabel" unknown output feature "$explicitOutputId"');
      }
      outputOpIndex = resolvedOut;
    }

    return Ok(new FeatureGraphProgramData(ops, profileXy, profileLoopCounts, profileLoopZ, pathXyz, pathPointCounts,
      outputOpIndex, idToOpIndex, consumed));
  }

  /** Build a single-box fallback program centered at `(cx, cy, cz)` with extents `(sx, sy, sz)`. */
  public static function fallbackBox(sx:Float, sy:Float, sz:Float, cx:Float, cy:Float,
      cz:Float):FeatureGraphProgramData {
    final op = makeOp(FeatureGraphOpCode.BOX, FeatureGraphOpCode.NO_INPUT, FeatureGraphOpCode.NO_INPUT,
      cx - sx * 0.5, cy - sy * 0.5, cz - sz * 0.5, sx, sy, sz, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0, 0, 0, "");
    return new FeatureGraphProgramData([op], [], [], [], [], [], -1, new Map(), new Map());
  }

  /** Serialize a `FeatureGraphProgramData` into canonical JSON wire fields for browser/Wasm/IPC consumers. */
  public static function toJsonFields(program:FeatureGraphProgramData):Array<JsonField> {
    final opsJson:Array<JsonValue> = [];
    for (op in program.ops) {
      opsJson.push(Object(JsonObject.of([
        new JsonField("opcode", Integer(Int64.ofInt(op.opcode))),
        new JsonField("flags", Integer(Int64.ofInt(op.flags))),
        new JsonField("target", Integer(Int64.ofInt(op.target))),
        new JsonField("tool", Integer(Int64.ofInt(op.tool))),
        new JsonField("a", List([jsonNum(op.ax), jsonNum(op.ay), jsonNum(op.az)])),
        new JsonField("b", List([jsonNum(op.bx), jsonNum(op.by), jsonNum(op.bz)])),
        new JsonField("c", List([jsonNum(op.cx), jsonNum(op.cy), jsonNum(op.cz)])),
        new JsonField("p0", jsonNum(op.p0)),
        new JsonField("p1", jsonNum(op.p1)),
        new JsonField("p2", jsonNum(op.p2)),
        new JsonField("p3", jsonNum(op.p3)),
        new JsonField("profileLoopOffset", Integer(Int64.ofInt(op.profileLoopOffset))),
        new JsonField("profileLoopCount", Integer(Int64.ofInt(op.profileLoopCount)))
      ])));
    }
    return [
      new JsonField("outputOpIndex", Integer(Int64.ofInt(program.outputOpIndex))),
      new JsonField("ops", List(opsJson)),
      new JsonField("profileXy", List([for (v in program.profileXy) jsonNum(v)])),
      new JsonField("profileLoopCounts", List([for (c in program.profileLoopCounts) Integer(Int64.ofInt(c))])),
      new JsonField("profileLoopZ", List([for (z in program.profileLoopZ) jsonNum(z)])),
      new JsonField("pathXyz", List([for (v in program.pathXyz) jsonNum(v)])),
      new JsonField("pathPointCounts", List([for (c in program.pathPointCounts) Integer(Int64.ofInt(c))]))
    ];
  }

  /** Serialize a `FeatureGraphProgramData` into a canonical JSON object value. */
  public static function toJson(program:FeatureGraphProgramData):JsonValue
    return Object(JsonObject.of(toJsonFields(program)));

  static function jsonNum(v:Float):JsonValue {
    final safe = Math.isFinite(v) ? v : 0.0;
    return Number(safe == 0.0 ? 0.0 : safe);
  }

  /**
   * Compute tight local-space AABB (in millimetres) for a `FeatureGraphProgramData`.
   *
   * Handles all opcodes (box, cylinder with exact perpendicular radius, sphere, extrude, revolve
   * with closed-form arc extrema, linear/circular patterns, translations, rigid transforms, and
   * booleans excluding subtracted `cut` tools).
   */
  public static function estimateBounds(program:FeatureGraphProgramData):Null<FeatureGraphBounds> {
    final opCount = program.ops.length;
    if (opCount == 0) return null;

    // Precompute starting vertex offset in `profileXy` for each loop.
    final loopOffsets:Array<Int> = [];
    var cursor = 0;
    for (count in program.profileLoopCounts) {
      loopOffsets.push(cursor);
      cursor += count;
    }

    final opBounds:Array<Null<FeatureGraphBounds>> = [];
    for (i in 0...opCount) {
      final op = program.ops[i];
      var b:Null<FeatureGraphBounds> = null;

      switch op.opcode {
        case FeatureGraphOpCode.BOX:
          if (op.bx > 0.0 && op.by > 0.0 && op.bz > 0.0) {
            b = makeFiniteBounds(op.ax, op.ay, op.az, op.ax + op.bx, op.ay + op.by, op.az + op.bz);
          }

        case FeatureGraphOpCode.CYLINDER:
          final r = op.p2;
          if (Math.isFinite(r) && r > 0.0 && Math.isFinite(op.p0) && Math.isFinite(op.p1)
            && Math.abs(op.p1 - op.p0) > 1e-9) {
            final axis = norm3({x: op.bx, y: op.by, z: op.bz});
            final p0x = op.ax + axis.x * op.p0;
            final p0y = op.ay + axis.y * op.p0;
            final p0z = op.az + axis.z * op.p0;
            final p1x = op.ax + axis.x * op.p1;
            final p1y = op.ay + axis.y * op.p1;
            final p1z = op.az + axis.z * op.p1;
            final rx = r * Math.sqrt(Math.max(0.0, 1.0 - axis.x * axis.x));
            final ry = r * Math.sqrt(Math.max(0.0, 1.0 - axis.y * axis.y));
            final rz = r * Math.sqrt(Math.max(0.0, 1.0 - axis.z * axis.z));
            b = makeFiniteBounds(Math.min(p0x, p1x) - rx, Math.min(p0y, p1y) - ry, Math.min(p0z, p1z) - rz,
              Math.max(p0x, p1x) + rx, Math.max(p0y, p1y) + ry, Math.max(p0z, p1z) + rz);
          }

        case FeatureGraphOpCode.SPHERE:
          final r = op.p0;
          if (Math.isFinite(r) && r > 0.0) {
            b = makeFiniteBounds(op.ax - r, op.ay - r, op.az - r, op.ax + r, op.ay + r, op.az + r);
          }

        case FeatureGraphOpCode.HOLE, FeatureGraphOpCode.CUT, FeatureGraphOpCode.FILLET,
          FeatureGraphOpCode.CHAMFER:
          if (op.target >= 0 && op.target < i) b = opBounds[op.target];

        case FeatureGraphOpCode.FUSE:
          final tb = (op.target >= 0 && op.target < i) ? opBounds[op.target] : null;
          final sb = (op.tool >= 0 && op.tool < i) ? opBounds[op.tool] : null;
          b = unionBounds(tb, sb);

        case FeatureGraphOpCode.COMMON:
          final tb = (op.target >= 0 && op.target < i) ? opBounds[op.target] : null;
          final sb = (op.tool >= 0 && op.tool < i) ? opBounds[op.tool] : null;
          if (tb != null && sb != null) {
            final ix0 = Math.max(tb.minX, sb.minX);
            final iy0 = Math.max(tb.minY, sb.minY);
            final iz0 = Math.max(tb.minZ, sb.minZ);
            final ix1 = Math.min(tb.maxX, sb.maxX);
            final iy1 = Math.min(tb.maxY, sb.maxY);
            final iz1 = Math.min(tb.maxZ, sb.maxZ);
            b = (ix1 > ix0 && iy1 > iy0 && iz1 > iz0)
              ? new FeatureGraphBounds(ix0, iy0, iz0, ix1, iy1, iz1)
              : tb;
          } else {
            b = tb ?? sb;
          }

        case FeatureGraphOpCode.TRANSLATE:
          if (op.target >= 0 && op.target < i) {
            final tb = opBounds[op.target];
            if (tb != null) {
              b = makeFiniteBounds(tb.minX + op.ax, tb.minY + op.ay, tb.minZ + op.az,
                tb.maxX + op.ax, tb.maxY + op.ay, tb.maxZ + op.az);
            }
          }

        case FeatureGraphOpCode.TRANSFORM:
          if (op.target >= 0 && op.target < i) {
            final tb = opBounds[op.target];
            if (tb != null) {
              final frame = buildFrame({x: op.cx, y: op.cy, z: op.cz}, {x: op.bx, y: op.by, z: op.bz});
              final xf:RigidTransform3 = {
                rx: frame.dx,
                ry: frame.dy,
                rz: frame.dz,
                t: {x: op.ax, y: op.ay, z: op.az}
              };
              b = transformBounds(tb, xf);
            }
          }

        case FeatureGraphOpCode.EXTRUDE:
          if (op.profileLoopCount > 0 && op.profileLoopOffset >= 0
            && op.profileLoopOffset < program.profileLoopCounts.length) {
            final vertCount = program.profileLoopCounts[op.profileLoopOffset];
            final baseVert = loopOffsets[op.profileLoopOffset];
            if (vertCount >= 3 && (baseVert + vertCount) * 2 <= program.profileXy.length) {
              final frame = buildFrame({x: op.cx, y: op.cy, z: op.cz}, {x: op.bx, y: op.by, z: op.bz});
              final h = op.p0;
              final baseLoop:Array<Pt2> = [];
              for (v in 0...vertCount) {
                baseLoop.push({
                  x: program.profileXy[(baseVert + v) * 2],
                  y: program.profileXy[(baseVert + v) * 2 + 1]
                });
              }
              final topLoop:Array<Pt2> = if (Math.isFinite(op.p1) && Math.abs(op.p1) > 1e-12
                && Math.abs(op.p1) < 85.0) {
                  final signedOff = -Math.abs(h) * Math.tan(op.p1 * (Math.PI / 180.0));
                  offsetPolygonLoop2D(baseLoop, signedOff) ?? baseLoop;
                } else {
                baseLoop;
              };
              var acc:Null<FeatureGraphBounds> = null;
              for (v in 0...vertCount) {
                final bu = baseLoop[v].x;
                final bw = baseLoop[v].y;
                acc = expandPoint(acc, op.ax + frame.dx.x * bu + frame.dy.x * bw,
                  op.ay + frame.dx.y * bu + frame.dy.y * bw, op.az + frame.dx.z * bu + frame.dy.z * bw);
                final tu = topLoop[v].x;
                final tw = topLoop[v].y;
                acc = expandPoint(acc, op.ax + frame.dx.x * tu + frame.dy.x * tw + frame.dz.x * h,
                  op.ay + frame.dx.y * tu + frame.dy.y * tw + frame.dz.y * h,
                  op.az + frame.dx.z * tu + frame.dy.z * tw + frame.dz.z * h);
              }
              b = acc;
            }
          }

        case FeatureGraphOpCode.REVOLVE:
          if (op.profileLoopCount > 0 && op.profileLoopOffset >= 0
            && op.profileLoopOffset < program.profileLoopCounts.length) {
            final vertCount = program.profileLoopCounts[op.profileLoopOffset];
            final baseVert = loopOffsets[op.profileLoopOffset];
            if (vertCount >= 3 && (baseVert + vertCount) * 2 <= program.profileXy.length) {
              final optX:Null<Vec3> = (op.cx * op.cx + op.cy * op.cy + op.cz * op.cz > 1e-24)
                ? {x: op.cx, y: op.cy, z: op.cz}
                : null;
              final frame = buildFrame({x: op.bx, y: op.by, z: op.bz}, optX);
              final angleDeg = op.p0;
              final fullCircle = angleDeg >= 360.0 - 1e-6;
              final angleRad = angleDeg * (Math.PI / 180.0);
              final rxFactor = Math.sqrt(Math.max(0.0, 1.0 - frame.dz.x * frame.dz.x));
              final ryFactor = Math.sqrt(Math.max(0.0, 1.0 - frame.dz.y * frame.dz.y));
              final rzFactor = Math.sqrt(Math.max(0.0, 1.0 - frame.dz.z * frame.dz.z));
              var acc:Null<FeatureGraphBounds> = null;
              for (v in 0...vertCount) {
                final r = program.profileXy[(baseVert + v) * 2];
                final z = program.profileXy[(baseVert + v) * 2 + 1];
                final cx = op.ax + frame.dz.x * z;
                final cy = op.ay + frame.dz.y * z;
                final cz = op.az + frame.dz.z * z;
                if (r <= 1e-12) {
                  acc = expandPoint(acc, cx, cy, cz);
                } else if (fullCircle) {
                  acc = unionBounds(acc, makeFiniteBounds(cx - r * rxFactor, cy - r * ryFactor, cz - r * rzFactor,
                    cx + r * rxFactor, cy + r * ryFactor, cz + r * rzFactor));
                } else {
                  acc = expandArcBounds(acc, cx, cy, cz, frame.dx, frame.dy, r, angleRad);
                }
              }
              b = acc;
            }
          }

        case FeatureGraphOpCode.LINEAR_PATTERN:
          if (op.target >= 0 && op.target < i) {
            final tb = opBounds[op.target];
            if (tb != null) {
              final r1 = Math.round(op.p0);
              final r2 = Math.round(op.p1);
              final c1 = r1 > 1 ? r1 : 1;
              final c2 = r2 > 1 ? r2 : 1;
              final corners = [
                {i: 0, j: 0},
                {i: c1 - 1, j: 0},
                {i: 0, j: c2 - 1},
                {i: c1 - 1, j: c2 - 1}
              ];
              var acc:Null<FeatureGraphBounds> = null;
              for (c in corners) {
                final dx = op.cx + op.ax * c.i + op.bx * c.j;
                final dy = op.cy + op.ay * c.i + op.by * c.j;
                final dz = op.cz + op.az * c.i + op.bz * c.j;
                acc = unionBounds(acc, makeFiniteBounds(tb.minX + dx, tb.minY + dy, tb.minZ + dz,
                  tb.maxX + dx, tb.maxY + dy, tb.maxZ + dz));
              }
              b = acc;
            }
          }

        case FeatureGraphOpCode.CIRCULAR_PATTERN:
          if (op.target >= 0 && op.target < i) {
            final tb = opBounds[op.target];
            if (tb != null) {
              final rc = Math.round(op.p0);
              final count = rc > 1 ? rc : 1;
              final unitAxis = norm3({x: op.bx, y: op.by, z: op.bz});
              final unitRadial = resolveCircularPatternRadial(unitAxis, {x: op.cx, y: op.cy, z: op.cz});
              final stepDeg = computeCircularPatternStepDeg(count, op.p1);
              final startDeg = op.p2;
              final radius = op.p3;
              final orient = (op.flags & FeatureGraphOpCode.FLAG_CIRCULAR_NO_ORIENT) == 0;
              final origin:Vec3 = {x: op.ax, y: op.ay, z: op.az};
              var acc:Null<FeatureGraphBounds> = null;
              for (k in 0...count) {
                final angRad = (startDeg + stepDeg * k) * (Math.PI / 180.0);
                final xf = computeCircularPatternInstanceTransform(origin, unitAxis, unitRadial, angRad, radius,
                  orient);
                acc = unionBounds(acc, transformBounds(tb, xf));
              }
              b = acc;
            }
          }

        case FeatureGraphOpCode.LOFT:
          if (op.profileLoopCount >= 2 && op.profileLoopOffset >= 0
            && op.profileLoopOffset + op.profileLoopCount <= program.profileLoopCounts.length
            && op.profileLoopOffset + op.profileLoopCount <= program.profileLoopZ.length) {
            final frame = buildFrame({x: op.cx, y: op.cy, z: op.cz}, {x: op.bx, y: op.by, z: op.bz});
            var acc:Null<FeatureGraphBounds> = null;
            for (l in 0...op.profileLoopCount) {
              final loopIdx = op.profileLoopOffset + l;
              final vertCount = program.profileLoopCounts[loopIdx];
              final baseVert = loopOffsets[loopIdx];
              final z = program.profileLoopZ[loopIdx];
              if (vertCount < 3 || (baseVert + vertCount) * 2 > program.profileXy.length || !Math.isFinite(z)) continue;
              for (v in 0...vertCount) {
                final u = program.profileXy[(baseVert + v) * 2];
                final w = program.profileXy[(baseVert + v) * 2 + 1];
                final px = op.ax + frame.dx.x * u + frame.dy.x * w + frame.dz.x * z;
                final py = op.ay + frame.dx.y * u + frame.dy.y * w + frame.dz.y * z;
                final pz = op.az + frame.dx.z * u + frame.dy.z * w + frame.dz.z * z;
                acc = expandPoint(acc, px, py, pz);
              }
            }
            b = acc;
          }

        case FeatureGraphOpCode.SWEEP:
          if (op.profileLoopCount > 0 && op.profileLoopOffset >= 0
            && op.profileLoopOffset < program.profileLoopCounts.length) {
            final vertCount = program.profileLoopCounts[op.profileLoopOffset];
            final baseVert = loopOffsets[op.profileLoopOffset];
            final pathOff = Math.round(op.p0);
            final pathCnt = Math.round(op.p1);
            final closed = (op.flags & FeatureGraphOpCode.FLAG_SWEEP_CLOSED) != 0;
            if (vertCount >= 3 && (baseVert + vertCount) * 2 <= program.profileXy.length && pathOff >= 0
              && pathCnt >= (closed ? 3 : 2) && (pathOff + pathCnt) * 3 <= program.pathXyz.length) {
              final pts:Array<Vec3> = [];
              for (k in 0...pathCnt) {
                final idx = (pathOff + k) * 3;
                pts.push({
                  x: program.pathXyz[idx],
                  y: program.pathXyz[idx + 1],
                  z: program.pathXyz[idx + 2]
                });
              }
              final optX:Null<Vec3> = (op.ax * op.ax + op.ay * op.ay + op.az * op.az > 1e-24)
                ? {x: op.ax, y: op.ay, z: op.az}
                : null;
              final frames = computeSweepFrames(pts, optX, closed);
              var acc:Null<FeatureGraphBounds> = null;
              for (fr in frames) {
                for (v in 0...vertCount) {
                  final u = program.profileXy[(baseVert + v) * 2];
                  final w = program.profileXy[(baseVert + v) * 2 + 1];
                  acc = expandPoint(acc, fr.origin.x + fr.xAxis.x * u + fr.yAxis.x * w,
                    fr.origin.y + fr.xAxis.y * u + fr.yAxis.y * w, fr.origin.z + fr.xAxis.z * u + fr.yAxis.z * w);
                }
              }
              b = acc;
            }
          }

        case FeatureGraphOpCode.SHELL:
          if (op.target >= 0 && op.target < i) {
            final tb = opBounds[op.target];
            if (tb != null) {
              if ((op.flags & FeatureGraphOpCode.FLAG_SHELL_OUTWARD) != 0 && Math.isFinite(op.p0) && op.p0 > 0.0) {
                b = makeFiniteBounds(tb.minX - op.p0, tb.minY - op.p0, tb.minZ - op.p0, tb.maxX + op.p0,
                  tb.maxY + op.p0, tb.maxZ + op.p0);
              } else {
                b = tb;
              }
            }
          }

        case FeatureGraphOpCode.MIRROR:
          if (op.target >= 0 && op.target < i) {
            final tb = opBounds[op.target];
            if (tb != null) {
              final unitN = norm3({x: op.bx, y: op.by, z: op.bz});
              final reflected = mirrorBounds(tb, {x: op.ax, y: op.ay, z: op.az}, unitN);
              b = (op.flags & FeatureGraphOpCode.FLAG_MIRROR_KEEP_ORIGINAL) != 0
                ? unionBounds(tb, reflected)
                : reflected;
            }
          }

        case FeatureGraphOpCode.DRAFT:
          if (op.target >= 0 && op.target < i) {
            final tb = opBounds[op.target];
            if (tb != null) {
              if (Math.isFinite(op.p0) && Math.abs(op.p0) < 85.0) {
                final unitPull = norm3({x: op.bx, y: op.by, z: op.bz});
                final tAng = Math.tan(op.p0 * (Math.PI / 180.0));
                final xs = [tb.minX, tb.maxX];
                final ys = [tb.minY, tb.maxY];
                final zs = [tb.minZ, tb.maxZ];
                var dMin = 0.0;
                var dMax = 0.0;
                var init = false;
                for (x in xs) {
                  for (y in ys) {
                    for (z in zs) {
                      final d = (x - op.ax) * unitPull.x + (y - op.ay) * unitPull.y + (z - op.az) * unitPull.z;
                      if (!init) {
                        dMin = d;
                        dMax = d;
                        init = true;
                      } else {
                        if (d < dMin) dMin = d;
                        if (d > dMax) dMax = d;
                      }
                    }
                  }
                }
                final grow = Math.max(0.0, Math.max(-dMin * tAng, -dMax * tAng));
                if (grow > 1e-12) {
                  final gx = grow * Math.sqrt(Math.max(0.0, 1.0 - unitPull.x * unitPull.x));
                  final gy = grow * Math.sqrt(Math.max(0.0, 1.0 - unitPull.y * unitPull.y));
                  final gz = grow * Math.sqrt(Math.max(0.0, 1.0 - unitPull.z * unitPull.z));
                  b = makeFiniteBounds(tb.minX - gx, tb.minY - gy, tb.minZ - gz,
                    tb.maxX + gx, tb.maxY + gy, tb.maxZ + gz);
                } else {
                  b = tb;
                }
              } else {
                b = tb;
              }
            }
          }

        case FeatureGraphOpCode.RIB:
          var ribBounds:Null<FeatureGraphBounds> = null;
          if (op.profileLoopCount > 0 && op.profileLoopOffset >= 0
            && op.profileLoopOffset < program.profileLoopCounts.length) {
            final vertCount = program.profileLoopCounts[op.profileLoopOffset];
            final baseVert = loopOffsets[op.profileLoopOffset];
            final openWeb = (op.flags & FeatureGraphOpCode.RIB_FLAG_OPEN_WEB) != 0;
            final sidePos = (op.flags & FeatureGraphOpCode.RIB_FLAG_SIDE_POSITIVE) != 0;
            final sideNeg = (op.flags & FeatureGraphOpCode.RIB_FLAG_SIDE_NEGATIVE) != 0;
            if (vertCount >= (openWeb ? 2 : 3) && (baseVert + vertCount) * 2 <= program.profileXy.length) {
              final rawPts:Array<Pt2> = [];
              for (v in 0...vertCount) {
                rawPts.push({
                  x: program.profileXy[(baseVert + v) * 2],
                  y: program.profileXy[(baseVert + v) * 2 + 1]
                });
              }
              final baseLoop:Null<Array<Pt2>> = if (openWeb) {
                final leftOff = sidePos ? op.p0 : (sideNeg ? 0.0 : op.p0 * 0.5);
                final rightOff = sideNeg ? op.p0 : (sidePos ? 0.0 : op.p0 * 0.5);
                thickenOpenPolyline2D(rawPts, leftOff, rightOff);
              } else {
                rawPts;
              };
              if (baseLoop != null && baseLoop.length >= 3) {
                final frame = buildFrame({x: op.cx, y: op.cy, z: op.cz}, {x: op.bx, y: op.by, z: op.bz});
                final h = if (openWeb) {
                  op.p1;
                } else if (sidePos) {
                  op.p0;
                } else if (sideNeg) {
                  -op.p0;
                } else {
                  op.p0;
                };
                final zShift = (!openWeb && !sidePos && !sideNeg) ? -op.p0 * 0.5 : 0.0;
                final ox = op.ax + frame.dz.x * zShift;
                final oy = op.ay + frame.dz.y * zShift;
                final oz = op.az + frame.dz.z * zShift;
                final topLoop:Array<Pt2> = if (Math.isFinite(op.p2) && Math.abs(op.p2) > 1e-12
                  && Math.abs(op.p2) < 85.0) {
                    final signedOff = -Math.abs(h) * Math.tan(op.p2 * (Math.PI / 180.0));
                    offsetPolygonLoop2D(baseLoop, signedOff) ?? baseLoop;
                  } else {
                  baseLoop;
                };
                var acc:Null<FeatureGraphBounds> = null;
                for (v in 0...baseLoop.length) {
                  final bu = baseLoop[v].x;
                  final bw = baseLoop[v].y;
                  acc = expandPoint(acc, ox + frame.dx.x * bu + frame.dy.x * bw,
                    oy + frame.dx.y * bu + frame.dy.y * bw, oz + frame.dx.z * bu + frame.dy.z * bw);
                  final tu = topLoop[v].x;
                  final tw = topLoop[v].y;
                  acc = expandPoint(acc, ox + frame.dx.x * tu + frame.dy.x * tw + frame.dz.x * h,
                    oy + frame.dx.y * tu + frame.dy.y * tw + frame.dz.y * h,
                    oz + frame.dx.z * tu + frame.dy.z * tw + frame.dz.z * h);
                }
                ribBounds = acc;
              }
            }
          }
          final targetBounds = (op.target >= 0 && op.target < i) ? opBounds[op.target] : null;
          b = unionBounds(targetBounds, ribBounds);

        default:
      }

      opBounds.push(b);
    }

    if (program.outputOpIndex >= 0 && program.outputOpIndex < opCount) {
      return opBounds[program.outputOpIndex];
    }

    var total:Null<FeatureGraphBounds> = null;
    for (i in 0...opCount) {
      if (!program.consumed.exists(i)) {
        total = unionBounds(total, opBounds[i]);
      }
    }
    return total;
  }

  /** Deterministic CCW tessellation for `[x, y, bulge]` polyline/arc loops. */
  public static function tessellateBulgeLoop(rawPts:Array<{x:Float, y:Float, bulge:Float}>,
      segs:Int = FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS):Array<{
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
      segs:Int = FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS):Array<{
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
      segs:Int = FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS):Array<{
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
      segs:Int = FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS):Array<{
        x:Float,
        y:Float
      }> {
    var n = ((segs + 3) >> 2) * 4;
    if (n < 8) n = 8;
    final pts:Array<{x:Float, y:Float}> = [];
    for (k in 0...n) {
      final ang = 2.0 * Math.PI * k / n;
      pts.push({x: radius * Math.cos(ang), y: radius * Math.sin(ang)});
    }
    return pts;
  }

  /** Signed 2D shoelace area (`> 0` for CCW, `< 0` for CW). */
  public static function signedArea2D(pts:Array<{x:Float, y:Float}>):Float {
    var sum = 0.0;
    final n = pts.length;
    for (i in 0...n) {
      final a = pts[i];
      final b = pts[(i + 1) % n];
      sum += a.x * b.y - b.x * a.y;
    }
    return 0.5 * sum;
  }

  /** Normalize 2D loop winding to CCW (`wantCcw = true`) or CW (`wantCcw = false`). */
  public static function normalizeLoopWinding(pts:Array<{x:Float, y:Float}>,
      wantCcw:Bool):Array<{x:Float, y:Float}> {
    final area = signedArea2D(pts);
    final reverse = wantCcw ? (area < 0.0) : (area > 0.0);
    if (!reverse) return pts;
    final out:Array<{x:Float, y:Float}> = [];
    var i = pts.length - 1;
    while (i >= 0) {
      out.push(pts[i]);
      i--;
    }
    return out;
  }

  /**
   * Generate a deterministic parametric 3D helical polyline spine (constant or tapered conical
   * radius, right-handed or left-handed, arbitrary 3D axis & start angle) for `CAD_FEATURE_OP_SWEEP`.
   */
  public static function generateHelixPath(originX:Float, originY:Float, originZ:Float, axisX:Float, axisY:Float,
      axisZ:Float, radius:Float, endRadius:Float, height:Float, turns:Float, startAngleDeg:Float = 0.0,
      leftHanded:Bool = false, segmentsPerTurn:Int = FeatureGraphOpCode.DEFAULT_HELIX_SEGMENTS_PER_TURN,
      ?xAxisX:Float, ?xAxisY:Float, ?xAxisZ:Float):Result<{
        points:Array<{x:Float, y:Float, z:Float}>,
        initialXAxis:{x:Float, y:Float, z:Float}
      }, String> {
    if (!Math.isFinite(originX) || !Math.isFinite(originY) || !Math.isFinite(originZ)) {
      return Err("helix origin must be finite");
    }
    if (!Math.isFinite(axisX) || !Math.isFinite(axisY) || !Math.isFinite(axisZ)
      || (axisX * axisX + axisY * axisY + axisZ * axisZ) <= 1e-24) {
      return Err("helix axis must be finite and nonzero");
    }
    if (!Math.isFinite(radius) || radius <= 1e-6 || !Math.isFinite(endRadius) || endRadius <= 1e-6) {
      return Err("helix radius and endRadius must be finite and positive");
    }
    if (!Math.isFinite(height) || height <= 1e-6 || !Math.isFinite(turns) || turns <= 1e-6) {
      return Err("helix height and turns must be finite and positive");
    }
    if (!Math.isFinite(startAngleDeg)) {
      return Err("helix startAngleDeg must be finite");
    }
    var segs = segmentsPerTurn;
    if (segs < FeatureGraphOpCode.MIN_HELIX_SEGMENTS_PER_TURN)
      segs = FeatureGraphOpCode.MIN_HELIX_SEGMENTS_PER_TURN;
    if (segs > FeatureGraphOpCode.MAX_HELIX_SEGMENTS_PER_TURN)
      segs = FeatureGraphOpCode.MAX_HELIX_SEGMENTS_PER_TURN;

    var totalSteps = Math.ceil(turns * segs);
    if (totalSteps < 2) totalSteps = 2;
    final pointCount = totalSteps + 1;
    if (pointCount > FeatureGraphOpCode.MAX_SWEEP_PATH_POINTS) {
      return Err('helix path requires $pointCount points, exceeding maximum ${FeatureGraphOpCode.MAX_SWEEP_PATH_POINTS} (reduce turns or segmentsPerTurn)');
    }

    final optX:Null<Vec3> = if (xAxisX != null && xAxisY != null && xAxisZ != null) {
      if (!Math.isFinite(xAxisX) || !Math.isFinite(xAxisY) || !Math.isFinite(xAxisZ)
        || (xAxisX * xAxisX + xAxisY * xAxisY + xAxisZ * xAxisZ) <= 1e-24) {
        return Err("helix xAxis must be finite and nonzero");
      }
      {x: xAxisX, y: xAxisY, z: xAxisZ};
    } else {
      null;
    };
    final frame = buildFrame({x: axisX, y: axisY, z: axisZ}, optX);
    final startRad = startAngleDeg * (Math.PI / 180.0);
    final handedSign = leftHanded ? -1.0 : 1.0;
    final totalAngle = handedSign * 2.0 * Math.PI * turns;

    final pts:Array<{x:Float, y:Float, z:Float}> = [];
    for (k in 0...pointCount) {
      final u = k / totalSteps;
      final theta = startRad + totalAngle * u;
      final r = radius + (endRadius - radius) * u;
      final z = height * u;
      final ct = Math.cos(theta);
      final st = Math.sin(theta);
      final lx = r * ct;
      final ly = r * st;
      pts.push({
        x: originX + frame.dx.x * lx + frame.dy.x * ly + frame.dz.x * z,
        y: originY + frame.dx.y * lx + frame.dy.y * ly + frame.dz.y * z,
        z: originZ + frame.dx.z * lx + frame.dy.z * ly + frame.dz.z * z
      });
    }

    final c0 = Math.cos(startRad);
    final s0 = Math.sin(startRad);
    final rad0 = norm3({
      x: frame.dx.x * c0 + frame.dy.x * s0,
      y: frame.dx.y * c0 + frame.dy.y * s0,
      z: frame.dx.z * c0 + frame.dy.z * s0
    });
    return Ok({points: pts, initialXAxis: {x: rad0.x, y: rad0.y, z: rad0.z}});
  }

  /**
   * Thicken an open 2D polyline (`>= 2` vertices) into a closed CCW mitered polygon strip,
   * matching `cadkit::thicken_open_polyline_2d` in `feature_graph_common.cpp`.
   */
  public static function thickenOpenPolyline2D(polyline:Array<{x:Float, y:Float}>, leftOffset:Float,
      rightOffset:Float):Null<Array<{
        x:Float,
        y:Float
      }>> {
    final m = polyline.length;
    if (m < 2 || !Math.isFinite(leftOffset) || !Math.isFinite(rightOffset) || leftOffset < 0.0 || rightOffset < 0.0
      || (leftOffset + rightOffset) <= 1e-9) {
      return null;
    }
    final segCount = m - 1;
    final tangents:Array<Pt2> = [];
    final leftNormals:Array<Pt2> = [];
    for (k in 0...segCount) {
      final dx = polyline[k + 1].x - polyline[k].x;
      final dy = polyline[k + 1].y - polyline[k].y;
      final len = Math.sqrt(dx * dx + dy * dy);
      if (!Math.isFinite(len) || len <= 1e-9) return null;
      final tx = dx / len;
      final ty = dy / len;
      tangents.push({x: tx, y: ty});
      leftNormals.push({x: -ty, y: tx});
    }
    for (k in 1...segCount) {
      final dotT = tangents[k - 1].x * tangents[k].x + tangents[k - 1].y * tangents[k].y;
      if (!Math.isFinite(dotT) || dotT <= -0.999) return null;
    }

    final leftRail:Array<Pt2> = [
      {
        x: polyline[0].x + leftNormals[0].x * leftOffset,
        y: polyline[0].y + leftNormals[0].y * leftOffset
      }
    ];
    final rightRail:Array<Pt2> = [
      {
        x: polyline[0].x - leftNormals[0].x * rightOffset,
        y: polyline[0].y - leftNormals[0].y * rightOffset
      }
    ];

    for (k in 1...(m - 1)) {
      final n0 = leftNormals[k - 1];
      final n1 = leftNormals[k];
      final dotN = Math.max(-1.0, Math.min(1.0, n0.x * n1.x + n0.y * n1.y));
      final denom = 1.0 + dotN;
      if (!Math.isFinite(denom) || denom <= 1e-4) return null;
      final bx = n0.x + n1.x;
      final by = n0.y + n1.y;
      final cosHalf = Math.sqrt(Math.max(0.0, 0.5 * denom));
      final crossT = tangents[k - 1].x * tangents[k].y - tangents[k - 1].y * tangents[k].x;

      if (leftOffset <= 1e-12) {
        leftRail.push(polyline[k]);
      } else if (cosHalf < 0.25 && crossT < 0.0) {
        leftRail.push({x: polyline[k].x + n0.x * leftOffset, y: polyline[k].y + n0.y * leftOffset});
        leftRail.push({x: polyline[k].x + n1.x * leftOffset, y: polyline[k].y + n1.y * leftOffset});
      } else {
        leftRail.push({x: polyline[k].x + leftOffset * bx / denom, y: polyline[k].y + leftOffset * by / denom});
      }

      if (rightOffset <= 1e-12) {
        rightRail.push(polyline[k]);
      } else if (cosHalf < 0.25 && crossT > 0.0) {
        rightRail.push({x: polyline[k].x - n0.x * rightOffset, y: polyline[k].y - n0.y * rightOffset});
        rightRail.push({x: polyline[k].x - n1.x * rightOffset, y: polyline[k].y - n1.y * rightOffset});
      } else {
        rightRail.push({x: polyline[k].x - rightOffset * bx / denom, y: polyline[k].y - rightOffset * by / denom});
      }
    }

    final nLast = leftNormals[segCount - 1];
    leftRail.push({
      x: polyline[m - 1].x + nLast.x * leftOffset,
      y: polyline[m - 1].y + nLast.y * leftOffset
    });
    rightRail.push({
      x: polyline[m - 1].x - nLast.x * rightOffset,
      y: polyline[m - 1].y - nLast.y * rightOffset
    });

    final out:Array<{x:Float, y:Float}> = [];
    for (pt in rightRail) out.push(pt);
    var idx = leftRail.length - 1;
    while (idx >= 0) {
      out.push(leftRail[idx]);
      idx--;
    }
    return out.length >= 4 && signedArea2D(out) > 1e-12 ? out : null;
  }

  static function makeOp(opcode:Int, target:Int, tool:Int, ax:Float, ay:Float, az:Float, bx:Float, by:Float, bz:Float,
      cx:Float, cy:Float, cz:Float, p0:Float, p1:Float, p2:Float, p3:Float, profileLoopOffset:Int,
      profileLoopCount:Int, flags:Int, tag:String):FeatureGraphOpData {
    return new FeatureGraphOpData(opcode, flags, target, tool, ax, ay, az, bx, by, bz, cx, cy, cz, p0, p1, p2, p3,
      profileLoopOffset, profileLoopCount, tag);
  }

  static function boxAlignStart(size:Float, align:String):Result<Float, String> {
    return switch align {
      case "min": Ok(0.0);
      case "centre": Ok(-size * 0.5);
      case "max": Ok(-size);
      default: Err('unknown block alignment: $align');
    };
  }

  static function packBoxOp(fields:Map<String, Value>, owner:String, tag:String):Result<FeatureGraphOpData, String> {
    final sx = try requireLength(fields, ["x", "width"], owner);
    final sy = try requireLength(fields, ["y", "depth"], owner);
    final sz = try requireLength(fields, ["z", "height", "length"], owner);
    if (!(sx > 0.0 && sy > 0.0 && sz > 0.0)) {
      return Err('$owner needs positive sizes: $sx x $sy x $sz');
    }
    final align = readStringList(fields, ["align"]) ?? ["centre", "centre", "min"];
    if (align.length != 3) return Err('$owner needs one alignment per axis');
    final startX = try boxAlignStart(sx, align[0]);
    final startY = try boxAlignStart(sy, align[1]);
    final startZ = try boxAlignStart(sz, align[2]);
    final ox = readLength(fields, ["ox", "origin_x", "cx"], 0.0);
    final oy = readLength(fields, ["oy", "origin_y", "cy"], 0.0);
    final oz = readLength(fields, ["oz", "origin_z", "cz", "zMin"], 0.0);
    return Ok(makeOp(FeatureGraphOpCode.BOX, FeatureGraphOpCode.NO_INPUT, FeatureGraphOpCode.NO_INPUT,
      startX + ox, startY + oy, startZ + oz, sx, sy, sz, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0, 0, 0, tag));
  }

  static function appendProfileLoop(profileXy:Array<Float>, profileLoopCounts:Array<Int>,
      profileLoopZ:Array<Float>, pts:Array<Pt2>, z:Float):Void {
    profileLoopCounts.push(pts.length);
    profileLoopZ.push(z);
    for (pt in pts) {
      profileXy.push(pt.x);
      profileXy.push(pt.y);
    }
  }

  static function parseEdgeSelectorToken(raw:String, owner:String):Result<Int, String> {
    return switch raw.trim().toLowerCase() {
      case "", "all": Ok(FeatureGraphOpCode.EDGE_SELECT_ALL);
      case "top": Ok(FeatureGraphOpCode.EDGE_SELECT_TOP);
      case "bottom": Ok(FeatureGraphOpCode.EDGE_SELECT_BOTTOM);
      case "vertical": Ok(FeatureGraphOpCode.EDGE_SELECT_VERTICAL);
      case "top_bottom", "top-bottom", "ends":
        Ok(FeatureGraphOpCode.EDGE_SELECT_TOP | FeatureGraphOpCode.EDGE_SELECT_BOTTOM);
      case other:
        Err('$owner unknown edge selector "$other" (expected all, top, bottom, vertical, or top_bottom)');
    };
  }

  static function readEdgeSelectorFlags(fields:Map<String, Value>, owner:String):Result<Int, String> {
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

  static function parseFaceSelectorToken(raw:String, owner:String):Result<Int, String> {
    return switch raw.trim().toLowerCase() {
      case "", "none", "closed": Ok(FeatureGraphOpCode.FACE_SELECT_NONE);
      case "top", "+z": Ok(FeatureGraphOpCode.FACE_SELECT_TOP);
      case "bottom", "-z": Ok(FeatureGraphOpCode.FACE_SELECT_BOTTOM);
      case "front", "-y": Ok(FeatureGraphOpCode.FACE_SELECT_FRONT);
      case "back", "+y": Ok(FeatureGraphOpCode.FACE_SELECT_BACK);
      case "left", "-x": Ok(FeatureGraphOpCode.FACE_SELECT_LEFT);
      case "right", "+x": Ok(FeatureGraphOpCode.FACE_SELECT_RIGHT);
      case "top_bottom", "top-bottom", "ends":
        Ok(FeatureGraphOpCode.FACE_SELECT_TOP | FeatureGraphOpCode.FACE_SELECT_BOTTOM);
      case other:
        Err('$owner unknown face selector "$other" (expected none, top, bottom, front, back, left, right, or top_bottom)');
    };
  }

  static function readFaceSelectorFlags(fields:Map<String, Value>, owner:String):Result<Int, String> {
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

  static function readSweepPath3D(fields:Map<String, Value>, closed:Bool, defaultSegs:Int,
      owner:String):Result<Array<Vec3>, String> {
    final pathVal = fields.get("path");
    final items = switch pathVal {
      case List(arr): arr;
      default: return Err('$owner requires a path list of 3D [x, y, z] waypoints');
    };
    final defaultBendRadius = readOptionalLength(fields, ["bendRadius", "bend_radius"]) ?? 0.0;
    if (!Math.isFinite(defaultBendRadius) || defaultBendRadius < 0.0) {
      return Err('$owner bendRadius must be finite and >= 0');
    }
    final rawPts:Array<{pt:Vec3, radius:Float, segs:Int}> = [];
    for (idx in 0...items.length) {
      switch items[idx] {
        case List(coords) if (coords.length == 3):
          final pt = try decodeVec3Items(coords, '$owner path[$idx]');
          rawPts.push({pt: pt, radius: defaultBendRadius, segs: defaultSegs});
        case Record(rec):
          final pt = if (rec.exists("point")) {
            try readRawVec3(rec, ["point"], {x: 0.0, y: 0.0, z: 0.0}, '$owner path[$idx].point');
          } else {
            final px = try requireLength(rec, ["x"], '$owner path[$idx]');
            final py = try requireLength(rec, ["y"], '$owner path[$idx]');
            final pz = readLength(rec, ["z"], 0.0);
            {x: px, y: py, z: pz};
          };
          final r = readOptionalLength(rec, ["radius", "bendRadius", "bend_radius"]) ?? defaultBendRadius;
          if (!Math.isFinite(r) || r < 0.0) return Err('$owner path[$idx] bend radius must be >= 0');
          final s = try resolveCurveSegments(rec, defaultSegs, '$owner path[$idx]');
          rawPts.push({pt: pt, radius: r, segs: s});
        default:
          return Err('$owner path[$idx] must be a 3-element [x, y, z] point or waypoint record');
      }
    }
    if (closed && rawPts.length >= 2) {
      final first = rawPts[0].pt;
      final last = rawPts[rawPts.length - 1].pt;
      final d = sub3(last, first);
      if (dot3(d, d) <= 1e-18) rawPts.pop();
    }
    final minPts = closed ? 3 : 2;
    if (rawPts.length < minPts) {
      return Err('$owner requires at least $minPts path waypoints');
    }

    var anyBend = false;
    for (k in 0...rawPts.length) {
      if ((closed || (k > 0 && k + 1 < rawPts.length)) && rawPts[k].radius > 1e-9) {
        anyBend = true;
        break;
      }
    }

    final expanded:Array<Vec3> = if (!anyBend) {
      [for (wp in rawPts) wp.pt];
    } else {
      final out:Array<Vec3> = [];
      final n = rawPts.length;
      for (k in 0...n) {
        final wp = rawPts[k];
        if ((!closed && (k == 0 || k + 1 == n)) || wp.radius <= 1e-9) {
          out.push(wp.pt);
          continue;
        }
        final prev = rawPts[(k + n - 1) % n].pt;
        final next = rawPts[(k + 1) % n].pt;
        final vIn = sub3(wp.pt, prev);
        final vOut = sub3(next, wp.pt);
        final lenIn = Math.sqrt(dot3(vIn, vIn));
        final lenOut = Math.sqrt(dot3(vOut, vOut));
        if (lenIn <= 1e-9 || lenOut <= 1e-9) {
          return Err('$owner path has zero-length segment adjacent to bend $k');
        }
        final tIn = scale3(vIn, 1.0 / lenIn);
        final tOut = scale3(vOut, 1.0 / lenOut);
        final cosTurn = Math.max(-1.0, Math.min(1.0, dot3(tIn, tOut)));
        if (cosTurn >= 1.0 - 1e-9) {
          out.push(wp.pt);
          continue;
        }
        if (cosTurn <= -0.999) {
          return Err('$owner path folds back 180 degrees at corner $k');
        }
        final turnAngle = Math.acos(cosTurn);
        final trimDist = wp.radius * Math.tan(turnAngle * 0.5);
        if (trimDist >= Math.min(lenIn, lenOut) * 0.499) {
          return Err('$owner path[$k] bend radius ${wp.radius} is too large for adjacent segments');
        }
        final pStart = sub3(wp.pt, scale3(tIn, trimDist));
        final inPlane = norm3(sub3(tOut, scale3(tIn, cosTurn)));
        final center = {
          x: pStart.x + inPlane.x * wp.radius,
          y: pStart.y + inPlane.y * wp.radius,
          z: pStart.z + inPlane.z * wp.radius
        };
        final e0 = scale3(inPlane, -1.0);
        final e1 = tIn;
        var arcSteps = Math.ceil((turnAngle / (2.0 * Math.PI)) * Math.max(8, wp.segs));
        if (arcSteps < 2) arcSteps = 2;
        if (arcSteps > 128) arcSteps = 128;
        for (s in 0...(arcSteps + 1)) {
          final a = turnAngle * (s / arcSteps);
          final ca = Math.cos(a);
          final sa = Math.sin(a);
          final q:Vec3 = {
            x: center.x + wp.radius * (e0.x * ca + e1.x * sa),
            y: center.y + wp.radius * (e0.y * ca + e1.y * sa),
            z: center.z + wp.radius * (e0.z * ca + e1.z * sa)
          };
          if (out.length > 0) {
            final last = out[out.length - 1];
            final diff = sub3(q, last);
            if (dot3(diff, diff) <= 1e-18) continue;
          }
          out.push(q);
        }
      }
      out;
    };

    if (expanded.length < minPts || expanded.length > FeatureGraphOpCode.MAX_SWEEP_PATH_POINTS) {
      return Err('$owner path waypoint count (${expanded.length}) must be in [$minPts, ${FeatureGraphOpCode.MAX_SWEEP_PATH_POINTS}]');
    }
    return Ok(expanded);
  }

  static function decodeVec3Items(items:ReadonlyArray<Value>, owner:String):Result<Vec3, String> {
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

  static function readPoint2DList(value:Value, owner:String, curveSegments:Int):Result<Array<Pt2>, String> {
    final items = switch value {
      case List(arr): arr;
      default: return Err('$owner must be a list of [x, y] or [x, y, bulge] vertices');
    };
    final rawPts:Array<{x:Float, y:Float, bulge:Float}> = [];
    for (i in 0...items.length) {
      switch items[i] {
        case List(pair) if (pair.length == 2 || pair.length == 3):
          final x = switch pair[0] {
            case Number(n, dim) if (dim == "" || dim == "length"): n;
            default: return Err('$owner[$i] requires numeric [x, y] coordinates');
          };
          final y = switch pair[1] {
            case Number(n, dim) if (dim == "" || dim == "length"): n;
            default: return Err('$owner[$i] requires numeric [x, y] coordinates');
          };
          final bulge = if (pair.length == 3) {
            switch pair[2] {
              case Number(n, dim) if (dim == ""): n;
              default: return Err('$owner[$i] bulge must be a dimensionless number');
            }
          } else {
            0.0;
          }
          if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(bulge)) {
            return Err('$owner[$i] coordinates and bulge must be finite');
          }
          rawPts.push({x: x, y: y, bulge: bulge});
        default:
          return Err('$owner[$i] must be a 2-element [x, y] or 3-element [x, y, bulge] list');
      }
    }
    if (rawPts.length >= 2) {
      final first = rawPts[0];
      final last = rawPts[rawPts.length - 1];
      final dx = last.x - first.x;
      final dy = last.y - first.y;
      if (dx * dx + dy * dy <= 1e-18) rawPts.pop();
    }
    if (rawPts.length < 2) {
      return Err('$owner requires at least 2 distinct vertices (3 for straight polygons)');
    }

    var hasBulge = false;
    for (pt in rawPts) {
      if (Math.abs(pt.bulge) > 1e-9) {
        hasBulge = true;
        break;
      }
    }
    final pts:Array<Pt2> = if (hasBulge) {
      tessellateBulgeLoop(rawPts, curveSegments);
    } else {
      [for (pt in rawPts) {x: pt.x, y: pt.y}];
    };
    if (pts.length < 3) {
      return Err('$owner requires at least 3 distinct vertices');
    }
    return Ok(pts);
  }

  static function resolveCurveSegments(fields:Map<String, Value>, fallbackSegs:Int,
      owner:String):Result<Int, String> {
    final raw = readOptionalLength(fields, ["segments", "circularSegments", "circular_segments"]);
    if (raw == null) return Ok(fallbackSegs > 0 ? fallbackSegs : FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS);
    if (!Math.isFinite(raw) || raw < 3.0 || raw > 4096.0) {
      return Err('$owner segments must be in [3, 4096]');
    }
    return Ok(Math.round(raw));
  }

  static function readProfileLoop(fields:Map<String, Value>, allowXYOffset:Bool, defaultSegs:Int,
      owner:String):Result<Array<Pt2>, String> {
    final segs = try resolveCurveSegments(fields, defaultSegs, owner);
    final ptsVal = fields.get("points");
    if (ptsVal != null) {
      return readPoint2DList(ptsVal, '$owner points', segs);
    }
    final shapeVal = readString(fields, ["shape"]);
    if (shapeVal != null) {
      return tessellateShape2D(shapeVal, fields, allowXYOffset, segs, owner);
    }
    final profVal = fields.get("profile");
    if (profVal != null) {
      return switch profVal {
        case Record(rec): readProfileLoop(rec, true, segs, '$owner profile');
        case Text(shapeName): tessellateShape2D(shapeName, fields, allowXYOffset, segs, owner);
        default: Err('$owner profile must be a shape name or profile descriptor record');
      };
    }
    return Err('$owner requires points or shape ("rounded_rect", "slot", "circle", "rect")');
  }

  static function readHoleLoop(item:Value, defaultSegs:Int, owner:String):Result<Array<Pt2>, String> {
    return switch item {
      case List(_): readPoint2DList(item, owner, defaultSegs);
      case Record(rec): readProfileLoop(rec, true, defaultSegs, owner);
      default: Err('$owner must be a 2D point loop or shape descriptor record');
    };
  }

  static function tessellateShape2D(shapeKind:String, fields:Map<String, Value>, allowXYOffset:Bool,
      segs:Int, owner:String):Result<Array<Pt2>, String> {
    final effectiveSegs = segs < 8 ? 8 : (segs > 512 ? 512 : segs);
    final cx = allowXYOffset
      ? readLength(fields, ["cx", "x", "ox", "offset_x"], 0.0)
      : readLength(fields, ["cx", "offset_x", "offset_r"], 0.0);
    final cy = allowXYOffset
      ? readLength(fields, ["cy", "y", "oy", "offset_y"], 0.0)
      : readLength(fields, ["cy", "offset_y", "offset_z"], 0.0);
    if (!Math.isFinite(cx) || !Math.isFinite(cy)) {
      return Err('$owner shape center offset must be finite');
    }
    final rotKeys = allowXYOffset
      ? ["rotation", "rot", "angle", "shapeAngle", "shape_angle"]
      : ["rotation", "rot", "shapeAngle", "shape_angle"];
    final rotDeg = try readOptionalAngleDeg(fields, rotKeys, 0.0, '$owner rotation');
    if (!Math.isFinite(rotDeg)) return Err('$owner rotation must be finite');

    final localPts:Array<Pt2> = switch shapeKind.trim().toLowerCase() {
      case "rect", "rectangle":
        final w = try requireLength(fields, ["width", "w"], '$owner rect');
        final h = try requireLength(fields, ["height", "h"], '$owner rect');
        if (!Math.isFinite(w) || !Math.isFinite(h) || w <= 0.0 || h <= 0.0) {
          return Err('$owner rect requires positive width and height');
        }
        final hx = w * 0.5;
        final hy = h * 0.5;
        [{x: -hx, y: -hy}, {x: hx, y: -hy}, {x: hx, y: hy}, {x: -hx, y: hy}];

      case "rounded_rect", "rounded-rect", "rounded-rectangle", "rounded_rectangle":
        final w = try requireLength(fields, ["width", "w"], '$owner rounded_rect');
        final h = try requireLength(fields, ["height", "h"], '$owner rounded_rect');
        final r = readLength(fields, ["radius", "corner_radius", "cornerRadius", "r"], 0.0);
        if (!Math.isFinite(w) || !Math.isFinite(h) || w <= 0.0 || h <= 0.0 || !Math.isFinite(r) || r < 0.0) {
          return Err('$owner rounded_rect requires positive width/height and non-negative radius');
        }
        if (r <= 1e-9) {
          final hx = w * 0.5;
          final hy = h * 0.5;
          [{x: -hx, y: -hy}, {x: hx, y: -hy}, {x: hx, y: hy}, {x: -hx, y: hy}];
        } else {
          if (r * 2.0 >= Math.min(w, h) - 1e-9) {
            return Err('$owner rounded_rect radius ($r) must be less than half min($w, $h)');
          }
          tessellateRoundedRect(w, h, r, effectiveSegs);
        }

      case "slot", "capsule", "stadium":
        final lenOpt = readOptionalLength(fields, ["length", "l"]);
        final wOpt = readOptionalLength(fields, ["width", "w"]);
        final hOpt = readOptionalLength(fields, ["height", "h"]);
        var slotLength = 0.0;
        var slotWidth = 0.0;
        if (lenOpt != null) {
          final resolvedW = wOpt ?? hOpt;
          if (resolvedW == null) return Err('$owner slot requires width along with length');
          slotLength = lenOpt;
          slotWidth = resolvedW;
        } else if (wOpt != null && hOpt != null) {
          slotLength = wOpt;
          slotWidth = hOpt;
        } else {
          return Err('$owner slot requires length and width');
        }
        if (!Math.isFinite(slotLength) || !Math.isFinite(slotWidth) || slotWidth <= 0.0
          || slotLength < slotWidth - 1e-9) {
          return Err('$owner slot requires positive width and length >= width');
        }
        if (slotLength <= slotWidth + 1e-9) {
          tessellateCircle(slotWidth * 0.5, effectiveSegs);
        } else {
          tessellateSlot(slotLength, slotWidth, effectiveSegs);
        }

      case "circle":
        final rOpt = readOptionalLength(fields, ["radius", "r"]);
        final dOpt = readOptionalLength(fields, ["diameter", "d"]);
        final r = if (rOpt != null) rOpt else if (dOpt != null) dOpt * 0.5 else {
          return Err('$owner circle requires radius or diameter');
        };
        if (!Math.isFinite(r) || r <= 0.0) {
          return Err('$owner circle requires positive radius');
        }
        tessellateCircle(r, effectiveSegs);

      case other:
        return Err('$owner unsupported 2D profile shape "$other"');
    };

    if (Math.abs(rotDeg) <= 1e-12 && cx == 0.0 && cy == 0.0) {
      return Ok(localPts);
    }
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
    return Ok(transformed);
  }

  static function requireLength(fields:Map<String, Value>, keys:Array<String>, owner:String):Result<Float, String> {
    final found = readOptionalLength(fields, keys);
    if (found == null) return Err('$owner missing required length field (${keys.join("/")})');
    return Ok(found);
  }

  static function readLength(fields:Map<String, Value>, keys:Array<String>, fallback:Float):Float
    return readOptionalLength(fields, keys) ?? fallback;

  static function readOptionalLength(fields:Map<String, Value>, keys:Array<String>):Null<Float> {
    for (key in keys) {
      final v = fields.get(key);
      if (v == null) continue;
      if (v is Number(n, dim)) {
        if ((dim == "" || dim == "length") && Math.isFinite(n)) return n;
      }
    }
    return null;
  }

  static function readOptionalScalar(fields:Map<String, Value>, keys:Array<String>):Null<Float> {
    for (key in keys) {
      final v = fields.get(key);
      if (v == null) continue;
      if (v is Number(n, dim)) {
        if (dim == "" && Math.isFinite(n)) return n;
      }
    }
    return null;
  }

  static function readOpenPolyline2D(value:Value, owner:String):Result<Array<Pt2>, String> {
    final items = switch value {
      case List(arr): arr;
      default: return Err('$owner must be a list of [x, y] vertices');
    };
    final pts:Array<Pt2> = [];
    for (i in 0...items.length) {
      switch items[i] {
        case List(pair) if (pair.length == 2):
          final x = switch pair[0] {
            case Number(n, dim) if (dim == "" || dim == "length"): n;
            default: return Err('$owner[$i] requires numeric [x, y] coordinates');
          };
          final y = switch pair[1] {
            case Number(n, dim) if (dim == "" || dim == "length"): n;
            default: return Err('$owner[$i] requires numeric [x, y] coordinates');
          };
          if (!Math.isFinite(x) || !Math.isFinite(y)) {
            return Err('$owner[$i] coordinates must be finite');
          }
          pts.push({x: x, y: y});
        default:
          return Err('$owner[$i] must be a 2-element [x, y] list');
      }
    }
    if (pts.length < 2) {
      return Err('$owner requires at least 2 distinct vertices');
    }
    for (k in 0...(pts.length - 1)) {
      final dx = pts[k + 1].x - pts[k].x;
      final dy = pts[k + 1].y - pts[k].y;
      if (dx * dx + dy * dy <= 1e-18) {
        return Err('$owner has zero-length segment at index $k');
      }
    }
    return Ok(pts);
  }

  static function readRibSideFlag(fields:Map<String, Value>, owner:String):Result<Int, String> {
    final raw = readString(fields, ["side", "alignment", "align"]);
    if (raw == null || raw.trim() == "") return Ok(FeatureGraphOpCode.RIB_FLAG_NONE);
    return switch raw.trim().toLowerCase() {
      case "midplane", "both", "symmetric", "center", "centre": Ok(FeatureGraphOpCode.RIB_FLAG_NONE);
      case "positive", "left", "+z", "plus": Ok(FeatureGraphOpCode.RIB_FLAG_SIDE_POSITIVE);
      case "negative", "right", "-z", "minus": Ok(FeatureGraphOpCode.RIB_FLAG_SIDE_NEGATIVE);
      case other:
        Err('$owner unknown side "$other" (expected midplane, positive/left, or negative/right)');
    };
  }

  static function readHelixProfile(fields:Map<String, Value>, defaultSegs:Int, owner:String):Result<{
    outer:Array<Pt2>,
    holes:Array<Array<Pt2>>,
    consumedTopHeight:Bool
  }, String> {
    final holes:Array<Array<Pt2>> = [];
    function collectHoles(src:Map<String, Value>, holeOwner:String):Result<Bool, String> {
      final hv = src.get("holes");
      if (hv == null) return Ok(true);
      if (hv is List(items)) {
        for (idx in 0...items.length) {
          holes.push(try readHoleLoop(items[idx], defaultSegs, '$holeOwner holes[$idx]'));
        }
        return Ok(true);
      }
      return Err('$holeOwner holes must be a list of 2D point loops or shape descriptors');
    }

    final profVal = fields.get("profile");
    if (profVal != null) {
      if (profVal is Record(rec)) {
        final outer = try readProfileLoop(rec, true, defaultSegs, '$owner profile');
        if (fields.get("holes") != null) {
          try collectHoles(fields, owner);
        } else {
          try collectHoles(rec, '$owner profile');
        }
        return Ok({outer: outer, holes: holes, consumedTopHeight: false});
      }
      if (profVal is List(_)) {
        final outer = try readPoint2DList(profVal, '$owner profile', defaultSegs);
        try collectHoles(fields, owner);
        return Ok({outer: outer, holes: holes, consumedTopHeight: false});
      }
    }

    final ptsVal = fields.get("points");
    if (ptsVal != null) {
      final outer = try readPoint2DList(ptsVal, '$owner points', defaultSegs);
      try collectHoles(fields, owner);
      return Ok({outer: outer, holes: holes, consumedTopHeight: false});
    }

    final wireROpt = readOptionalLength(fields,
      ["wireRadius", "wire_radius", "profileRadius", "profile_radius", "sectionRadius", "section_radius"]);
    final wireDOpt = readOptionalLength(fields,
      ["wireDiameter", "wire_diameter", "profileDiameter", "profile_diameter", "sectionDiameter", "section_diameter"]);
    if (wireROpt != null || wireDOpt != null) {
      final r = wireROpt ?? ((wireDOpt ?? 0.0) * 0.5);
      if (!Math.isFinite(r) || r <= 1e-6) {
        return Err('$owner wire/profile radius must be finite and positive');
      }
      try collectHoles(fields, owner);
      return Ok({outer: tessellateCircle(r, defaultSegs), holes: holes, consumedTopHeight: false});
    }

    var shapeVal:Null<String> = readString(fields, ["shape"]);
    if (shapeVal == null && profVal != null) {
      if (profVal is Text(s)) shapeVal = s;
    }
    if (shapeVal != null) {
      final lower = shapeVal.trim().toLowerCase();
      if (lower == "circle") {
        final dOpt = readOptionalLength(fields, ["diameter", "d"]);
        if (dOpt == null || !Math.isFinite(dOpt) || dOpt <= 1e-6) {
          return Err('$owner circle profile requires wireRadius/profileRadius/diameter (or profile: { shape: "circle", radius: ... })');
        }
        try collectHoles(fields, owner);
        return Ok({outer: tessellateCircle(dOpt * 0.5, defaultSegs), holes: holes, consumedTopHeight: false});
      }
      final outer = try tessellateShape2D(shapeVal, fields, false, defaultSegs, owner);
      try collectHoles(fields, owner);
      final usedHeight = lower == "rect" || lower == "rectangle" || lower == "rounded_rect"
        || lower == "rounded-rect" || lower == "rounded-rectangle" || lower == "rounded_rectangle";
      return Ok({outer: outer, holes: holes, consumedTopHeight: usedHeight});
    }

    final pw = readOptionalLength(fields, ["profileWidth", "profile_width", "sectionWidth", "section_width", "width"]);
    final ph = readOptionalLength(fields, [
      "profileHeight",
      "profile_height",
      "sectionHeight",
      "section_height",
      "thickness"
    ]);
    if (pw != null && ph != null) {
      if (!Math.isFinite(pw) || !Math.isFinite(ph) || pw <= 1e-6 || ph <= 1e-6) {
        return Err('$owner rectangular profile requires positive width and thickness/profileHeight');
      }
      final hx = pw * 0.5;
      final hy = ph * 0.5;
      try collectHoles(fields, owner);
      return Ok({
        outer: [{x: -hx, y: -hy}, {x: hx, y: -hy}, {x: hx, y: hy}, {x: -hx, y: hy}],
        holes: holes,
        consumedTopHeight: false
      });
    }

    return Err('$owner requires profile (e.g. profile: { shape: "circle", radius: ... }, wireRadius, points, or shape)');
  }

  static function readString(fields:Map<String, Value>, keys:Array<String>):Null<String> {
    for (key in keys) {
      final v = fields.get(key);
      if (v == null) continue;
      if (v is Text(s)) return s;
    }
    return null;
  }

  static function readStringList(fields:Map<String, Value>, keys:Array<String>):Null<Array<String>> {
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

  static function readBool(fields:Map<String, Value>, keys:Array<String>, fallback:Bool):Bool {
    for (key in keys) {
      final v = fields.get(key);
      if (v == null) continue;
      if (v is Boolean(b)) return b;
    }
    return fallback;
  }

  static function readUnitVec3(fields:Map<String, Value>, keys:Array<String>, fallback:Vec3,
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

  static function readRawVec3(fields:Map<String, Value>, keys:Array<String>, fallback:Vec3,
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

  static function requireCount(fields:Map<String, Value>, keys:Array<String>, owner:String):Result<Int, String> {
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

  static function readOptionalCount(fields:Map<String, Value>, keys:Array<String>, fallback:Int,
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

  static function readLinearStep(fields:Map<String, Value>, vecKeys:Array<String>, dirKeys:Array<String>,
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
      return Ok(scale3(dir, spacing));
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

  static function readOptionalAngleDeg(fields:Map<String, Value>, keys:Array<String>, fallbackDeg:Float,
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
    return (Math.isFinite(len) && len > 1e-12)
      ? {x: v.x / len, y: v.y / len, z: v.z / len}
      : {x: 0.0, y: 0.0, z: 1.0};
  }

  static function canonicalPerpendicularX(zDir:Vec3):Vec3 {
    final helper:Vec3 = Math.abs(zDir.z) < 0.9 ? {x: 0.0, y: 0.0, z: 1.0} : {x: 1.0, y: 0.0, z: 0.0};
    return norm3(sub3(helper, scale3(zDir, dot3(helper, zDir))));
  }

  static function buildFrame(zAxis:Vec3, optionalX:Null<Vec3>):Frame3 {
    final dz = norm3(zAxis);
    if (optionalX != null && dot3(optionalX, optionalX) > 1e-24) {
      final rawDx = norm3(optionalX);
      final dy = norm3(cross3(dz, rawDx));
      final dx = norm3(cross3(dy, dz));
      return {dx: dx, dy: dy, dz: dz};
    }
    final dx = canonicalPerpendicularX(dz);
    final dy = norm3(cross3(dz, dx));
    return {dx: dx, dy: dy, dz: dz};
  }

  static function parallelTransportX(tPrev:Vec3, xPrev:Vec3, tCurr:Vec3):Vec3 {
    final c = Math.max(-1.0, Math.min(1.0, dot3(tPrev, tCurr)));
    final axis = cross3(tPrev, tCurr);
    final sSq = dot3(axis, axis);
    var xRot = xPrev;
    if (sSq > 1e-24) {
      final s = Math.sqrt(sSq);
      final u = scale3(axis, 1.0 / s);
      final ux = cross3(u, xPrev);
      final uDotX = dot3(u, xPrev);
      final omc = 1.0 - c;
      xRot = {
        x: xPrev.x * c + ux.x * s + u.x * (uDotX * omc),
        y: xPrev.y * c + ux.y * s + u.y * (uDotX * omc),
        z: xPrev.z * c + ux.z * s + u.z * (uDotX * omc)
      };
    }
    return norm3(sub3(xRot, scale3(tCurr, dot3(xRot, tCurr))));
  }

  static function projectMiterFrame(origin:Vec3, tRef:Vec3, tOther:Vec3, orthoX:Vec3, orthoY:Vec3):{
    origin:Vec3,
    xAxis:Vec3,
    yAxis:Vec3
  } {
    final bis:Vec3 = {x: tRef.x + tOther.x, y: tRef.y + tOther.y, z: tRef.z + tOther.z};
    final bLenSq = dot3(bis, bis);
    if (!Math.isFinite(bLenSq) || bLenSq <= 1e-24) {
      return {origin: origin, xAxis: orthoX, yAxis: orthoY};
    }
    final m = scale3(bis, 1.0 / Math.sqrt(bLenSq));
    final denom = Math.max(dot3(tRef, m), 0.25);
    final kx = dot3(orthoX, m) / denom;
    final ky = dot3(orthoY, m) / denom;
    return {
      origin: origin,
      xAxis: sub3(orthoX, scale3(tRef, kx)),
      yAxis: sub3(orthoY, scale3(tRef, ky))
    };
  }

  static function computeSweepFrames(pts:Array<Vec3>, optionalX:Null<Vec3>, closed:Bool):Array<{
    origin:Vec3,
    xAxis:Vec3,
    yAxis:Vec3
  }> {
    final n = pts.length;
    if (n < 2 || (closed && n < 3)) return [];
    final segCount = closed ? n : (n - 1);
    final segT:Array<Vec3> = [];
    final segLen:Array<Float> = [];
    for (k in 0...segCount) {
      final kn = (k + 1) % n;
      final d = sub3(pts[kn], pts[k]);
      segLen.push(Math.sqrt(dot3(d, d)));
      segT.push(norm3(d));
    }
    final init = buildFrame(segT[0], optionalX);
    final segX:Array<Vec3> = [init.dx];
    final segY:Array<Vec3> = [init.dy];
    for (k in 1...segCount) {
      final nx = parallelTransportX(segT[k - 1], segX[k - 1], segT[k]);
      segX.push(nx);
      segY.push(norm3(cross3(segT[k], nx)));
    }
    if (closed) {
      final xWrap = parallelTransportX(segT[segCount - 1], segX[segCount - 1], segT[0]);
      final phi = Math.atan2(dot3(xWrap, segY[0]), dot3(xWrap, segX[0]));
      if (Math.isFinite(phi) && Math.abs(phi) > 1e-9) {
        var totalLen = 0.0;
        for (l in segLen) totalLen += l;
        if (totalLen > 1e-12) {
          var accum = 0.0;
          for (k in 1...segCount) {
            accum += segLen[k - 1];
            final delta = -phi * (accum / totalLen);
            final cd = Math.cos(delta);
            final sd = Math.sin(delta);
            final nx = norm3({
              x: segX[k].x * cd + segY[k].x * sd,
              y: segX[k].y * cd + segY[k].y * sd,
              z: segX[k].z * cd + segY[k].z * sd
            });
            segX[k] = nx;
            segY[k] = norm3(cross3(segT[k], nx));
          }
        }
      }
    }
    final out:Array<{origin:Vec3, xAxis:Vec3, yAxis:Vec3}> = [];
    if (!closed) {
      out.push({origin: pts[0], xAxis: segX[0], yAxis: segY[0]});
      for (k in 1...(n - 1)) {
        out.push(projectMiterFrame(pts[k], segT[k - 1], segT[k], segX[k - 1], segY[k - 1]));
      }
      out.push({origin: pts[n - 1], xAxis: segX[segCount - 1], yAxis: segY[segCount - 1]});
    } else {
      for (k in 0...n) {
        final prevSeg = (k == 0) ? (segCount - 1) : (k - 1);
        out.push(projectMiterFrame(pts[k], segT[k], segT[prevSeg], segX[k], segY[k]));
      }
    }
    return out;
  }

  static function resolveCircularPatternRadial(unitAxis:Vec3, optionalRadial:Vec3):Vec3 {
    final raw = if (dot3(optionalRadial, optionalRadial) <= 1e-24) {
      Math.abs(unitAxis.x) > 0.999 ? {x: 0.0, y: 1.0, z: 0.0} : {x: 1.0, y: 0.0, z: 0.0};
    } else {
      optionalRadial;
    };
    return norm3(sub3(raw, scale3(unitAxis, dot3(raw, unitAxis))));
  }

  static function computeCircularPatternStepDeg(count:Int, angleDeg:Float):Float {
    if (count <= 1) return 0.0;
    final fullCircle = Math.abs(angleDeg - 360.0) <= 1e-9 || angleDeg >= 360.0;
    return fullCircle ? 360.0 / count : angleDeg / (count - 1);
  }

  static function computeCircularPatternInstanceTransform(origin:Vec3, unitAxis:Vec3, unitRadial:Vec3,
      angleRad:Float, radius:Float, orient:Bool):RigidTransform3 {
    final c = Math.cos(angleRad);
    final s = Math.sin(angleRad);
    final t = 1.0 - c;
    final ux = unitAxis.x;
    final uy = unitAxis.y;
    final uz = unitAxis.z;

    final rx:Vec3 = {x: t * ux * ux + c, y: t * uy * ux + s * uz, z: t * uz * ux - s * uy};
    final ry:Vec3 = {x: t * ux * uy - s * uz, y: t * uy * uy + c, z: t * uz * uy + s * ux};
    final rz:Vec3 = {x: t * ux * uz + s * uy, y: t * uy * uz - s * ux, z: t * uz * uz + c};

    final orbital:Vec3 = radius > 0.0
      ? {
        x: (rx.x * unitRadial.x + ry.x * unitRadial.y + rz.x * unitRadial.z) * radius,
        y: (rx.y * unitRadial.x + ry.y * unitRadial.y + rz.y * unitRadial.z) * radius,
        z: (rx.z * unitRadial.x + ry.z * unitRadial.y + rz.z * unitRadial.z) * radius
      }
      : {x: 0.0, y: 0.0, z: 0.0};

    if (!orient) {
      return {
        rx: {x: 1.0, y: 0.0, z: 0.0},
        ry: {x: 0.0, y: 1.0, z: 0.0},
        rz: {x: 0.0, y: 0.0, z: 1.0},
        t: orbital
      };
    }

    final rotOx = rx.x * origin.x + ry.x * origin.y + rz.x * origin.z;
    final rotOy = rx.y * origin.x + ry.y * origin.y + rz.y * origin.z;
    final rotOz = rx.z * origin.x + ry.z * origin.y + rz.z * origin.z;
    return {
      rx: rx,
      ry: ry,
      rz: rz,
      t: {
        x: origin.x - rotOx + orbital.x,
        y: origin.y - rotOy + orbital.y,
        z: origin.z - rotOz + orbital.z
      }
    };
  }

  static function makeFiniteBounds(x0:Float, y0:Float, z0:Float, x1:Float, y1:Float,
      z1:Float):Null<FeatureGraphBounds> {
    if (!Math.isFinite(x0) || !Math.isFinite(y0) || !Math.isFinite(z0)
      || !Math.isFinite(x1) || !Math.isFinite(y1) || !Math.isFinite(z1)) {
      return null;
    }
    return new FeatureGraphBounds(Math.min(x0, x1), Math.min(y0, y1), Math.min(z0, z1),
      Math.max(x0, x1), Math.max(y0, y1), Math.max(z0, z1));
  }

  static function unionBounds(a:Null<FeatureGraphBounds>, b:Null<FeatureGraphBounds>):Null<FeatureGraphBounds> {
    if (a == null) return b;
    if (b == null) return a;
    return new FeatureGraphBounds(Math.min(a.minX, b.minX), Math.min(a.minY, b.minY), Math.min(a.minZ, b.minZ),
      Math.max(a.maxX, b.maxX), Math.max(a.maxY, b.maxY), Math.max(a.maxZ, b.maxZ));
  }

  static function expandPoint(acc:Null<FeatureGraphBounds>, x:Float, y:Float, z:Float):Null<FeatureGraphBounds> {
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) return acc;
    if (acc == null) return new FeatureGraphBounds(x, y, z, x, y, z);
    return new FeatureGraphBounds(Math.min(acc.minX, x), Math.min(acc.minY, y), Math.min(acc.minZ, z),
      Math.max(acc.maxX, x), Math.max(acc.maxY, y), Math.max(acc.maxZ, z));
  }

  static function transformBounds(b:FeatureGraphBounds, xf:RigidTransform3):Null<FeatureGraphBounds> {
    final xs = [b.minX, b.maxX];
    final ys = [b.minY, b.maxY];
    final zs = [b.minZ, b.maxZ];
    var acc:Null<FeatureGraphBounds> = null;
    for (x in xs) {
      for (y in ys) {
        for (z in zs) {
          final px = xf.t.x + xf.rx.x * x + xf.ry.x * y + xf.rz.x * z;
          final py = xf.t.y + xf.rx.y * x + xf.ry.y * y + xf.rz.y * z;
          final pz = xf.t.z + xf.rx.z * x + xf.ry.z * y + xf.rz.z * z;
          acc = expandPoint(acc, px, py, pz);
        }
      }
    }
    return acc;
  }

  static function mirrorBounds(b:FeatureGraphBounds, origin:Vec3, unitNormal:Vec3):Null<FeatureGraphBounds> {
    final xs = [b.minX, b.maxX];
    final ys = [b.minY, b.maxY];
    final zs = [b.minZ, b.maxZ];
    var acc:Null<FeatureGraphBounds> = null;
    for (x in xs) {
      for (y in ys) {
        for (z in zs) {
          final d = (x - origin.x) * unitNormal.x + (y - origin.y) * unitNormal.y + (z - origin.z) * unitNormal.z;
          acc = expandPoint(acc, x - 2.0 * d * unitNormal.x, y - 2.0 * d * unitNormal.y, z - 2.0 * d * unitNormal.z);
        }
      }
    }
    return acc;
  }

  static function offsetPolygonLoop2D(loop:Array<Pt2>, signedOffset:Float):Null<Array<Pt2>> {
    final n = loop.length;
    if (n < 3 || !Math.isFinite(signedOffset)) return null;
    if (Math.abs(signedOffset) <= 1e-12) return loop;

    final tangents:Array<Pt2> = [];
    final normals:Array<Pt2> = [];
    for (i in 0...n) {
      final next = (i + 1) % n;
      final dx = loop[next].x - loop[i].x;
      final dy = loop[next].y - loop[i].y;
      final len = Math.sqrt(dx * dx + dy * dy);
      if (!Math.isFinite(len) || len <= 1e-12) return null;
      final tx = dx / len;
      final ty = dy / len;
      tangents.push({x: tx, y: ty});
      normals.push({x: ty, y: -tx});
    }

    final out:Array<Pt2> = [];
    for (i in 0...n) {
      final prev = (i == 0) ? (n - 1) : (i - 1);
      final n0 = normals[prev];
      final n1 = normals[i];
      final det = n0.x * n1.y - n0.y * n1.x;
      var vx = 0.0;
      var vy = 0.0;
      if (Math.abs(det) <= 1e-9) {
        if (tangents[prev].x * tangents[i].x + tangents[prev].y * tangents[i].y <= 0.0) return null;
        vx = n1.x * signedOffset;
        vy = n1.y * signedOffset;
      } else {
        vx = signedOffset * (n1.y - n0.y) / det;
        vy = signedOffset * (n0.x - n1.x) / det;
      }
      final rx = loop[i].x + vx;
      final ry = loop[i].y + vy;
      if (!Math.isFinite(rx) || !Math.isFinite(ry)) return null;
      out.push({x: rx, y: ry});
    }
    return out;
  }

  static function expandArcBounds(acc:Null<FeatureGraphBounds>, cx:Float, cy:Float, cz:Float, u:Vec3, v:Vec3,
      r:Float, angleRad:Float):Null<FeatureGraphBounds> {
    var out = acc;
    final twoPi = 2.0 * Math.PI;
    function addAngle(theta:Float):Void {
      final ct = Math.cos(theta);
      final st = Math.sin(theta);
      out = expandPoint(out, cx + r * (u.x * ct + v.x * st), cy + r * (u.y * ct + v.y * st),
        cz + r * (u.z * ct + v.z * st));
    }
    addAngle(0.0);
    addAngle(angleRad);
    final pairs = [
      {uk: u.x, vk: v.x},
      {uk: u.y, vk: v.y},
      {uk: u.z, vk: v.z}
    ];
    for (p in pairs) {
      if (p.uk * p.uk + p.vk * p.vk <= 1e-24) continue;
      var t0 = Math.atan2(p.vk, p.uk);
      if (t0 < 0.0) t0 += twoPi;
      if (t0 > 0.0 && t0 < angleRad) addAngle(t0);
      var t1 = t0 + Math.PI;
      if (t1 >= twoPi) t1 -= twoPi;
      if (t1 > 0.0 && t1 < angleRad) addAngle(t1);
    }
    return out;
  }
}
