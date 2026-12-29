package materia.cad.ir;

import materia.cad.ir.FeatureGraphCurveOps.Vec3;
import materia.cad.ir.FeatureGraphGeometry2D.Pt2;
import materia.cad.ir.FeatureGraphOpBuilders.FeatureGraphBuildState;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphOpCode;
import materia.component.Blueprint.BlueprintFeature;

/**
 * Internal opcode builders for 2D profile- and 3D curve-driven features (`loft`, `sweep`, `helix`,
 * `rib`, `extrude`, `revolve`) in `FeatureGraphProgram`.
 */
class FeatureGraphProfileOps {
  public static function encodeLoft(state:FeatureGraphBuildState, f:BlueprintFeature,
      tag:String):Result<Int, String> {
    final fields = f.fields;
    final sectionsVal = fields.get("sections");
    final sectionItems = switch sectionsVal {
      case List(arr): arr;
      default: return Err('FeatureGraph loft "${f.id}" requires a sections list of 2..64 profiles');
    };
    if (sectionItems.length < 2 || sectionItems.length > FeatureGraphOpCode.MAX_LOFT_SECTIONS) {
      return Err('FeatureGraph loft "${f.id}" requires between 2 and ${FeatureGraphOpCode.MAX_LOFT_SECTIONS} sections (got ${sectionItems.length})');
    }
    final loftSegs = try FeatureGraphGeometry2D.resolveCurveSegments(fields, state.defaultCurveSegs,
      'loft "${f.id}"');
    final sectionLoops:Array<Array<Pt2>> = [];
    final explicitStations:Array<Null<Float>> = [];
    var anyExplicitZ = false;
    var allExplicitZ = true;
    for (idx in 0...sectionItems.length) {
      final secOwner = 'loft "${f.id}" sections[$idx]';
      switch sectionItems[idx] {
        case Record(secFields):
          final loop = try FeatureGraphGeometry2D.readProfileLoop(secFields, true, loftSegs, secOwner);
          sectionLoops.push(FeatureGraphGeometry2D.normalizeLoopWinding(loop, true));
          final zOpt = FeatureGraphFieldReader.readOptionalLength(secFields, ["z", "station", "zStation", "z_station"]);
          if (zOpt != null) {
            anyExplicitZ = true;
            explicitStations.push(zOpt);
          } else {
            allExplicitZ = false;
            explicitStations.push(null);
          }
        case List(_):
          final loop = try FeatureGraphGeometry2D.readPoint2DList(sectionItems[idx], secOwner, loftSegs);
          sectionLoops.push(FeatureGraphGeometry2D.normalizeLoopWinding(loop, true));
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
      final zStart = FeatureGraphFieldReader.readLength(fields, ["zStart", "z_start", "from"], 0.0);
      final zEndOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["zEnd", "z_end", "to"]);
      final hOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["height", "length", "amount"]);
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
    final ox = FeatureGraphFieldReader.readLength(fields, ["x", "ox", "origin_x"], 0.0);
    final oy = FeatureGraphFieldReader.readLength(fields, ["y", "oy", "origin_y"], 0.0);
    final oz = FeatureGraphFieldReader.readLength(fields, ["z", "oz", "origin_z"], 0.0);
    final zDir = try FeatureGraphFieldReader.readUnitVec3(fields, ["axis", "zAxis", "z_axis", "normal"],
      {x: 0.0, y: 0.0, z: 1.0}, 'loft "${f.id}" axis');
    final hasXAxis = fields.exists("xAxis") || fields.exists("x_axis");
    final xDir = if (hasXAxis) {
      try FeatureGraphFieldReader.readUnitVec3(fields, ["xAxis", "x_axis"], {x: 1.0, y: 0.0, z: 0.0},
        'loft "${f.id}" xAxis');
    } else {
      FeatureGraphCurveOps.canonicalPerpendicularX(zDir);
    };
    final ruled = FeatureGraphFieldReader.readBool(fields, ["ruled"], false);
    final along = fields.exists("path");
    if (along && ruled) return Err('FeatureGraph loft "${f.id}" along a spine cannot be ruled');
    final spine = along
      ? try FeatureGraphCurveOps.readSweepPath3D(fields, false, loftSegs, 'loft "${f.id}" spine')
      : [];
    if (spine.length > FeatureGraphOpCode.MAX_SWEEP_PATH_POINTS)
      return Err('FeatureGraph loft "${f.id}" spine has more than ${FeatureGraphOpCode.MAX_SWEEP_PATH_POINTS} points');
    final opFlags = if (along) FeatureGraphOpCode.FLAG_LOFT_SPINE else if (ruled) FeatureGraphOpCode.FLAG_LOFT_RULED
      else 0;
    final loopOffset = state.profileLoopCounts.length;
    for (k in 0...sectionLoops.length) {
      FeatureGraphGeometry2D.appendProfileLoop(state.profileXy, state.profileLoopCounts, state.profileLoopZ,
        sectionLoops[k], stations[k]);
    }
    return Ok(state.pushOp(FeatureGraphOpBuilders.makeOp(FeatureGraphOpCode.LOFT, {
      a: {x: ox, y: oy, z: oz},
      b: xDir,
      c: zDir,
      p0: along ? state.appendPath(spine) : 0.0,
      p1: spine.length,
      profileLoopOffset: loopOffset,
      profileLoopCount: sectionLoops.length,
      flags: opFlags,
      tag: tag,
      tagFields: FeatureGraphFieldReader.readStringList(fields, ["curves"]) ?? []
    })));
  }

