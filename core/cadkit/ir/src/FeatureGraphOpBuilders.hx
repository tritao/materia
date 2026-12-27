package cadkit.ir;

import cadkit.ir.FeatureGraphCurveOps.Vec3;
import cadkit.ir.FeatureGraphProgram.FeatureGraphBounds;
import cadkit.ir.FeatureGraphProgram.FeatureGraphImportedMesh;
import cadkit.ir.FeatureGraphProgram.FeatureGraphOpCode;
import cadkit.ir.FeatureGraphProgram.FeatureGraphOpData;
import cadkit.ir.FeatureGraphProgram.FeatureGraphProgramData;
import componentkit.Blueprint.BlueprintFeature;
import std.collections.ReadonlyArray;
import std.expression.Value;

/** Mutable accumulator state used while compiling a `FeatureGraphProgramData` command buffer. */
class FeatureGraphBuildState {
  public final ops:Array<FeatureGraphOpData> = [];
  public final profileXy:Array<Float> = [];
  public final profileLoopCounts:Array<Int> = [];
  public final profileLoopZ:Array<Float> = [];
  public final pathXyz:Array<Float> = [];
  public final pathPointCounts:Array<Int> = [];
  public final importedMeshes:Array<FeatureGraphImportedMesh> = [];
  public var totalPathPoints:Int = 0;
  public final idToOpIndex:Map<String, Int> = Map<String, Int>();
  public final consumed:Map<Int, Bool> = Map<Int, Bool>();
  public var lastSolidIdx:Int = -1;

  public function new(public final defaultCurveSegs:Int,
      ?initialImportedMeshes:ReadonlyArray<FeatureGraphImportedMesh>) {
    if (initialImportedMeshes != null) {
      for (m in initialImportedMeshes) importedMeshes.push(m);
    }
  }

  public function pushOp(op:FeatureGraphOpData):Int {
    final idx = ops.length;
    ops.push(op);
    return idx;
  }

  public function appendPath(pathPts:Array<Vec3>):Int {
    final offset = totalPathPoints;
    for (pt in pathPts) {
      pathXyz.push(pt.x);
      pathXyz.push(pt.y);
      pathXyz.push(pt.z);
    }
    pathPointCounts.push(pathPts.length);
    totalPathPoints += pathPts.length;
    return offset;
  }

  public function estimateOpBounds(opIndex:Int):Null<FeatureGraphBounds> {
    if (opIndex < 0 || opIndex >= ops.length) return null;
    final snapshot = FeatureGraphProgramData(ops, profileXy, profileLoopCounts, profileLoopZ, pathXyz,
      pathPointCounts, opIndex, idToOpIndex, consumed, importedMeshes);
    return FeatureGraphBoundsEstimator.estimate(snapshot);
  }
}

/**
 * Internal opcode builders for solid primitives, booleans, holes, transforms, finishes,
 * shells, mirrors, drafts, and patterns in `FeatureGraphProgram`.
 */
class FeatureGraphOpBuilders {
  public static function makeOp(opcode:Int, target:Int, tool:Int, ax:Float, ay:Float, az:Float, bx:Float, by:Float,
      bz:Float, cx:Float, cy:Float, cz:Float, p0:Float, p1:Float, p2:Float, p3:Float, profileLoopOffset:Int,
      profileLoopCount:Int, flags:Int, tag:String):FeatureGraphOpData {
    return FeatureGraphOpData(opcode, flags, target, tool, ax, ay, az, bx, by, bz, cx, cy, cz, p0, p1, p2, p3,
      profileLoopOffset, profileLoopCount, tag);
  }

  public static function packBoxOp(fields:Map<String, Value>, owner:String,
      tag:String):Result<FeatureGraphOpData, String> {
    final sx = try FeatureGraphFieldReader.requireLength(fields, ["x", "width"], owner);
    final sy = try FeatureGraphFieldReader.requireLength(fields, ["y", "depth"], owner);
    final sz = try FeatureGraphFieldReader.requireLength(fields, ["z", "height", "length"], owner);
    if (!(sx > 0.0 && sy > 0.0 && sz > 0.0)) {
      return Err('$owner needs positive sizes: $sx x $sy x $sz');
    }
    final align = FeatureGraphFieldReader.readStringList(fields, ["align"]) ?? ["centre", "centre", "min"];
    if (align.length != 3) return Err('$owner needs one alignment per axis');
    final startX = try PartFeatureSemantics.resolveAxisAlignStart(sx, align[0]);
    final startY = try PartFeatureSemantics.resolveAxisAlignStart(sy, align[1]);
    final startZ = try PartFeatureSemantics.resolveAxisAlignStart(sz, align[2]);
    final ox = FeatureGraphFieldReader.readLength(fields, ["ox", "origin_x", "cx"], 0.0);
    final oy = FeatureGraphFieldReader.readLength(fields, ["oy", "origin_y", "cy"], 0.0);
    final oz = FeatureGraphFieldReader.readLength(fields, ["oz", "origin_z", "cz", "zMin"], 0.0);
    return Ok(makeOp(FeatureGraphOpCode.BOX, FeatureGraphOpCode.NO_INPUT, FeatureGraphOpCode.NO_INPUT,
      startX + ox, startY + oy, startZ + oz, sx, sy, sz, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0, 0, 0, tag));
  }

  public static function encodeBox(state:FeatureGraphBuildState, f:BlueprintFeature,
      tag:String):Result<Int, String> {
    final op = try packBoxOp(f.fields, 'feature "${f.id}"', tag);
    return Ok(state.pushOp(op));
  }

