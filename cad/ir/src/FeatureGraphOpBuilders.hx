package materia.cad.ir;

import materia.cad.ir.FeatureGraphCurveOps.Vec3;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphBounds;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphImportedMesh;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphOpCode;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphOpData;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphProgramData;
import materia.component.Blueprint.BlueprintFeature;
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

/** Optional inputs, geometry vectors, scalar parameters, and profile spans for a `FeatureGraphOpData`. */
typedef FeatureGraphOpSpec = {
  ?target:Int,
  ?tool:Int,
  ?a:Vec3,
  ?b:Vec3,
  ?c:Vec3,
  ?p0:Float,
  ?p1:Float,
  ?p2:Float,
  ?p3:Float,
  ?profileLoopOffset:Int,
  ?profileLoopCount:Int,
  ?flags:Int,
  ?tag:String,
  ?tagFields:Array<String>
}

/**
 * Internal opcode builders for solid primitives, booleans, holes, transforms, finishes,
 * shells, mirrors, drafts, and patterns in `FeatureGraphProgram`.
 */
class FeatureGraphOpBuilders {
  public static function makeOp(opcode:Int, spec:FeatureGraphOpSpec):FeatureGraphOpData {
    final a = spec.a;
    final b = spec.b;
    final c = spec.c;
    return FeatureGraphOpData(opcode, spec.flags ?? 0, spec.target ?? FeatureGraphOpCode.NO_INPUT,
      spec.tool ?? FeatureGraphOpCode.NO_INPUT, a != null ? a.x : 0.0, a != null ? a.y : 0.0, a != null ? a.z : 0.0,
      b != null ? b.x : 0.0, b != null ? b.y : 0.0, b != null ? b.z : 0.0, c != null ? c.x : 0.0,
      c != null ? c.y : 0.0, c != null ? c.z : 0.0, spec.p0 ?? 0.0, spec.p1 ?? 0.0, spec.p2 ?? 0.0,
      spec.p3 ?? 0.0, spec.profileLoopOffset ?? 0, spec.profileLoopCount ?? 0, spec.tag ?? "",
      spec.tagFields ?? []);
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
    return Ok(makeOp(FeatureGraphOpCode.BOX, {
      a: {x: startX + ox, y: startY + oy, z: startZ + oz},
      b: {x: sx, y: sy, z: sz},
      tag: tag
    }));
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
    return Ok(state.pushOp(makeOp(FeatureGraphOpCode.CYLINDER, {
      a: {x: ox, y: oy, z: oz},
      b: axis,
      p0: fromVal,
      p1: toVal,
      p2: radius,
      tag: tag
    })));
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
    return Ok(state.pushOp(makeOp(FeatureGraphOpCode.SPHERE, {
      a: {x: ox, y: oy, z: oz},
      p0: radius,
      tag: tag
    })));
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
    return Ok(state.pushOp(makeOp(FeatureGraphOpCode.IMPORT_MESH, {
      a: origin,
      b: xAxis,
      c: zAxis,
      p0: meshIdx,
      p1: scale,
      flags: FeatureGraphFieldReader.readBool(fields, ["keep_names"], false)
        ? FeatureGraphOpCode.FLAG_IMPORT_KEEP_NAMES
        : 0,
      tag: tag
    })));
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
    return Ok(state.pushOp(makeOp(opcode, {target: firstIdx, tool: secondIdx, tag: tag})));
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
        final span = switch PartFeatureSemantics.computeThroughAllSpan({
          minX: tb.minX,
          minY: tb.minY,
          minZ: tb.minZ,
          maxX: tb.maxX,
          maxY: tb.maxY,
          maxZ: tb.maxZ
        }, {
          ox: ox,
          oy: oy,
          oz: oz,
          dx: axis.x,
          dy: axis.y,
          dz: axis.z
        }, false) {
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

    final recess = switch PartFeatureSemantics.resolveHoleRecess(radius, availableDepth, {
      style: rawStyle,
      recessDiameter: recessDia,
      recessDepth: recessDepth,
      includedAngleDeg: incAngleDeg,
      cboreRadius: cboreRad,
      cboreDiameter: cboreDia,
      cboreDepth: cboreDepth,
      csinkRadius: csinkRad,
      csinkDiameter: csinkDia,
      csinkAngleDeg: csinkAngleDeg
    }) {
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
      return Ok(state.pushOp(makeOp(FeatureGraphOpCode.HOLE, {
        target: targetIdx,
        a: {x: ox, y: oy, z: oz},
        b: axis,
        c: {x: cxVal, y: cyVal, z: 0.0},
        p0: fromVal,
        p1: toVal,
        p2: radius,
        p3: p3Val,
        flags: holeFlags,
        tag: tag
      })));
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
      curTarget = state.pushOp(makeOp(FeatureGraphOpCode.HOLE, {
        target: curTarget,
        a: {x: hx, y: hy, z: hz},
        b: axis,
        c: {x: cxVal, y: cyVal, z: 0.0},
        p0: fromVal,
        p1: toVal,
        p2: radius,
        p3: p3Val,
        flags: holeFlags,
        tag: opTag
      }));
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
      return Ok(state.pushOp(makeOp(FeatureGraphOpCode.TRANSFORM, {
        target: srcIdx,
        a: {x: ox, y: oy, z: oz},
        b: xDir,
        c: zDir,
        tag: tag
      })));
    }
    state.consumed.set(srcIdx, true);
    return Ok(state.pushOp(makeOp(FeatureGraphOpCode.TRANSLATE, {
      target: srcIdx,
      a: {x: ox, y: oy, z: oz},
      tag: tag
    })));
  }

  static function readPicks(fields:Map<String, Value>):Array<String>
    return FeatureGraphFieldReader.readStringList(fields, ["picks"]) ?? [];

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
    final rawExpectedCount = FeatureGraphFieldReader.readOptionalScalar(fields, ["expectedCount", "expected_count"]);
    var expectedCount = 0.0;
    if (rawExpectedCount != null) {
      if (!Math.isFinite(rawExpectedCount) || rawExpectedCount < 0.0
        || Math.floor(rawExpectedCount) != rawExpectedCount) {
        return Err('FeatureGraph $kind "${f.id}" expected_count must be a non-negative integer');
      }
      expectedCount = rawExpectedCount;
    }
    state.consumed.set(srcIdx, true);
    return Ok(state.pushOp(makeOp(isFillet ? FeatureGraphOpCode.FILLET : FeatureGraphOpCode.CHAMFER, {
      target: srcIdx,
      tool: toolIdx,
      a: axisDir,
      p0: amount,
      p1: expectedCount,
      flags: opFlags,
      tag: tag,
      tagFields: readPicks(fields)
    })));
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
    return Ok(state.pushOp(makeOp(FeatureGraphOpCode.SHELL, {
      target: srcIdx,
      tool: toolIdx,
      a: zDir,
      b: xDir,
      p0: thickness,
      flags: opFlags,
      tag: tag,
      tagFields: readPicks(fields)
    })));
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
    return Ok(state.pushOp(makeOp(FeatureGraphOpCode.MIRROR, {
      target: srcIdx,
      a: origin,
      b: normal,
      flags: opFlags,
      tag: tag
    })));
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
    final resolved = switch PartFeatureSemantics.resolveSplitPlane({
      hasExplicitOrigin: hasOriginVec || hasOriginScalar,
      rawOx: rawOrigin.x,
      rawOy: rawOrigin.y,
      rawOz: rawOrigin.z,
      hasExplicitNormal: false,
      rawNx: rawNormal.x,
      rawNy: rawNormal.y,
      rawNz: rawNormal.z,
      offset: offsetVal,
      rawKeep: rawKeep,
      explicitKeepNegative: explicitKeepNeg
    }) {
      case Ok(v): v;
      case Err(reason): return Err('FeatureGraph split "${f.id}": $reason');
    };
    final opFlags = resolved.keepNegative
      ? FeatureGraphOpCode.SPLIT_FLAG_KEEP_NEGATIVE
      : FeatureGraphOpCode.SPLIT_FLAG_KEEP_POSITIVE;
    state.consumed.set(srcIdx, true);
    return Ok(state.pushOp(makeOp(FeatureGraphOpCode.SPLIT, {
      target: srcIdx,
      a: {x: resolved.ox, y: resolved.oy, z: resolved.oz},
      b: {x: resolved.nx, y: resolved.ny, z: resolved.nz},
      flags: opFlags,
      tag: tag
    })));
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
    return Ok(state.pushOp(makeOp(FeatureGraphOpCode.DRAFT, {
      target: srcIdx,
      tool: toolIdx,
      a: neutralOrigin,
      b: pull,
      p0: angleDeg,
      flags: opFlags,
      tag: tag,
      tagFields: readPicks(fields)
    })));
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
    return Ok(state.pushOp(makeOp(FeatureGraphOpCode.LINEAR_PATTERN, {
      target: srcIdx,
      a: step1,
      b: step2,
      c: baseOffset,
      p0: count1,
      p1: count2,
      tag: tag
    })));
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
    return Ok(state.pushOp(makeOp(FeatureGraphOpCode.CIRCULAR_PATTERN, {
      target: srcIdx,
      a: origin,
      b: axisDir,
      c: radialDir,
      p0: count,
      p1: angleDeg,
      p2: startAngleDeg,
      p3: radius,
      flags: opFlags,
      tag: tag
    })));
  }
}