  public static function encodeSweep(state:FeatureGraphBuildState, f:BlueprintFeature,
      tag:String):Result<Int, String> {
    final fields = f.fields;
    final sweepSegs = try FeatureGraphGeometry2D.resolveCurveSegments(fields, state.defaultCurveSegs,
      'sweep "${f.id}"');
    final outerLoop = try FeatureGraphGeometry2D.readProfileLoop(fields, false, sweepSegs, 'sweep "${f.id}"');
    final holeLoops:Array<Array<Pt2>> = [];
    final holesVal = fields.get("holes");
    if (holesVal != null) {
      if (holesVal is List(items)) {
        for (idx in 0...items.length) {
          holeLoops.push(try FeatureGraphGeometry2D.readHoleLoop(items[idx], sweepSegs,
            'sweep "${f.id}" holes[$idx]'));
        }
      } else {
        return Err('FeatureGraph sweep "${f.id}" holes must be a list of 2D point loops or shape descriptors');
      }
    }
    final closed = FeatureGraphFieldReader.readBool(fields, ["closed"], false);
    final pathPts = try FeatureGraphCurveOps.readSweepPath3D(fields, closed, sweepSegs, 'sweep "${f.id}"');
    final hasXAxis = fields.exists("xAxis") || fields.exists("x_axis");
    final xHint = if (hasXAxis) {
      try FeatureGraphFieldReader.readUnitVec3(fields, ["xAxis", "x_axis"], {x: 1.0, y: 0.0, z: 0.0},
        'sweep "${f.id}" xAxis');
    } else {
      {x: 0.0, y: 0.0, z: 0.0};
    };
    final loopOffset = state.profileLoopCounts.length;
    FeatureGraphGeometry2D.appendProfileLoop(state.profileXy, state.profileLoopCounts, state.profileLoopZ,
      FeatureGraphGeometry2D.normalizeLoopWinding(outerLoop, true), 0.0);
    for (holeLoop in holeLoops) {
      FeatureGraphGeometry2D.appendProfileLoop(state.profileXy, state.profileLoopCounts, state.profileLoopZ,
        FeatureGraphGeometry2D.normalizeLoopWinding(holeLoop, false), 0.0);
    }
    final pathOffset = state.appendPath(pathPts);
    final opFlags = closed ? FeatureGraphOpCode.FLAG_SWEEP_CLOSED : 0;
    // With exact curves the profile stays on its own plane.
    final curves = FeatureGraphFieldReader.readStringList(fields, ["curves"]) ?? [];
    final none:Vec3 = {x: 0.0, y: 0.0, z: 0.0};
    return Ok(state.pushOp(FeatureGraphOpBuilders.makeOp(FeatureGraphOpCode.SWEEP, {
      a: xHint,
      b: curves.length == 0 ? none
        : try FeatureGraphFieldReader.readUnitVec3(fields, ["normal"], none, 'sweep "${f.id}" normal'),
      c: curves.length == 0 ? none
        : try FeatureGraphFieldReader.readRawVec3(fields, ["origin"], none, 'sweep "${f.id}" origin'),
      p0: pathOffset,
      p1: pathPts.length,
      profileLoopOffset: loopOffset,
      profileLoopCount: 1 + holeLoops.length,
      flags: opFlags,
      tag: tag,
      tagFields: curves
    })));
  }

  public static function encodeHelix(state:FeatureGraphBuildState, f:BlueprintFeature,
      tag:String):Result<Int, String> {
    final fields = f.fields;
    final helixOwner = 'helix "${f.id}"';
    final profileSegs = try FeatureGraphGeometry2D.resolveCurveSegments(fields, state.defaultCurveSegs, helixOwner);
    final radius = try FeatureGraphFieldReader.requireLength(fields, [
      "radius",
      "majorRadius",
      "major_radius",
      "coilRadius",
      "coil_radius"
    ], helixOwner);
    final endRadiusOpt = FeatureGraphFieldReader.readOptionalLength(fields,
      ["endRadius", "end_radius", "topRadius", "top_radius"]);

    final profSpec = try FeatureGraphGeometry2D.readHelixProfile(fields, profileSegs, helixOwner);
    final outerLoop = profSpec.outer;
    final holeLoops = profSpec.holes;
    final consumedTopHeight = profSpec.consumedTopHeight;

    final turnsOpt = FeatureGraphFieldReader.readOptionalScalar(fields, ["turns", "revolutions"]);
    final pitchOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["pitch", "lead"]);
    final heightKeys = consumedTopHeight
      ? ["helixHeight", "helix_height", "axialHeight", "axial_height", "length"]
      : ["helixHeight", "helix_height", "axialHeight", "axial_height", "height", "length"];
    final heightOpt = FeatureGraphFieldReader.readOptionalLength(fields, heightKeys);

    final dims = switch PartFeatureSemantics.resolveHelixDims(radius, endRadiusOpt, pitchOpt, heightOpt, turnsOpt) {
      case Ok(d): d;
      case Err(reason): return Err('FeatureGraph $helixOwner: $reason');
    };

    final helixOrigin:Vec3 = if (fields.exists("origin")) {
      try FeatureGraphFieldReader.readRawVec3(fields, ["origin"], {x: 0.0, y: 0.0, z: 0.0}, '$helixOwner origin');
    } else {
      {
        x: FeatureGraphFieldReader.readLength(fields, ["x", "ox", "origin_x"], 0.0),
        y: FeatureGraphFieldReader.readLength(fields, ["y", "oy", "origin_y"], 0.0),
        z: FeatureGraphFieldReader.readLength(fields, ["z", "oz", "origin_z"], 0.0)
      };
    };
    final helixAxis = try FeatureGraphFieldReader.readUnitVec3(fields, ["axis", "zAxis", "z_axis"],
      {x: 0.0, y: 0.0, z: 1.0}, '$helixOwner axis');
    final hasHelixX = fields.exists("xAxis") || fields.exists("x_axis");
    final helixXOpt:Null<Vec3> = if (hasHelixX) {
      try FeatureGraphFieldReader.readUnitVec3(fields, ["xAxis", "x_axis"], {x: 1.0, y: 0.0, z: 0.0},
        '$helixOwner xAxis');
    } else {
      null;
    };
    final startAngleDeg = try FeatureGraphFieldReader.readOptionalAngleDeg(fields,
      ["startAngle", "start_angle", "start"], 0.0, '$helixOwner startAngle');
    if (!Math.isFinite(startAngleDeg)) {
      return Err('FeatureGraph $helixOwner startAngle must be finite');
    }
    final explicitLeft:Null<Bool> = (fields.exists("leftHanded") || fields.exists("left_handed"))
      ? FeatureGraphFieldReader.readBool(fields, ["leftHanded", "left_handed"], false)
      : null;
    final leftHanded = switch PartFeatureSemantics.resolveHelixLeftHanded(explicitLeft,
      FeatureGraphFieldReader.readString(fields, ["handedness", "hand"])) {
        case Ok(v): v;
        case Err(reason): return Err('FeatureGraph $helixOwner: $reason');
      };
    final segsPerTurn =
      switch PartFeatureSemantics.resolveHelixSegmentsPerTurn(FeatureGraphFieldReader.readOptionalScalar(fields,
      ["segmentsPerTurn", "segments_per_turn", "helixSegments", "helix_segments"])) {
        case Ok(v): v;
        case Err(reason): return Err('FeatureGraph $helixOwner: $reason');
      };