  public static function encodeCylinder(state:FeatureGraphBuildState, f:BlueprintFeature,
      tag:String):Result<Int, String> {
    final fields = f.fields;
    final rOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["radius"]);
    final dOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["diameter"]);
    final radius = if (rOpt != null) rOpt else if (dOpt != null) dOpt * 0.5 else {
      return Err('FeatureGraph cylinder "${f.id}" requires radius or diameter');
    };
    final fromVal = FeatureGraphFieldReader.readLength(fields, ["from", "zMin"], 0.0);
    final toOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["to"]);
    final hOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["height", "length"]);
    final toVal = if (toOpt != null) toOpt else if (hOpt != null) fromVal + hOpt else {
      return Err('FeatureGraph cylinder "${f.id}" requires height, length, or to');
    };
    final ox = FeatureGraphFieldReader.readLength(fields, ["x", "ox", "origin_x"], 0.0);
    final oy = FeatureGraphFieldReader.readLength(fields, ["y", "oy", "origin_y"], 0.0);
    final oz = FeatureGraphFieldReader.readLength(fields, ["z", "oz", "origin_z"], 0.0);
    final axis = try FeatureGraphFieldReader.readUnitVec3(fields, ["axis"], {x: 0.0, y: 0.0, z: 1.0},
      'cylinder "${f.id}" axis');
    return Ok(state.pushOp(makeOp(FeatureGraphOpCode.CYLINDER, FeatureGraphOpCode.NO_INPUT,
      FeatureGraphOpCode.NO_INPUT, ox, oy, oz, axis.x, axis.y, axis.z, 0.0, 0.0, 0.0, fromVal, toVal, radius, 0.0,
      0, 0, 0, tag)));
  }

  public static function encodeSphere(state:FeatureGraphBuildState, f:BlueprintFeature,
      tag:String):Result<Int, String> {
    final fields = f.fields;
    final rOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["radius"]);
    final dOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["diameter"]);
    final radius = if (rOpt != null) rOpt else if (dOpt != null) dOpt * 0.5 else {
      return Err('FeatureGraph sphere "${f.id}" requires radius or diameter');
    };
    final ox = FeatureGraphFieldReader.readLength(fields, ["x", "ox", "origin_x", "cx"], 0.0);
    final oy = FeatureGraphFieldReader.readLength(fields, ["y", "oy", "origin_y", "cy"], 0.0);
    final oz = FeatureGraphFieldReader.readLength(fields, ["z", "oz", "origin_z", "cz"], 0.0);
    return Ok(state.pushOp(makeOp(FeatureGraphOpCode.SPHERE, FeatureGraphOpCode.NO_INPUT,
      FeatureGraphOpCode.NO_INPUT, ox, oy, oz, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, radius, 0.0, 0.0, 0.0, 0, 0, 0, tag)));
  }

  public static function encodeImportMesh(state:FeatureGraphBuildState, f:BlueprintFeature,
      tag:String):Result<Int, String> {
    final fields = f.fields;
    final owner = 'import_mesh "${f.id}"';
    final meshIdxFloat = FeatureGraphFieldReader.readOptionalLength(fields, ["meshIndex", "mesh_index"]);
    if (meshIdxFloat == null || !Math.isFinite(meshIdxFloat) || meshIdxFloat < 0.0
      || Math.floor(meshIdxFloat) != meshIdxFloat) {
      return Err('FeatureGraph $owner requires non-negative integer meshIndex');
    }
    final meshIdx = Math.round(meshIdxFloat);
    if (meshIdx >= state.importedMeshes.length) {
      return Err('FeatureGraph $owner meshIndex $meshIdx out of range (importedMeshes.length=${state.importedMeshes.length})');
    }
    final scale = FeatureGraphFieldReader.readLength(fields, ["scale"], 1.0);
    if (!Math.isFinite(scale) || scale <= 1e-12) {
      return Err('FeatureGraph $owner scale must be finite and positive (got $scale)');
    }
    final origin = if (fields.exists("origin")) {
      try FeatureGraphFieldReader.readRawVec3(fields, ["origin"], {x: 0.0, y: 0.0, z: 0.0}, '$owner origin');
    } else {
      {
        x: FeatureGraphFieldReader.readLength(fields, ["ox", "x"], 0.0),
        y: FeatureGraphFieldReader.readLength(fields, ["oy", "y"], 0.0),
        z: FeatureGraphFieldReader.readLength(fields, ["oz", "z"], 0.0)
      };
    };
    final hasAxis = fields.exists("axis");
    final zAxis = hasAxis
      ? try FeatureGraphFieldReader.readUnitVec3(fields, ["axis"], {x: 0.0, y: 0.0, z: 1.0}, '$owner axis')
      : {x: 0.0, y: 0.0, z: 0.0};
    final hasXAxis = fields.exists("x_axis") || fields.exists("xAxis");
    final xAxis = hasXAxis
      ? try FeatureGraphFieldReader.readUnitVec3(fields, ["x_axis", "xAxis"], {x: 1.0, y: 0.0, z: 0.0},
      '$owner x_axis')
      : {x: 0.0, y: 0.0, z: 0.0};
    if (hasXAxis) {
      final effZ:Vec3 = hasAxis ? zAxis : {x: 0.0, y: 0.0, z: 1.0};
      if (Math.abs(FeatureGraphCurveOps.dot3(xAxis, effZ)) >= 1.0 - 1e-6) {
        return Err('FeatureGraph $owner x_axis must not be parallel to axis');
      }
    }
    return Ok(state.pushOp(makeOp(FeatureGraphOpCode.IMPORT_MESH, FeatureGraphOpCode.NO_INPUT,
      FeatureGraphOpCode.NO_INPUT, origin.x, origin.y, origin.z, xAxis.x, xAxis.y, xAxis.z, zAxis.x, zAxis.y,
      zAxis.z, meshIdx, scale, 0.0, 0.0, 0, 0, 0, tag)));
  }

  public static function encodeBoolean(state:FeatureGraphBuildState, kind:String, f:BlueprintFeature,
      tag:String):Result<Int, String> {
    final fields = f.fields;
    final opName = kind == "boolean" ? (FeatureGraphFieldReader.readString(fields, ["operation"]) ?? "fuse") : kind;
    final opcode = switch PartFeatureSemantics.parseBooleanOp(opName, true) {
      case Ok(Fuse): FeatureGraphOpCode.FUSE;
      case Ok(Cut): FeatureGraphOpCode.CUT;
      case Ok(Common): FeatureGraphOpCode.COMMON;
      case Err(_):
        return Err('FeatureGraph boolean "${f.id}" has unknown operation "$opName"');
    };
    final firstId = FeatureGraphFieldReader.readString(fields, ["first", "target"]);
    final secondId = FeatureGraphFieldReader.readString(fields, ["second", "tool"]);
    final firstIdx = firstId != null ? (state.idToOpIndex.get(firstId) ?? -1) : state.lastSolidIdx;
    if (firstIdx < 0) {
      return Err('FeatureGraph $kind "${f.id}" missing base feature');
    }
    var secondIdx = -1;
    if (secondId != null) {
      secondIdx = state.idToOpIndex.get(secondId) ?? -1;
    } else if (FeatureGraphFieldReader.readOptionalLength(fields, ["x", "width"]) != null) {
      final toolBox = try packBoxOp(fields, 'feature "${f.id}"', "");
      secondIdx = state.pushOp(toolBox);
    }
    if (secondIdx < 0) {
      return Err('FeatureGraph $kind "${f.id}" missing tool/second feature "$secondId"');
    }
    state.consumed.set(firstIdx, true);
    state.consumed.set(secondIdx, true);
    return Ok(state.pushOp(makeOp(opcode, firstIdx, secondIdx, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
      0.0, 0.0, 0.0, 0.0, 0, 0, 0, tag)));
  }

  public static function encodeHole(state:FeatureGraphBuildState, f:BlueprintFeature,
      tag:String):Result<Int, String> {
    final fields = f.fields;
    final holeOwner = 'hole "${f.id}"';
    final targetId = FeatureGraphFieldReader.readString(fields, ["target", "first"]);
    final targetIdx = targetId != null ? (state.idToOpIndex.get(targetId) ?? -1) : state.lastSolidIdx;
    if (targetIdx < 0) {
      return Err('FeatureGraph $holeOwner requires a target solid');
    }
    final rOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["radius"]);
    final dOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["diameter"]);
    final radius = if (rOpt != null) rOpt else if (dOpt != null) dOpt * 0.5 else {
      return Err('FeatureGraph $holeOwner requires diameter or radius');
    };
    final ox = FeatureGraphFieldReader.readLength(fields, ["x", "ox", "origin_x"], 0.0);
    final oy = FeatureGraphFieldReader.readLength(fields, ["y", "oy", "origin_y"], 0.0);
    final oz = FeatureGraphFieldReader.readLength(fields, ["z", "oz", "origin_z"], 0.0);
    final axis = try FeatureGraphFieldReader.readUnitVec3(fields, ["axis"], {x: 0.0, y: 0.0, z: 1.0},
      '$holeOwner axis');
    final hasExplicitThroughAll = fields.exists("through_all") || fields.exists("throughAll");
    final throughAll = FeatureGraphFieldReader.readBool(fields, ["through_all", "throughAll"], false);
    final depthOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["depth", "length", "height"]);
    var fromVal = FeatureGraphFieldReader.readLength(fields, ["from"], depthOpt == null ? -1000.0 : 0.0);
    var toVal = FeatureGraphFieldReader.readLength(fields, ["to"], depthOpt ?? 1000.0);
    var entryMargin = FeatureGraphFieldReader.readLength(fields, ["entryMargin", "entry_margin"], 0.0);
    if (!Math.isFinite(entryMargin) || entryMargin < 0.0) {
      return Err('FeatureGraph $holeOwner entryMargin must be finite and >= 0');
    }
    if (hasExplicitThroughAll && !throughAll && depthOpt == null && !fields.exists("to")) {
      return Err('FeatureGraph $holeOwner with through_all = false requires explicit depth or to');
    }
    if (throughAll && !fields.exists("from") && !fields.exists("to")) {
      final tb = state.estimateOpBounds(targetIdx);
      if (tb != null) {
        final span = switch PartFeatureSemantics.computeThroughAllSpan(tb.minX, tb.minY, tb.minZ,
          tb.maxX, tb.maxY, tb.maxZ, ox, oy, oz, axis.x, axis.y, axis.z, false) {
            case Ok(s): s;
            case Err(reason): return Err('FeatureGraph $holeOwner: $reason');
          };
        fromVal = span.startOffset;
        toVal = span.endOffset;
        if (!fields.exists("entryMargin") && !fields.exists("entry_margin")) {
          entryMargin = -span.startOffset;
        }
      }
    }
    final availableDepth = (toVal - fromVal) - entryMargin;

    final rawStyle = FeatureGraphFieldReader.readString(fields, ["style"]);
    final recessDia = FeatureGraphFieldReader.readOptionalLength(fields, ["recessDiameter", "recess_diameter"]);
    final recessDepth = FeatureGraphFieldReader.readOptionalLength(fields, ["recessDepth", "recess_depth"]);
    final incAngleKeys = ["includedAngle", "included_angle"];
    var hasIncAngle = false;
    for (k in incAngleKeys) {
      if (fields.exists(k)) hasIncAngle = true;
    }
    final incAngleDeg:Null<Float> = hasIncAngle
      ? try FeatureGraphFieldReader.readOptionalAngleDeg(fields, incAngleKeys,
      PartFeatureSemantics.DEFAULT_COUNTERSINK_ANGLE_DEG, '$holeOwner includedAngle')
      : null;

    final cboreRad = FeatureGraphFieldReader.readOptionalLength(fields, ["counterboreRadius", "counterbore_radius"]);
    final cboreDia = FeatureGraphFieldReader.readOptionalLength(fields,
      ["counterboreDiameter", "counterbore_diameter"]);
    final cboreDepth = FeatureGraphFieldReader.readOptionalLength(fields, ["counterboreDepth", "counterbore_depth"]);

    final csinkRad = FeatureGraphFieldReader.readOptionalLength(fields, ["countersinkRadius", "countersink_radius"]);
    final csinkDia = FeatureGraphFieldReader.readOptionalLength(fields,
      ["countersinkDiameter", "countersink_diameter"]);
    final csinkAngleKeys = ["countersinkAngle", "countersink_angle"];
    var hasCsinkAngle = false;
    for (k in csinkAngleKeys) {
      if (fields.exists(k)) hasCsinkAngle = true;
    }
    final csinkAngleDeg:Null<Float> = hasCsinkAngle
      ? try FeatureGraphFieldReader.readOptionalAngleDeg(fields, csinkAngleKeys,
      PartFeatureSemantics.DEFAULT_COUNTERSINK_ANGLE_DEG, '$holeOwner countersinkAngle')
      : null;

    final recess = switch PartFeatureSemantics.resolveHoleRecess(radius, availableDepth, rawStyle, recessDia,
      recessDepth, incAngleDeg, cboreRad, cboreDia, cboreDepth, csinkRad, csinkDia, csinkAngleDeg) {
        case Ok(v): v;
        case Err(reason): return Err('FeatureGraph $holeOwner: $reason');
      };

    final bcdOpt = FeatureGraphFieldReader.readOptionalLength(fields,
      ["boltCircleDiameter", "bolt_circle_diameter"]);
    final bcrOpt = FeatureGraphFieldReader.readOptionalLength(fields,
      ["boltCircleRadius", "bolt_circle_radius"]);
    final countOpt = FeatureGraphFieldReader.readOptionalScalar(fields, ["count"]);
    final bcStartDeg = try FeatureGraphFieldReader.readOptionalAngleDeg(fields,
      ["startAngle", "start_angle"], 0.0, '$holeOwner startAngle');
    final bcSpanDeg = try FeatureGraphFieldReader.readOptionalAngleDeg(fields,
      ["spanAngle", "span_angle"], 360.0, '$holeOwner spanAngle');
    final boltCircle = switch PartFeatureSemantics.resolveBoltCircle(bcdOpt, bcrOpt, countOpt, bcStartDeg, bcSpanDeg) {
      case Ok(v): v;
      case Err(reason): return Err('FeatureGraph $holeOwner: $reason');
    };

    var holeFlags = FeatureGraphOpCode.HOLE_FLAG_NONE;
    var p3Val = 0.0;
    var cxVal = 0.0;
    var cyVal = 0.0;
    switch recess {
      case HolePlain:
      case HoleCounterbore(cbRad, cbDep):
        holeFlags = FeatureGraphOpCode.HOLE_FLAG_COUNTERBORE;
        p3Val = cbRad;
        cxVal = cbDep;
        cyVal = entryMargin;
      case HoleCountersink(csRad, csAng, _):
        holeFlags = FeatureGraphOpCode.HOLE_FLAG_COUNTERSINK;
        p3Val = csRad;
        cxVal = csAng;
        cyVal = entryMargin;
    }

    if (boltCircle == null) {
      state.consumed.set(targetIdx, true);
      return Ok(state.pushOp(makeOp(FeatureGraphOpCode.HOLE, targetIdx, FeatureGraphOpCode.NO_INPUT,
        ox, oy, oz, axis.x, axis.y, axis.z, cxVal, cyVal, 0.0, fromVal, toVal, radius, p3Val, 0, 0, holeFlags, tag)));
    }

    final hasXAxis = fields.exists("xAxis") || fields.exists("x_axis");
    final optX:Null<Vec3> = hasXAxis
      ? try FeatureGraphFieldReader.readUnitVec3(fields, ["xAxis", "x_axis"], {x: 1.0, y: 0.0, z: 0.0},
      '$holeOwner xAxis')
      : null;
    final frame = FeatureGraphCurveOps.buildFrame(axis, optX);
    final centers = PartFeatureSemantics.boltCircleHoleCenters(0.0, 0.0, boltCircle);
    var curTarget = targetIdx;
    for (k in 0...centers.length) {
      final c = centers[k];
      final hx = ox + frame.dx.x * c.x + frame.dy.x * c.y;
      final hy = oy + frame.dx.y * c.x + frame.dy.y * c.y;
      final hz = oz + frame.dx.z * c.x + frame.dy.z * c.y;
      final opTag = (k + 1 == centers.length || tag == "") ? tag : '$tag-bc$k';
      state.consumed.set(curTarget, true);
      curTarget = state.pushOp(makeOp(FeatureGraphOpCode.HOLE, curTarget, FeatureGraphOpCode.NO_INPUT,
        hx, hy, hz, axis.x, axis.y, axis.z, cxVal, cyVal, 0.0, fromVal, toVal, radius, p3Val, 0, 0, holeFlags, opTag));
    }
    return Ok(curTarget);
  }

  public static function encodePlace(state:FeatureGraphBuildState, f:BlueprintFeature,
      tag:String):Result<Int, String> {
    final fields = f.fields;
    final srcId = FeatureGraphFieldReader.readString(fields, ["source", "target"]);
    final srcIdx = srcId != null ? (state.idToOpIndex.get(srcId) ?? -1) : state.lastSolidIdx;
    if (srcIdx < 0) {
      return Err('FeatureGraph place "${f.id}" missing source feature');
    }
    final ox = FeatureGraphFieldReader.readLength(fields, ["x", "ox", "dx"], 0.0);
    final oy = FeatureGraphFieldReader.readLength(fields, ["y", "oy", "dy"], 0.0);
    final oz = FeatureGraphFieldReader.readLength(fields, ["z", "oz", "dz"], 0.0);
    if (fields.exists("x_axis") || fields.exists("z_axis")) {
      final xDir = try FeatureGraphFieldReader.readUnitVec3(fields, ["x_axis"], {x: 1.0, y: 0.0, z: 0.0},
        'place "${f.id}" x_axis');
      final zDir = try FeatureGraphFieldReader.readUnitVec3(fields, ["z_axis"], {x: 0.0, y: 0.0, z: 1.0},
        'place "${f.id}" z_axis');
      state.consumed.set(srcIdx, true);
      return Ok(state.pushOp(makeOp(FeatureGraphOpCode.TRANSFORM, srcIdx, FeatureGraphOpCode.NO_INPUT,
        ox, oy, oz, xDir.x, xDir.y, xDir.z, zDir.x, zDir.y, zDir.z, 0.0, 0.0, 0.0, 0.0, 0, 0, 0, tag)));
    }
    state.consumed.set(srcIdx, true);
    return Ok(state.pushOp(makeOp(FeatureGraphOpCode.TRANSLATE, srcIdx, FeatureGraphOpCode.NO_INPUT,
      ox, oy, oz, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0, 0, 0, tag)));
  }

  public static function encodeFinish(state:FeatureGraphBuildState, kind:String, f:BlueprintFeature,
      tag:String):Result<Int, String> {
    final fields = f.fields;
    final isFillet = kind == "fillet";
    final srcId = FeatureGraphFieldReader.readString(fields, ["source", "target"]);
    final srcIdx = srcId != null ? (state.idToOpIndex.get(srcId) ?? -1) : state.lastSolidIdx;
    if (srcIdx < 0) {
      return Err('FeatureGraph $kind "${f.id}" missing source feature');
    }
    final rawAmount = try FeatureGraphFieldReader.requireLength(fields, isFillet ? ["radius"] : ["distance"],
      'feature "${f.id}"');
    final amount = switch PartFeatureSemantics.validateFinishAmount(kind, rawAmount) {
      case Ok(v): v;
      case Err(reason): return Err('FeatureGraph $kind "${f.id}": $reason');
    };
    final selectorFlags = try FeatureGraphFieldReader.readEdgeSelectorFlags(fields, '$kind "${f.id}"');
    final featureRef = FeatureGraphFieldReader.readString(fields, ["feature", "featureTag", "feature_tag"]);
    var opFlags = selectorFlags;
    var toolIdx = FeatureGraphOpCode.NO_INPUT;
    if (featureRef != null && featureRef.trim() != "") {
      final resolvedTagIdx = state.idToOpIndex.get(featureRef.trim());
      if (resolvedTagIdx == null) {
        return Err('FeatureGraph $kind "${f.id}" unknown feature tag reference "$featureRef"');
      }
      toolIdx = resolvedTagIdx;
      opFlags = opFlags | FeatureGraphOpCode.EDGE_SELECT_FEATURE_TAG;
    }
    final hasAxis = fields.exists("axis");
    final axisDir = if (hasAxis) {
      try FeatureGraphFieldReader.readUnitVec3(fields, ["axis"], {x: 0.0, y: 0.0, z: 1.0}, '$kind "${f.id}" axis');
    } else {
      {x: 0.0, y: 0.0, z: 0.0};
    };
    state.consumed.set(srcIdx, true);
    return Ok(state.pushOp(makeOp(isFillet ? FeatureGraphOpCode.FILLET : FeatureGraphOpCode.CHAMFER, srcIdx, toolIdx,
      axisDir.x, axisDir.y, axisDir.z, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, amount, 0.0, 0.0, 0.0, 0, 0, opFlags, tag)));
  }

  public static function encodeShell(state:FeatureGraphBuildState, f:BlueprintFeature,
      tag:String):Result<Int, String> {
    final fields = f.fields;
    final srcId = FeatureGraphFieldReader.readString(fields, ["source", "target"]);
    final srcIdx = srcId != null ? (state.idToOpIndex.get(srcId) ?? -1) : state.lastSolidIdx;
    if (srcIdx < 0) {
      return Err('FeatureGraph shell "${f.id}" missing source feature');
    }
    final thickness = try FeatureGraphFieldReader.requireLength(fields,
      ["thickness", "wallThickness", "wall_thickness"], 'shell "${f.id}"');
    if (!Math.isFinite(thickness) || thickness <= 1e-9) {
      return Err('FeatureGraph shell "${f.id}" thickness must be finite and positive');
    }
    var opFlags = try FeatureGraphFieldReader.readFaceSelectorFlags(fields, 'shell "${f.id}"');
    final featureRef = FeatureGraphFieldReader.readString(fields, ["feature", "featureTag", "feature_tag"]);
    var toolIdx = FeatureGraphOpCode.NO_INPUT;
    if (featureRef != null && featureRef.trim() != "") {
      final resolvedTagIdx = state.idToOpIndex.get(featureRef.trim());
      if (resolvedTagIdx == null) {
        return Err('FeatureGraph shell "${f.id}" unknown feature tag reference "$featureRef"');
      }
      toolIdx = resolvedTagIdx;
      opFlags = opFlags | FeatureGraphOpCode.FACE_SELECT_FEATURE_TAG;
    }
    if (FeatureGraphFieldReader.readBool(fields, ["outward"], false)) {
      opFlags = opFlags | FeatureGraphOpCode.FLAG_SHELL_OUTWARD;
    }
    final hasAxis = fields.exists("axis") || fields.exists("zAxis") || fields.exists("z_axis");
    final zDir = if (hasAxis) {
      try FeatureGraphFieldReader.readUnitVec3(fields, ["axis", "zAxis", "z_axis"], {x: 0.0, y: 0.0, z: 1.0},
        'shell "${f.id}" axis');
    } else {
      {x: 0.0, y: 0.0, z: 0.0};
    };
    final hasXAxis = fields.exists("xAxis") || fields.exists("x_axis");
    final xDir = if (hasXAxis) {
      try FeatureGraphFieldReader.readUnitVec3(fields, ["xAxis", "x_axis"], {x: 1.0, y: 0.0, z: 0.0},
        'shell "${f.id}" xAxis');
    } else {
      {x: 0.0, y: 0.0, z: 0.0};
    };
    state.consumed.set(srcIdx, true);
    return Ok(state.pushOp(makeOp(FeatureGraphOpCode.SHELL, srcIdx, toolIdx, zDir.x, zDir.y, zDir.z,
      xDir.x, xDir.y, xDir.z, 0.0, 0.0, 0.0, thickness, 0.0, 0.0, 0.0, 0, 0, opFlags, tag)));
  }

  public static function encodeMirror(state:FeatureGraphBuildState, f:BlueprintFeature,
      tag:String):Result<Int, String> {
    final fields = f.fields;
    final srcId = FeatureGraphFieldReader.readString(fields, ["source", "target"]);
    final srcIdx = srcId != null ? (state.idToOpIndex.get(srcId) ?? -1) : state.lastSolidIdx;
    if (srcIdx < 0) {
      return Err('FeatureGraph mirror "${f.id}" missing source feature');
    }
    final planeToken = FeatureGraphFieldReader.readString(fields, ["plane"]);
    var defaultNormal:Vec3 = {x: 1.0, y: 0.0, z: 0.0};
    if (planeToken != null) {
      final preset = switch PartFeatureSemantics.parsePlanePreset(planeToken) {
        case Ok(p): p;
        case Err(reason): return Err('FeatureGraph mirror "${f.id}": $reason');
      };
      final basis = PartFeatureSemantics.planePresetBasis(preset);
      defaultNormal = preset == PlaneXZ ? {x: 0.0, y: 1.0, z: 0.0} : {x: basis.nx, y: basis.ny, z: basis.nz};
    }
    final normal = try FeatureGraphFieldReader.readUnitVec3(fields, ["normal", "axis"], defaultNormal,
      'mirror "${f.id}" normal');
    final hasOriginVec = fields.exists("origin");
    final hasOriginScalar = fields.exists("x") || fields.exists("ox") || fields.exists("origin_x")
      || fields.exists("y") || fields.exists("oy") || fields.exists("origin_y")
      || fields.exists("z") || fields.exists("oz") || fields.exists("origin_z");
    final offsetOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["offset"]);
    final origin:Vec3 = if (hasOriginVec) {
      try FeatureGraphFieldReader.readRawVec3(fields, ["origin"], {x: 0.0, y: 0.0, z: 0.0},
        'mirror "${f.id}" origin');
    } else if (hasOriginScalar) {
      {
        x: FeatureGraphFieldReader.readLength(fields, ["x", "ox", "origin_x"], 0.0),
        y: FeatureGraphFieldReader.readLength(fields, ["y", "oy", "origin_y"], 0.0),
        z: FeatureGraphFieldReader.readLength(fields, ["z", "oz", "origin_z"], 0.0)
      };
    } else if (offsetOpt != null) {
      FeatureGraphCurveOps.scale3(normal, offsetOpt);
    } else {
      {x: 0.0, y: 0.0, z: 0.0};
    };
    final modeStr = FeatureGraphFieldReader.readString(fields, ["mode"]);
    final explicitKeep:Null<Bool> = (fields.exists("keepOriginal") || fields.exists("keep_original")
      || fields.exists("join") || fields.exists("merge"))
      ? FeatureGraphFieldReader.readBool(fields, ["keepOriginal", "keep_original", "join", "merge"], false)
      : null;
    final keepOriginal = switch PartFeatureSemantics.resolveMirrorKeepOriginal(modeStr, explicitKeep) {
      case Ok(v): v;
      case Err(reason): return Err('FeatureGraph mirror "${f.id}": $reason');
    };
    final opFlags = keepOriginal ? FeatureGraphOpCode.FLAG_MIRROR_KEEP_ORIGINAL : 0;
    state.consumed.set(srcIdx, true);
    return Ok(state.pushOp(makeOp(FeatureGraphOpCode.MIRROR, srcIdx, FeatureGraphOpCode.NO_INPUT,
      origin.x, origin.y, origin.z, normal.x, normal.y, normal.z, 0.0, 0.0, 0.0,
      0.0, 0.0, 0.0, 0.0, 0, 0, opFlags, tag)));
  }

  public static function encodeSplit(state:FeatureGraphBuildState, f:BlueprintFeature,
      tag:String):Result<Int, String> {
    final fields = f.fields;
    final srcId = FeatureGraphFieldReader.readString(fields, ["target", "source"]);
    final srcIdx = srcId != null ? (state.idToOpIndex.get(srcId) ?? -1) : state.lastSolidIdx;
    if (srcIdx < 0) {
      return Err('FeatureGraph split "${f.id}" missing target solid');
    }
    final planeToken = FeatureGraphFieldReader.readString(fields, ["plane"]);
    var defaultNormal:Vec3 = {x: 0.0, y: 0.0, z: 1.0};
    if (planeToken != null) {
      final preset = switch PartFeatureSemantics.parsePlanePreset(planeToken) {
        case Ok(p): p;
        case Err(reason): return Err('FeatureGraph split "${f.id}": $reason');
      };
      final basis = PartFeatureSemantics.planePresetBasis(preset);
      defaultNormal = preset == PlaneXZ ? {x: 0.0, y: 1.0, z: 0.0} : {x: basis.nx, y: basis.ny, z: basis.nz};
    }
    final hasExplicitNormal = fields.exists("normal") || fields.exists("axis");
    final rawNormal = hasExplicitNormal
      ? try FeatureGraphFieldReader.readRawVec3(fields, ["normal", "axis"], defaultNormal,
      'split "${f.id}" normal')
      : defaultNormal;
    final hasOriginVec = fields.exists("origin");
    final hasOriginScalar = fields.exists("x") || fields.exists("ox") || fields.exists("origin_x")
      || fields.exists("y") || fields.exists("oy") || fields.exists("origin_y")
      || fields.exists("z") || fields.exists("oz") || fields.exists("origin_z");
    final rawOrigin:Vec3 = if (hasOriginVec) {
      try FeatureGraphFieldReader.readRawVec3(fields, ["origin"], {x: 0.0, y: 0.0, z: 0.0},
        'split "${f.id}" origin');
    } else if (hasOriginScalar) {
      {
        x: FeatureGraphFieldReader.readLength(fields, ["x", "ox", "origin_x"], 0.0),
        y: FeatureGraphFieldReader.readLength(fields, ["y", "oy", "origin_y"], 0.0),
        z: FeatureGraphFieldReader.readLength(fields, ["z", "oz", "origin_z"], 0.0)
      };
    } else {
      {x: 0.0, y: 0.0, z: 0.0};
    };
    final offsetVal = FeatureGraphFieldReader.readLength(fields, ["offset"], 0.0);
    final rawKeep = FeatureGraphFieldReader.readString(fields, ["keep"]) ?? "positive";
    final explicitKeepNeg:Null<Bool> = (fields.exists("keepNegative") || fields.exists("keep_negative"))
      ? FeatureGraphFieldReader.readBool(fields, ["keepNegative", "keep_negative"], false)
      : null;
    final resolved = switch PartFeatureSemantics.resolveSplitPlane(false, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0,
      hasOriginVec || hasOriginScalar, rawOrigin.x, rawOrigin.y, rawOrigin.z, false,
      rawNormal.x, rawNormal.y, rawNormal.z, offsetVal, rawKeep, explicitKeepNeg) {
        case Ok(v): v;
        case Err(reason): return Err('FeatureGraph split "${f.id}": $reason');
      };
    final opFlags = resolved.keepNegative
      ? FeatureGraphOpCode.SPLIT_FLAG_KEEP_NEGATIVE
      : FeatureGraphOpCode.SPLIT_FLAG_KEEP_POSITIVE;
    state.consumed.set(srcIdx, true);
    return Ok(state.pushOp(makeOp(FeatureGraphOpCode.SPLIT, srcIdx, FeatureGraphOpCode.NO_INPUT,
      resolved.ox, resolved.oy, resolved.oz, resolved.nx, resolved.ny, resolved.nz, 0.0, 0.0, 0.0,
      0.0, 0.0, 0.0, 0.0, 0, 0, opFlags, tag)));
  }

  public static function encodeDraft(state:FeatureGraphBuildState, f:BlueprintFeature,
      tag:String):Result<Int, String> {
    final fields = f.fields;
    final srcId = FeatureGraphFieldReader.readString(fields, ["source", "target"]);
    final srcIdx = srcId != null ? (state.idToOpIndex.get(srcId) ?? -1) : state.lastSolidIdx;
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
    final angleDeg = try FeatureGraphFieldReader.readOptionalAngleDeg(fields, angleKeys, 0.0,
      'draft "${f.id}" angle');
    if (PartFeatureSemantics.validateDraftAngleDeg(angleDeg, true) is Err(reason)) {
      return Err('FeatureGraph draft "${f.id}": $reason');
    }
    final pull = try FeatureGraphFieldReader.readUnitVec3(fields, ["pull", "axis", "direction"],
      {x: 0.0, y: 0.0, z: 1.0}, 'draft "${f.id}" pull');
    final hasNeutralVec = fields.exists("neutralOrigin") || fields.exists("neutral_origin")
      || fields.exists("origin");
    final hasNeutralScalar = fields.exists("x") || fields.exists("ox") || fields.exists("origin_x")
      || fields.exists("y") || fields.exists("oy") || fields.exists("origin_y")
      || fields.exists("z") || fields.exists("oz") || fields.exists("origin_z");
    final offsetOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["offset", "neutralOffset", "neutral_offset"]);
    final neutralOrigin:Vec3 = if (hasNeutralVec) {
      try FeatureGraphFieldReader.readRawVec3(fields, ["neutralOrigin", "neutral_origin", "origin"],
        {x: 0.0, y: 0.0, z: 0.0}, 'draft "${f.id}" neutralOrigin');
    } else if (hasNeutralScalar) {
      {
        x: FeatureGraphFieldReader.readLength(fields, ["x", "ox", "origin_x"], 0.0),
        y: FeatureGraphFieldReader.readLength(fields, ["y", "oy", "origin_y"], 0.0),
        z: FeatureGraphFieldReader.readLength(fields, ["z", "oz", "origin_z"], 0.0)
      };
    } else if (offsetOpt != null) {
      FeatureGraphCurveOps.scale3(pull, offsetOpt);
    } else {
      {x: 0.0, y: 0.0, z: 0.0};
    };
    final featureRef = FeatureGraphFieldReader.readString(fields, ["feature", "featureTag", "feature_tag"]);
    var opFlags = 0;
    var toolIdx = FeatureGraphOpCode.NO_INPUT;
    if (featureRef != null && featureRef.trim() != "") {
      final resolvedTagIdx = state.idToOpIndex.get(featureRef.trim());
      if (resolvedTagIdx == null) {
        return Err('FeatureGraph draft "${f.id}" unknown feature tag reference "$featureRef"');
      }
      toolIdx = resolvedTagIdx;
      opFlags = FeatureGraphOpCode.FACE_SELECT_FEATURE_TAG;
    }
    state.consumed.set(srcIdx, true);
    return Ok(state.pushOp(makeOp(FeatureGraphOpCode.DRAFT, srcIdx, toolIdx,
      neutralOrigin.x, neutralOrigin.y, neutralOrigin.z, pull.x, pull.y, pull.z, 0.0, 0.0, 0.0,
      angleDeg, 0.0, 0.0, 0.0, 0, 0, opFlags, tag)));
  }

  public static function encodeLinearPattern(state:FeatureGraphBuildState, f:BlueprintFeature,
      tag:String):Result<Int, String> {
    final fields = f.fields;
    final srcId = FeatureGraphFieldReader.readString(fields, ["source", "target"]);
    final srcIdx = srcId != null ? (state.idToOpIndex.get(srcId) ?? -1) : state.lastSolidIdx;
    if (srcIdx < 0) {
      return Err('FeatureGraph linear_pattern "${f.id}" missing source feature');
    }
    final count1 = try FeatureGraphFieldReader.requireCount(fields, ["count", "count_x", "count1"],
      'linear_pattern "${f.id}"');
    final count2 = try FeatureGraphFieldReader.readOptionalCount(fields,
      ["count_y", "count2", "secondCount", "second_count", "rows"], 1, 'linear_pattern "${f.id}"');
    if (count1 * count2 > FeatureGraphOpCode.MAX_PATTERN_INSTANCES) {
      return Err('FeatureGraph linear_pattern "${f.id}" total instances (${count1 * count2}) exceeds maximum ${FeatureGraphOpCode.MAX_PATTERN_INSTANCES}');
    }
    final step1 = try FeatureGraphFieldReader.readLinearStep(fields, ["step", "step1", "delta"], ["direction"],
      ["spacing"], ["dx", "dy", "dz"], count1 > 1, 'linear_pattern "${f.id}" step');
    final step2 = try FeatureGraphFieldReader.readLinearStep(fields, ["step2", "step_y"],
      ["direction2", "secondDirection", "second_direction"],
      ["spacing2", "secondSpacing", "second_spacing"], [], count2 > 1, 'linear_pattern "${f.id}" step2');
    final explicitOffset = try FeatureGraphFieldReader.readRawVec3(fields, ["offset", "baseOffset", "base_offset"],
      {x: 0.0, y: 0.0, z: 0.0}, 'linear_pattern "${f.id}" offset');
    final centered = FeatureGraphFieldReader.readBool(fields, ["centered", "centred"], false);
    final baseOffset = if (centered) {
      FeatureGraphCurveOps.sub3(FeatureGraphCurveOps.sub3(explicitOffset,
        FeatureGraphCurveOps.scale3(step1, 0.5 * (count1 - 1))),
        FeatureGraphCurveOps.scale3(step2, 0.5 * (count2 - 1)));
    } else {
      explicitOffset;
    };
    state.consumed.set(srcIdx, true);
    return Ok(state.pushOp(makeOp(FeatureGraphOpCode.LINEAR_PATTERN, srcIdx, FeatureGraphOpCode.NO_INPUT,
      step1.x, step1.y, step1.z, step2.x, step2.y, step2.z, baseOffset.x, baseOffset.y, baseOffset.z,
      count1, count2, 0.0, 0.0, 0, 0, 0, tag)));
  }

  public static function encodeCircularPattern(state:FeatureGraphBuildState, f:BlueprintFeature,
      tag:String):Result<Int, String> {
    final fields = f.fields;
    final srcId = FeatureGraphFieldReader.readString(fields, ["source", "target"]);
    final srcIdx = srcId != null ? (state.idToOpIndex.get(srcId) ?? -1) : state.lastSolidIdx;
    if (srcIdx < 0) {
      return Err('FeatureGraph circular_pattern "${f.id}" missing source feature');
    }
    final count = try FeatureGraphFieldReader.requireCount(fields, ["count"], 'circular_pattern "${f.id}"');
    final origin = if (fields.exists("origin")) {
      try FeatureGraphFieldReader.readRawVec3(fields, ["origin"], {x: 0.0, y: 0.0, z: 0.0},
        'circular_pattern "${f.id}" origin');
    } else {
      {
        x: FeatureGraphFieldReader.readLength(fields, ["x", "ox", "origin_x"], 0.0),
        y: FeatureGraphFieldReader.readLength(fields, ["y", "oy", "origin_y"], 0.0),
        z: FeatureGraphFieldReader.readLength(fields, ["z", "oz", "origin_z"], 0.0)
      };
    };
    final axisDir = try FeatureGraphFieldReader.readUnitVec3(fields, ["axis"], {x: 0.0, y: 0.0, z: 1.0},
      'circular_pattern "${f.id}" axis');
    final angleDeg = try FeatureGraphFieldReader.readOptionalAngleDeg(fields,
      ["angle", "angle_deg", "angleDeg", "span"], 360.0, 'circular_pattern "${f.id}" angle');
    if (!Math.isFinite(angleDeg) || angleDeg <= 1e-6 || angleDeg > 360.0 + 1e-9) {
      return Err('FeatureGraph circular_pattern "${f.id}" angle must be in (0, 360] degrees (got $angleDeg)');
    }
    final startAngleDeg = try FeatureGraphFieldReader.readOptionalAngleDeg(fields,
      ["startAngle", "start_angle", "start"], 0.0, 'circular_pattern "${f.id}" startAngle');
    if (!Math.isFinite(startAngleDeg)) {
      return Err('FeatureGraph circular_pattern "${f.id}" startAngle must be finite');
    }
    final radius = FeatureGraphFieldReader.readLength(fields, ["radius"], 0.0);
    if (!Math.isFinite(radius) || radius < 0.0) {
      return Err('FeatureGraph circular_pattern "${f.id}" radius must be finite and >= 0');
    }
    final hasRadial = fields.exists("radial");
    final radialDir = if (hasRadial) {
      try FeatureGraphFieldReader.readUnitVec3(fields, ["radial"], {x: 1.0, y: 0.0, z: 0.0},
        'circular_pattern "${f.id}" radial');
    } else {
      {x: 0.0, y: 0.0, z: 0.0};
    };
    final orient = FeatureGraphFieldReader.readBool(fields, ["orient"], true);
    final opFlags = orient ? 0 : FeatureGraphOpCode.FLAG_CIRCULAR_NO_ORIENT;
    state.consumed.set(srcIdx, true);
    return Ok(state.pushOp(makeOp(FeatureGraphOpCode.CIRCULAR_PATTERN, srcIdx, FeatureGraphOpCode.NO_INPUT,
      origin.x, origin.y, origin.z, axisDir.x, axisDir.y, axisDir.z, radialDir.x, radialDir.y, radialDir.z,
      count, angleDeg, startAngleDeg, radius, 0, 0, opFlags, tag)));
  }
}