    final generated = try FeatureGraphCurveOps.generateHelixPath({
      origin: helixOrigin,
      axis: helixAxis,
      radius: dims.radius,
      endRadius: dims.endRadius,
      height: dims.height,
      turns: dims.turns,
      startAngleDeg: startAngleDeg,
      leftHanded: leftHanded,
      segmentsPerTurn: segsPerTurn,
      xAxis: helixXOpt
    });
    final pathPts = generated.points;
    final xHint = generated.initialXAxis;

    final boolModeStr = FeatureGraphFieldReader.readString(fields, ["boolean", "operation"]);
    final hasTargetField = fields.exists("target") || fields.exists("source") || fields.exists("first");
    final effectiveBool = if (boolModeStr != null && boolModeStr.trim() != "") {
      boolModeStr.trim().toLowerCase();
    } else if (hasTargetField) {
      "union";
    } else {
      "new";
    };
    final boolOpcode = switch PartFeatureSemantics.parseSolidOperationMode(effectiveBool, true) {
      case Ok(NewSolid): 0;
      case Ok(Combine(Fuse)): FeatureGraphOpCode.FUSE;
      case Ok(Combine(Cut)): FeatureGraphOpCode.CUT;
      case Ok(Combine(Common)): FeatureGraphOpCode.COMMON;
      case Err(_):
        return Err('FeatureGraph $helixOwner unknown boolean mode "$effectiveBool"');
    };
    var targetIdx = FeatureGraphOpCode.NO_INPUT;
    if (boolOpcode != 0) {
      final targetId = FeatureGraphFieldReader.readString(fields, ["target", "source", "first"]);
      targetIdx = targetId != null ? (state.idToOpIndex.get(targetId) ?? -1) : state.lastSolidIdx;
      if (targetIdx < 0) {
        return Err('FeatureGraph $helixOwner boolean "$effectiveBool" requires a valid target feature');
      }
    }

    final loopOffset = state.profileLoopCounts.length;
    FeatureGraphGeometry2D.appendProfileLoop(state.profileXy, state.profileLoopCounts, state.profileLoopZ,
      FeatureGraphGeometry2D.normalizeLoopWinding(outerLoop, true), 0.0);
    for (holeLoop in holeLoops) {
      FeatureGraphGeometry2D.appendProfileLoop(state.profileXy, state.profileLoopCounts, state.profileLoopZ,
        FeatureGraphGeometry2D.normalizeLoopWinding(holeLoop, false), 0.0);
    }
    final pathOffset = state.appendPath(pathPts);
    final sweepIdx = state.pushOp(FeatureGraphOpBuilders.makeOp(FeatureGraphOpCode.SWEEP, {
      a: xHint,
      p0: pathOffset,
      p1: pathPts.length,
      profileLoopOffset: loopOffset,
      profileLoopCount: 1 + holeLoops.length,
      tag: boolOpcode == 0 ? tag : ""
    }));
    if (boolOpcode != 0) {
      state.consumed.set(targetIdx, true);
      state.consumed.set(sweepIdx, true);
      return Ok(state.pushOp(FeatureGraphOpBuilders.makeOp(boolOpcode, {
        target: targetIdx,
        tool: sweepIdx,
        tag: tag
      })));
    }
    return Ok(sweepIdx);
  }

  public static function buildThreadToolProgram(spec:PartFeatureSemantics.ResolvedThreadSpec,
      origin:Vec3, axis:Vec3, ?xAxis:Vec3):Result<FeatureGraphProgram.FeatureGraphProgramData, String> {
    final groove = PartFeatureSemantics.buildThreadGrooveProfile(spec);
    final state = FeatureGraphBuildState(FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS);
    final starts = spec.starts > 0 ? spec.starts : 1;
    final startStepDeg = 360.0 / starts;
    final grooveLoop = FeatureGraphGeometry2D.normalizeLoopWinding(groove.profile, true);
    var combinedIdx = FeatureGraphOpCode.NO_INPUT;
    for (s in 0...starts) {
      final generated = try FeatureGraphCurveOps.generateHelixPath({
        origin: origin,
        axis: axis,
        radius: groove.spineRadius,
        endRadius: groove.spineRadius,
        height: spec.length,
        turns: spec.turns,
        startAngleDeg: spec.startAngleDeg + s * startStepDeg,
        leftHanded: spec.leftHanded,
        segmentsPerTurn: spec.segmentsPerTurn,
        xAxis: xAxis
      });
      final loopOffset = state.profileLoopCounts.length;
      FeatureGraphGeometry2D.appendProfileLoop(state.profileXy, state.profileLoopCounts, state.profileLoopZ,
        grooveLoop, 0.0);
      final pathOffset = state.appendPath(generated.points);
      final xHint = generated.initialXAxis;
      final sweepIdx = state.pushOp(FeatureGraphOpBuilders.makeOp(FeatureGraphOpCode.SWEEP, {
        a: xHint,
        b: axis,
        c: origin,
        p0: pathOffset,
        p1: generated.points.length,
        profileLoopOffset: loopOffset,
        profileLoopCount: 1,
        flags: FeatureGraphOpCode.FLAG_SWEEP_LOCK_AXIS,
        tag: starts == 1 && spec.leadInChamfer <= 0.0 ? "thread-groove" : 'thread-groove-$s'
      }));
      if (combinedIdx < 0) {
        combinedIdx = sweepIdx;
      } else {
        state.consumed.set(combinedIdx, true);
        state.consumed.set(sweepIdx, true);
        combinedIdx = state.pushOp(FeatureGraphOpBuilders.makeOp(FeatureGraphOpCode.FUSE, {
          target: combinedIdx,
          tool: sweepIdx,
          tag: s == starts - 1 && spec.leadInChamfer <= 0.0 ? "thread-groove" : ""
        }));
      }
    }
    if (spec.leadInChamfer > 1e-6) {
      final chamfIdx = appendThreadChamferOp(state, spec, origin, axis, xAxis);
      state.consumed.set(combinedIdx, true);
      state.consumed.set(chamfIdx, true);
      combinedIdx = state.pushOp(FeatureGraphOpBuilders.makeOp(FeatureGraphOpCode.FUSE, {
        target: combinedIdx,
        tool: chamfIdx,
        tag: "thread-groove"
      }));
    }
    return Ok(FeatureGraphProgram.FeatureGraphProgramData(state.ops, state.profileXy, state.profileLoopCounts,
      state.profileLoopZ, state.pathXyz, state.pathPointCounts, combinedIdx, Map(), Map()));
  }

  static function appendThreadChamferOp(state:FeatureGraphBuildState,
      spec:PartFeatureSemantics.ResolvedThreadSpec, origin:Vec3, axis:Vec3, ?xAxis:Vec3):Int {
    final c = spec.leadInChamfer;
    final clr = Math.max(0.05, c * 0.25);
    final rMajor = spec.majorDiameter * 0.5;
    final rMinor = spec.minorDiameter * 0.5;
    final profile:Array<FeatureGraphLowerer.LoweredPoint2D> = if (spec.internal) {
      final rIn = Math.max(0.05, rMinor - clr);
      final rOut = rMinor + c;
      [{x: rIn, y: -clr}, {x: rOut + clr, y: -clr}, {x: rOut, y: 0.0}, {x: rIn, y: c + clr}];
    } else {
      final rIn = Math.max(0.05, rMajor - c);
      final rOut = rMajor + clr;
      [{x: rIn, y: -clr}, {x: rOut, y: -clr}, {x: rOut, y: c + clr}, {x: rMajor, y: c}];
    };
    final loopOffset = state.profileLoopCounts.length;
    FeatureGraphGeometry2D.appendProfileLoop(state.profileXy, state.profileLoopCounts, state.profileLoopZ,
      FeatureGraphGeometry2D.normalizeLoopWinding(profile, true), 0.0);
    return state.pushOp(FeatureGraphOpBuilders.makeOp(FeatureGraphOpCode.REVOLVE, {
      a: origin,
      b: axis,
      c: xAxis ?? {x: 0.0, y: 0.0, z: 0.0},
      p0: 360.0,
      p1: state.defaultCurveSegs,
      profileLoopOffset: loopOffset,
      profileLoopCount: 1,
      tag: "thread-chamfer"
    }));
  }

  public static function encodeThread(state:FeatureGraphBuildState, f:BlueprintFeature,
      tag:String):Result<Int, String> {
    final fields = f.fields;
    final threadOwner = 'thread "${f.id}"';
    final targetId = FeatureGraphFieldReader.readString(fields, ["target", "source", "first"]);
    final targetIdx = targetId != null ? (state.idToOpIndex.get(targetId) ?? -1) : state.lastSolidIdx;
    if (targetIdx < 0) {
      return Err('FeatureGraph $threadOwner requires a target solid');
    }

    final pitchOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["pitch", "lead"]);
    final majorOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["majorDiameter", "major_diameter"]);
    final diaOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["diameter"]);
    final nomOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["nominalDiameter", "nominal_diameter"]);
    final minorOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["minorDiameter", "minor_diameter"]);
    final lengthOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["length", "height"]);
    final sideStr = FeatureGraphFieldReader.readString(fields, ["side"]);
    final sideInternal = if (sideStr != null) {
      switch sideStr.trim().toLowerCase() {
        case "external": false;
        case "internal": true;
        case other: return Err('FeatureGraph $threadOwner unknown side "$other" (expected external or internal)');
      }
    } else {
      false;
    };
    final hasBoolInternal = fields.exists("internal") || fields.exists("is_internal") || fields.exists("isInternal");
    final internal = hasBoolInternal
      ? FeatureGraphFieldReader.readBool(fields, ["internal", "is_internal", "isInternal"], false)
      : sideInternal;
    if (hasBoolInternal && sideStr != null && internal != sideInternal) {
      return Err('FeatureGraph $threadOwner conflicting side="$sideStr" and internal=$internal');
    }
    final cosmetic = FeatureGraphFieldReader.readBool(fields, ["cosmetic"], false);
    final explicitLeft:Null<Bool> = (fields.exists("leftHanded") || fields.exists("left_handed"))
      ? FeatureGraphFieldReader.readBool(fields, ["leftHanded", "left_handed"], false)
      : null;
    final handedness = FeatureGraphFieldReader.readString(fields, ["handedness", "hand"]);
    final startAngleDeg = try FeatureGraphFieldReader.readOptionalAngleDeg(fields,
      ["startAngle", "start_angle", "start"], 0.0, '$threadOwner startAngle');
    final segsOpt = FeatureGraphFieldReader.readOptionalScalar(fields,
      ["segmentsPerTurn", "segments_per_turn", "threadSegments", "thread_segments"]);
    final startsOpt = FeatureGraphFieldReader.readOptionalScalar(fields, ["starts", "num_starts", "numStarts"]);
    final leadInOpt = FeatureGraphFieldReader.readOptionalLength(fields,
      ["leadInChamfer", "lead_in_chamfer", "chamfer"]);

    final spec = switch PartFeatureSemantics.resolveThreadSpec({
      majorDiameter: majorOpt,
      diameter: diaOpt,
      nominalDiameter: nomOpt,
      minorDiameter: minorOpt,
      pitch: pitchOpt,
      length: lengthOpt,
      internal: internal,
      explicitLeftHanded: explicitLeft,
      handedness: handedness,
      cosmetic: cosmetic,
      startAngleDeg: startAngleDeg,
      segmentsPerTurn: segsOpt,
      starts: startsOpt,
      leadInChamfer: leadInOpt
    }) {
      case Ok(v): v;
      case Err(reason): return Err('FeatureGraph $threadOwner: $reason');
    };

    final threadOrigin:Vec3 = if (fields.exists("origin")) {
      try FeatureGraphFieldReader.readRawVec3(fields, ["origin"], {x: 0.0, y: 0.0, z: 0.0}, '$threadOwner origin');
    } else {
      {
        x: FeatureGraphFieldReader.readLength(fields, ["x", "ox", "origin_x"], 0.0),
        y: FeatureGraphFieldReader.readLength(fields, ["y", "oy", "origin_y"], 0.0),
        z: FeatureGraphFieldReader.readLength(fields, ["z", "oz", "origin_z"], 0.0)
      };
    };
    final threadAxis = try FeatureGraphFieldReader.readUnitVec3(fields, ["axis", "zAxis", "z_axis"],
      {x: 0.0, y: 0.0, z: 1.0}, '$threadOwner axis');
    final hasXAxis = fields.exists("xAxis") || fields.exists("x_axis");
    final threadXOpt:Null<Vec3> = if (hasXAxis) {
      try FeatureGraphFieldReader.readUnitVec3(fields, ["xAxis", "x_axis"], {x: 1.0, y: 0.0, z: 0.0},
        '$threadOwner xAxis');
    } else {
      null;
    };

    if (spec.cosmetic) {
      // Cosmetic thread leaves target solid intact without cutting helical flutes.
      return Ok(targetIdx);
    }

    final groove = PartFeatureSemantics.buildThreadGrooveProfile(spec);
    final starts = spec.starts > 0 ? spec.starts : 1;
    final startStepDeg = 360.0 / starts;
    final grooveLoop = FeatureGraphGeometry2D.normalizeLoopWinding(groove.profile, true);
    var curTargetIdx = targetIdx;
    for (s in 0...starts) {
      final generated = try FeatureGraphCurveOps.generateHelixPath({
        origin: threadOrigin,
        axis: threadAxis,
        radius: groove.spineRadius,
        endRadius: groove.spineRadius,
        height: spec.length,
        turns: spec.turns,
        startAngleDeg: spec.startAngleDeg + s * startStepDeg,
        leftHanded: spec.leftHanded,
        segmentsPerTurn: spec.segmentsPerTurn,
        xAxis: threadXOpt
      });
      final pathPts = generated.points;
      final xHint = generated.initialXAxis;
      final loopOffset = state.profileLoopCounts.length;
      FeatureGraphGeometry2D.appendProfileLoop(state.profileXy, state.profileLoopCounts, state.profileLoopZ,
        grooveLoop, 0.0);
      final pathOffset = state.appendPath(pathPts);
      final sweepIdx = state.pushOp(FeatureGraphOpBuilders.makeOp(FeatureGraphOpCode.SWEEP, {
        a: xHint,
        b: threadAxis,
        c: threadOrigin,
        p0: pathOffset,
        p1: pathPts.length,
        profileLoopOffset: loopOffset,
        profileLoopCount: 1,
        flags: FeatureGraphOpCode.FLAG_SWEEP_LOCK_AXIS
      }));
      state.consumed.set(curTargetIdx, true);
      state.consumed.set(sweepIdx, true);
      final isFinal = (s == starts - 1) && !(spec.leadInChamfer > 1e-6);
      curTargetIdx = state.pushOp(FeatureGraphOpBuilders.makeOp(FeatureGraphOpCode.CUT, {
        target: curTargetIdx,
        tool: sweepIdx,
        tag: isFinal ? tag : ""
      }));
    }
    if (spec.leadInChamfer > 1e-6) {
      final chamfIdx = appendThreadChamferOp(state, spec, threadOrigin, threadAxis, threadXOpt);
      state.consumed.set(curTargetIdx, true);
      state.consumed.set(chamfIdx, true);
      curTargetIdx = state.pushOp(FeatureGraphOpBuilders.makeOp(FeatureGraphOpCode.CUT, {
        target: curTargetIdx,
        tool: chamfIdx,
        tag: tag
      }));
    }
    return Ok(curTargetIdx);
  }

  public static function encodeRib(state:FeatureGraphBuildState, kind:String, f:BlueprintFeature,
      tag:String):Result<Int, String> {
    final fields = f.fields;
    final ribOwner = 'rib "${f.id}"';
    final ribSegs = try FeatureGraphGeometry2D.resolveCurveSegments(fields, state.defaultCurveSegs, ribOwner);
    final thickness = try FeatureGraphFieldReader.requireLength(fields,
      ["thickness", "wallThickness", "wall_thickness"], ribOwner);
    final draftDeg = try FeatureGraphFieldReader.readOptionalAngleDeg(fields,
      ["draft", "draftDeg", "draft_deg", "taper", "taperDeg", "taper_deg"], 0.0, '$ribOwner draft');
    final rawSide = FeatureGraphFieldReader.readString(fields, ["side", "alignment", "align"]);

    final planeToken = FeatureGraphFieldReader.readString(fields, ["plane"]);
    var defaultX:Vec3 = {x: 1.0, y: 0.0, z: 0.0};
    var defaultZ:Vec3 = {x: 0.0, y: 0.0, z: 1.0};
    if (planeToken != null) {
      final basis = switch PartFeatureSemantics.resolvePlaneBasis(planeToken) {
        case Ok(b): b;
        case Err(reason): return Err('FeatureGraph $ribOwner: $reason');
      };
      defaultX = {x: basis.xx, y: basis.xy, z: basis.xz};
      defaultZ = {x: basis.nx, y: basis.ny, z: basis.nz};
    }
    final ribOrigin:Vec3 = if (fields.exists("origin")) {
      try FeatureGraphFieldReader.readRawVec3(fields, ["origin"], {x: 0.0, y: 0.0, z: 0.0}, '$ribOwner origin');
    } else {
      {
        x: FeatureGraphFieldReader.readLength(fields, ["x", "ox", "origin_x"], 0.0),
        y: FeatureGraphFieldReader.readLength(fields, ["y", "oy", "origin_y"], 0.0),
        z: FeatureGraphFieldReader.readLength(fields, ["z", "oz", "origin_z"], 0.0)
      };
    };
    final zDir = try FeatureGraphFieldReader.readUnitVec3(fields, ["axis", "zAxis", "z_axis", "normal"], defaultZ,
      '$ribOwner axis');
    final hasXAxis = fields.exists("xAxis") || fields.exists("x_axis");
    final xDir = if (hasXAxis) {
      try FeatureGraphFieldReader.readUnitVec3(fields, ["xAxis", "x_axis"], defaultX, '$ribOwner xAxis');
    } else if (planeToken != null) {
      defaultX;
    } else {
      FeatureGraphCurveOps.canonicalPerpendicularX(zDir);
    };

    final modeStr = FeatureGraphFieldReader.readString(fields, ["mode"]);
    final explicitOpen = FeatureGraphFieldReader.readBool(fields, ["open", "openWeb", "open_web", "web"], false)
      || kind == "web_rib" || kind == "web-rib"
      || (modeStr != null && (modeStr.trim().toLowerCase() == "web"
      || modeStr.trim().toLowerCase() == "open"
      || modeStr.trim().toLowerCase() == "open_web"));
    final explicitClosed = modeStr != null && (modeStr.trim().toLowerCase() == "gusset"
      || modeStr.trim().toLowerCase() == "closed"
      || modeStr.trim().toLowerCase() == "profile");
    final hasPathField = fields.exists("path");
    final hasShapeOrProfile = fields.exists("shape") || fields.exists("profile");
    final depthOpt = FeatureGraphFieldReader.readOptionalLength(fields,
      ["depth", "webHeight", "web_height", "extrudeHeight", "extrude_height", "height", "amount"]);
    final pointsIsTwoVerts = switch fields.get("points") {
      case List(arr) if (arr.length == 2): true;
      default: false;
    };
    final isOpenWeb = !explicitClosed
      && (hasPathField || explicitOpen || (!hasShapeOrProfile && (pointsIsTwoVerts || depthOpt != null)));

    final ribSpec = switch PartFeatureSemantics.resolveRibSpec(isOpenWeb, thickness, depthOpt, draftDeg, rawSide,
      false, true) {
        case Ok(s): s;
        case Err(reason): return Err('FeatureGraph $ribOwner: $reason');
      };
    final sideFlag = switch ribSpec.side {
      case Midplane: FeatureGraphOpCode.RIB_FLAG_NONE;
      case Positive: FeatureGraphOpCode.RIB_FLAG_SIDE_POSITIVE;
      case Negative: FeatureGraphOpCode.RIB_FLAG_SIDE_NEGATIVE;
    };

    final boolModeStr = FeatureGraphFieldReader.readString(fields, ["boolean", "operation"]);
    final hasTargetField = fields.exists("target") || fields.exists("source") || fields.exists("first");
    final effectiveBool = if (boolModeStr != null && boolModeStr.trim() != "") {
      boolModeStr.trim().toLowerCase();
    } else if (hasTargetField) {
      "union";
    } else {
      "new";
    };
    final boolOpcode = switch PartFeatureSemantics.parseSolidOperationMode(effectiveBool, true) {
      case Ok(NewSolid): 0;
      case Ok(Combine(Fuse)): FeatureGraphOpCode.FUSE;
      case Ok(Combine(Cut)): FeatureGraphOpCode.CUT;
      case Ok(Combine(Common)): FeatureGraphOpCode.COMMON;
      case Err(_):
        return Err('FeatureGraph $ribOwner unknown boolean mode "$effectiveBool"');
    };
    var targetIdx = FeatureGraphOpCode.NO_INPUT;
    if (boolOpcode != 0) {
      final targetId = FeatureGraphFieldReader.readString(fields, ["target", "source", "first"]);
      targetIdx = targetId != null ? (state.idToOpIndex.get(targetId) ?? -1) : state.lastSolidIdx;
      if (targetIdx < 0) {
        return Err('FeatureGraph $ribOwner boolean "$effectiveBool" requires a valid target feature');
      }
    }

    final loopOffset = state.profileLoopCounts.length;
    var loopCount = 0;
    var ribFlags = sideFlag;
    var depthVal = 0.0;

    if (isOpenWeb) {
      final polyVal = fields.get("path") ?? fields.get("points");
      if (polyVal == null) {
        return Err('FeatureGraph $ribOwner open-web rib requires path or points (at least 2 2D points)');
      }
      final openPoly = try FeatureGraphGeometry2D.readOpenPolyline2D(polyVal, '$ribOwner path');
      FeatureGraphGeometry2D.appendProfileLoop(state.profileXy, state.profileLoopCounts, state.profileLoopZ,
        openPoly, 0.0);
      loopCount = 1;
      ribFlags = ribFlags | FeatureGraphOpCode.RIB_FLAG_OPEN_WEB;
      depthVal = ribSpec.signedDepth;
    } else {
      final outerLoop = try FeatureGraphGeometry2D.readProfileLoop(fields, false, ribSegs, ribOwner);
      final holeLoops:Array<Array<Pt2>> = [];
      final holesVal = fields.get("holes");
      if (holesVal != null) {
        if (holesVal is List(items)) {
          for (idx in 0...items.length) {
            holeLoops.push(try FeatureGraphGeometry2D.readHoleLoop(items[idx], ribSegs, '$ribOwner holes[$idx]'));
          }
        } else {
          return Err('FeatureGraph $ribOwner holes must be a list of 2D point loops or shape descriptors');
        }
      }
      FeatureGraphGeometry2D.appendProfileLoop(state.profileXy, state.profileLoopCounts, state.profileLoopZ,
        FeatureGraphGeometry2D.normalizeLoopWinding(outerLoop, true), 0.0);
      for (holeLoop in holeLoops) {
        FeatureGraphGeometry2D.appendProfileLoop(state.profileXy, state.profileLoopCounts, state.profileLoopZ,
          FeatureGraphGeometry2D.normalizeLoopWinding(holeLoop, false), 0.0);
      }
      loopCount = 1 + holeLoops.length;
    }

    if (boolOpcode == FeatureGraphOpCode.FUSE && targetIdx >= 0) {
      state.consumed.set(targetIdx, true);
      return Ok(state.pushOp(FeatureGraphOpBuilders.makeOp(FeatureGraphOpCode.RIB, {
        target: targetIdx,
        a: ribOrigin,
        b: xDir,
        c: zDir,
        p0: thickness,
        p1: depthVal,
        p2: draftDeg,
        profileLoopOffset: loopOffset,
        profileLoopCount: loopCount,
        flags: ribFlags,
        tag: tag
      })));
    }
    if (boolOpcode != 0 && targetIdx >= 0) {
      final ribIdx = state.pushOp(FeatureGraphOpBuilders.makeOp(FeatureGraphOpCode.RIB, {
        a: ribOrigin,
        b: xDir,
        c: zDir,
        p0: thickness,
        p1: depthVal,
        p2: draftDeg,
        profileLoopOffset: loopOffset,
        profileLoopCount: loopCount,
        flags: ribFlags
      }));
      state.consumed.set(targetIdx, true);
      state.consumed.set(ribIdx, true);
      return Ok(state.pushOp(FeatureGraphOpBuilders.makeOp(boolOpcode, {
        target: targetIdx,
        tool: ribIdx,
        tag: tag
      })));
    }
    return Ok(state.pushOp(FeatureGraphOpBuilders.makeOp(FeatureGraphOpCode.RIB, {
      a: ribOrigin,
      b: xDir,
      c: zDir,
      p0: thickness,
      p1: depthVal,
      p2: draftDeg,
      profileLoopOffset: loopOffset,
      profileLoopCount: loopCount,
      flags: ribFlags,
      tag: tag
    })));
  }

  /** The `curves` of a profile feature: its sketch, its face, then a curve per edge. Empty when it names none. */
  static function readProfileNames(f:BlueprintFeature, outer:Array<Pt2>,
      holes:Array<Array<Pt2>>):Result<Array<String>, String> {
    final names = FeatureGraphFieldReader.readStringList(f.fields, ["curves"]) ?? [];
    var edgeCount = outer.length;
    for (hole in holes) edgeCount += hole.length;
    return names.length == 0 || names.length == edgeCount + 2 ? Ok(names)
      : Err('FeatureGraph ${f.kind} "${f.id}" curves must give a sketch, a face and one curve per profile edge');
  }

  public static function encodeExtrude(state:FeatureGraphBuildState, f:BlueprintFeature,
      tag:String):Result<Int, String> {
    final fields = f.fields;
    final outerLoop = try FeatureGraphGeometry2D.readProfileLoop(fields, false, state.defaultCurveSegs,
      'extrude "${f.id}"');
    final holeLoops:Array<Array<Pt2>> = [];
    final holesVal = fields.get("holes");
    if (holesVal != null) {
      if (holesVal is List(items)) {
        for (idx in 0...items.length) {
          holeLoops.push(try FeatureGraphGeometry2D.readHoleLoop(items[idx], state.defaultCurveSegs,
            'extrude "${f.id}" holes[$idx]'));
        }
      } else {
        return Err('FeatureGraph extrude "${f.id}" holes must be a list of 2D point loops or shape descriptors');
      }
    }
    final shapeKindOpt = FeatureGraphFieldReader.readString(fields, ["shape"]);
    final extrudeHeightKeys = if (shapeKindOpt != null) {
      switch shapeKindOpt.trim().toLowerCase() {
        case "rect", "rectangle", "rounded_rect", "rounded-rect", "rounded-rectangle", "rounded_rectangle":
          ["amount", "distance", "depth", "thickness", "extrudeHeight", "extrude_height", "length"];
        case "slot", "capsule", "stadium":
          ["amount", "distance", "depth", "thickness", "extrudeHeight", "extrude_height", "height"];
        default:
          ["amount", "distance", "depth", "thickness", "extrudeHeight", "extrude_height", "height", "length"];
      }
    } else {
      ["height", "amount", "distance", "depth", "thickness", "length"];
    };
    final throughAll = FeatureGraphFieldReader.readBool(fields, ["through_all", "throughAll"], false);
    final symmetric = FeatureGraphFieldReader.readBool(fields, ["symmetric"], false);
    final draftDeg = try FeatureGraphFieldReader.readOptionalAngleDeg(fields,
      ["draft", "draftDeg", "draft_deg", "taper", "taperDeg", "taper_deg"], 0.0, 'extrude "${f.id}" draft');
    if (!PartFeatureSemantics.isValidDraftAngleDeg(draftDeg)) {
      return Err('FeatureGraph extrude "${f.id}" draft angle must be finite and in (-85, 85) degrees (got $draftDeg)');
    }
    var ox = FeatureGraphFieldReader.readLength(fields, ["x", "ox", "origin_x"], 0.0);
    var oy = FeatureGraphFieldReader.readLength(fields, ["y", "oy", "origin_y"], 0.0);
    var oz = FeatureGraphFieldReader.readLength(fields, ["z", "oz", "origin_z"], 0.0);
    final zDir = try FeatureGraphFieldReader.readUnitVec3(fields, ["axis", "zAxis", "z_axis", "normal"],
      {x: 0.0, y: 0.0, z: 1.0}, 'extrude "${f.id}" axis');
    final hasXAxis = fields.exists("xAxis") || fields.exists("x_axis");
    final xDir = if (hasXAxis) {
      try FeatureGraphFieldReader.readUnitVec3(fields, ["xAxis", "x_axis"], {x: 1.0, y: 0.0, z: 0.0},
        'extrude "${f.id}" xAxis');
    } else {
      FeatureGraphCurveOps.canonicalPerpendicularX(zDir);
    };

    final rawMode = FeatureGraphFieldReader.readString(fields, ["mode", "operation"]);
    var targetIdx = FeatureGraphOpCode.NO_INPUT;
    var combineOpCode = 0;
    if (rawMode != null) {
      final mode = switch PartFeatureSemantics.parseExtrudeOperation(rawMode) {
        case Ok(v): v;
        case Err(reason): return Err('FeatureGraph extrude "${f.id}": $reason');
      };
      switch mode {
        case ExtrudeCut, ExtrudePocket: combineOpCode = FeatureGraphOpCode.CUT;
        case ExtrudeFuse, ExtrudePad: combineOpCode = FeatureGraphOpCode.FUSE;
        case ExtrudeCommon: combineOpCode = FeatureGraphOpCode.COMMON;
        case ExtrudeNew:
      }
      if (combineOpCode != 0) {
        final targetId = FeatureGraphFieldReader.readString(fields, ["target"]);
        targetIdx = targetId != null ? (state.idToOpIndex.get(targetId) ?? -1) : state.lastSolidIdx;
        if (targetIdx < 0) return Err('FeatureGraph extrude "${f.id}" mode "$rawMode" requires a target solid');
      }
    }

    var height:Float;
    if (throughAll) {
      if (targetIdx < 0) {
        final targetId = FeatureGraphFieldReader.readString(fields, ["target"]);
        targetIdx = targetId != null ? (state.idToOpIndex.get(targetId) ?? -1) : state.lastSolidIdx;
      }
      if (targetIdx < 0) {
        return Err('FeatureGraph extrude "${f.id}" through_all requires a target solid');
      }
      final tb = state.estimateOpBounds(targetIdx);
      if (tb == null) {
        return Err('FeatureGraph extrude "${f.id}" could not estimate target bounds for through_all');
      }
      final backMargin = Math.abs(draftDeg) > 1e-9 ? 0.01 : 0.25;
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
        dx: zDir.x,
        dy: zDir.y,
        dz: zDir.z
      }, symmetric,
        {backMargin: backMargin, exitMargin: 0.5}) {
          case Ok(s): s;
          case Err(reason): return Err('FeatureGraph extrude "${f.id}": $reason');
        };
      ox += zDir.x * span.startOffset;
      oy += zDir.y * span.startOffset;
      oz += zDir.z * span.startOffset;
      height = span.endOffset - span.startOffset;
    } else {
      height = try FeatureGraphFieldReader.requireLength(fields, extrudeHeightKeys, 'extrude "${f.id}"');
      if (!Math.isFinite(height) || Math.abs(height) <= 1e-12) {
        return Err('FeatureGraph extrude "${f.id}" requires finite nonzero height');
      }
    }

    final loopOffset = state.profileLoopCounts.length;
    FeatureGraphGeometry2D.appendProfileLoop(state.profileXy, state.profileLoopCounts, state.profileLoopZ,
      FeatureGraphGeometry2D.normalizeLoopWinding(outerLoop, true), 0.0);
    for (holeLoop in holeLoops) {
      FeatureGraphGeometry2D.appendProfileLoop(state.profileXy, state.profileLoopCounts, state.profileLoopZ,
        FeatureGraphGeometry2D.normalizeLoopWinding(holeLoop, false), 0.0);
    }
    final names = try readProfileNames(f, outerLoop, holeLoops);
    final extTag = combineOpCode != 0 ? "" : tag;
    final extIdx = state.pushOp(FeatureGraphOpBuilders.makeOp(FeatureGraphOpCode.EXTRUDE, {
      a: {x: ox, y: oy, z: oz},
      b: xDir,
      c: zDir,
      p0: height,
      p1: draftDeg,
      profileLoopOffset: loopOffset,
      profileLoopCount: 1 + holeLoops.length,
      tag: extTag,
      tagFields: names
    }));
    if (combineOpCode != 0 && targetIdx >= 0) {
      state.consumed.set(targetIdx, true);
      state.consumed.set(extIdx, true);
      return Ok(state.pushOp(FeatureGraphOpBuilders.makeOp(combineOpCode, {
        target: targetIdx,
        tool: extIdx,
        tag: tag
      })));
    }
    return Ok(extIdx);
  }

  public static function encodeRevolve(state:FeatureGraphBuildState, f:BlueprintFeature,
      tag:String):Result<Int, String> {
    final fields = f.fields;
    final outerLoop = try FeatureGraphGeometry2D.readProfileLoop(fields, false, state.defaultCurveSegs,
      'revolve "${f.id}"');
    final holeLoops:Array<Array<Pt2>> = [];
    final holesVal = fields.get("holes");
    if (holesVal != null) {
      if (holesVal is List(items)) {
        for (idx in 0...items.length) {
          holeLoops.push(try FeatureGraphGeometry2D.readHoleLoop(items[idx], state.defaultCurveSegs,
            'revolve "${f.id}" holes[$idx]'));
        }
      } else {
        return Err('FeatureGraph revolve "${f.id}" holes must be a list of 2D point loops or shape descriptors');
      }
    }
    final angleDeg = try FeatureGraphFieldReader.readOptionalAngleDeg(fields, ["angle", "angleDeg", "angle_deg"],
      360.0, 'revolve "${f.id}" angle');
    if (!Math.isFinite(angleDeg) || angleDeg <= 1e-6 || angleDeg > 360.0 + 1e-9) {
      return Err('FeatureGraph revolve "${f.id}" angle must be in (0, 360] degrees (got $angleDeg)');
    }
    final segs = FeatureGraphFieldReader.readOptionalLength(fields,
      ["segments", "circularSegments", "circular_segments"]) ?? 0.0;
    final ox = FeatureGraphFieldReader.readLength(fields, ["x", "ox", "origin_x"], 0.0);
    final oy = FeatureGraphFieldReader.readLength(fields, ["y", "oy", "origin_y"], 0.0);
    final oz = FeatureGraphFieldReader.readLength(fields, ["z", "oz", "origin_z"], 0.0);
    final axisDir = try FeatureGraphFieldReader.readUnitVec3(fields, ["axis", "zAxis", "z_axis"],
      {x: 0.0, y: 0.0, z: 1.0}, 'revolve "${f.id}" axis');
    final hasXAxis = fields.exists("xAxis") || fields.exists("x_axis") || fields.exists("radialAxis")
      || fields.exists("radial_axis");
    final xDir = if (hasXAxis) {
      try FeatureGraphFieldReader.readUnitVec3(fields, ["xAxis", "x_axis", "radialAxis", "radial_axis"],
        {x: 1.0, y: 0.0, z: 0.0}, 'revolve "${f.id}" xAxis');
    } else {
      {x: 0.0, y: 0.0, z: 0.0};
    };
    final names = try readProfileNames(f, outerLoop, holeLoops);
    final loopOffset = state.profileLoopCounts.length;
    FeatureGraphGeometry2D.appendProfileLoop(state.profileXy, state.profileLoopCounts, state.profileLoopZ,
      FeatureGraphGeometry2D.normalizeLoopWinding(outerLoop, true), 0.0);
    for (holeLoop in holeLoops) {
      FeatureGraphGeometry2D.appendProfileLoop(state.profileXy, state.profileLoopCounts, state.profileLoopZ,
        FeatureGraphGeometry2D.normalizeLoopWinding(holeLoop, false), 0.0);
    }
    return Ok(state.pushOp(FeatureGraphOpBuilders.makeOp(FeatureGraphOpCode.REVOLVE, {
      a: {x: ox, y: oy, z: oz},
      b: axisDir,
      c: xDir,
      p0: angleDeg,
      p1: segs,
      profileLoopOffset: loopOffset,
      profileLoopCount: 1 + holeLoops.length,
      tag: tag,
      tagFields: names
    })));
  }
}
