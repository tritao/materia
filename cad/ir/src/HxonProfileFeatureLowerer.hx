package materia.cad.ir;

import materia.cad.ir.FeatureGraphCurveOps.Vec3;
import materia.cad.ir.FeatureGraphLowerer.LoweredPoint2D;
import materia.cad.ir.FeatureGraphLowerer.LoweredProfile2D;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphOpCode;
import materia.cad.ir.HxonFeatureLowerer.HxonLowererState;
import materia.cad.ir.HxonLowererValues.HxonLoweredPath3D;
import materia.component.Blueprint.BlueprintFeature;
import std.document.Block;
import std.expression.Value;

/**
 * Internal 3D profile- and curve-driven feature lowering helpers (`extrude`, `revolve`, `loft`,
 * `sweep`, `helix`, `rib`) for `FeatureGraphLowerer`.
 */
class HxonProfileFeatureLowerer {
  /** How far above its sketch a pocket starts, so that no skin is left. */
  static inline final POCKET_CLEARANCE = 1e-5;

  public static function lowerExtrude(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final srcKey = HxonLowererValues.fieldRefId(node, "source");
    final prof = srcKey != null ? state.profileOf(srcKey) : null;
    if (prof == null) return false;

    final rawOp = HxonLowererValues.resolveText(eval, '$prefix.operation', "new");
    final hasExplicitOp = node.field("operation") != null;
    final rawMode:Null<String> = node.field("mode") != null
      ? HxonLowererValues.resolveText(eval, '$prefix.mode', "")
      : null;
    final opMode = switch PartFeatureSemantics.resolveExtrudeOperation(rawOp, hasExplicitOp, rawMode) {
      case Ok(v): v;
      case Err(_): return false;
    };

    final amountOpt = node.field("amount") != null ? HxonLowererValues.resolveOptNum(eval, '$prefix.amount') : null;
    final distOpt = node.field("distance") != null ? HxonLowererValues.resolveOptNum(eval, '$prefix.distance') : null;
    if ((node.field("amount") != null && amountOpt == null)
      || (node.field("distance") != null && distOpt == null)) {
      return false;
    }
    final throughAll = HxonLowererValues.resolveBool(eval, '$prefix.through_all', false);
    final extent = switch PartFeatureSemantics.resolveExtrudeExtent(amountOpt, distOpt, throughAll) {
      case Ok(v): v;
      case Err(_): return false;
    };

    final isPad = opMode == ExtrudePad;
    final isPocket = opMode == ExtrudePocket;
    final isCut = opMode == ExtrudeCut;
    final isFuse = opMode == ExtrudeFuse;
    final isCommon = opMode == ExtrudeCommon;
    final combinesTarget = isPad || isPocket || isCut || isFuse || isCommon;

    final hasTarget = HxonLowererState.hasRef(node, "target");
    final explicitTargetId = hasTarget ? state.solidInput(node, "target") : null;
    if (hasTarget && explicitTargetId == null) return false;
    final supportRef = (isPad || isPocket) && srcKey != null ? state.profileSupportLookup.get(srcKey) : null;
    final supportSolidId = explicitTargetId
      ?? (if (supportRef != null) state.resolveRef(supportRef) else if (combinesTarget) state.solidInput(node,
      "target") else null);
    if (combinesTarget && supportSolidId == null) return false;
    // A plain extrusion only measures against its target, so it starts a solid of its own.
    state.inputId = combinesTarget ? supportSolidId : null;
    if (throughAll && supportSolidId == null) return false;

    final plane = prof.plane;
    final planeNormal:Vec3 = {x: plane.nx, y: plane.ny, z: plane.nz};
    final rawDir = (isPad || isPocket)
      ? planeNormal
      : HxonLowererValues.resolveUnitVec3(eval, '$prefix.direction', {x: 0.0, y: 0.0, z: 1.0});
    if (rawDir == null) return false;

    final dirDotNormal = FeatureGraphCurveOps.dot3(rawDir, planeNormal);
    if (Math.abs(dirDotNormal) < 1.0 - 1e-9) return false;

    final reversed = HxonLowererValues.resolveBool(eval, '$prefix.reversed', false);
    final symmetric = HxonLowererValues.resolveBool(eval, '$prefix.symmetric', false);
    final draftDeg = HxonLowererValues.resolveAngleDeg(eval, '$prefix.draft', 0.0);
    if (!PartFeatureSemantics.isValidDraftAngleDeg(draftDeg)) return false;

    final hasDraft = Math.abs(draftDeg) > 1e-9;
    final sign = (isPocket ? -1.0 : 1.0) * (reversed ? -1.0 : 1.0);
    final extrudeDir = FeatureGraphCurveOps.scale3(rawDir, sign);
    final snappedDir = HxonLowererValues.snapCardinalAxis(rawDir);
    final names = state.geometry == null || hasDraft ? null : prof.names;
    if (names == null && state.documentNames()) return false;
    final toolId = if (!combinesTarget) featId else featId + (state.geometry == null ? "__tool" : "-tool");
    final planeOrigin:Vec3 = {x: plane.ox, y: plane.oy, z: plane.oz};
    final planeXDir:Vec3 = {x: plane.xx, y: plane.xy, z: plane.xz};
    final planeYDir:Vec3 = {x: plane.yx, y: plane.yy, z: plane.yz};

    var amount = 0.0;
    var startShift = 0.0;
    switch extent {
      case FixedExtent(d):
        amount = d;
      case ThroughAllExtent:
        final tid = supportSolidId;
        if (tid == null) return false;
        final tb = state.estimateTargetBounds(tid);
        if (tb == null) return false;
        final backMargin = hasDraft ? 0.01 : 0.25;
        final span = switch PartFeatureSemantics.computeThroughAllSpan({
          minX: tb.minX,
          minY: tb.minY,
          minZ: tb.minZ,
          maxX: tb.maxX,
          maxY: tb.maxY,
          maxZ: tb.maxZ
        }, {
          ox: planeOrigin.x,
          oy: planeOrigin.y,
          oz: planeOrigin.z,
          dx: extrudeDir.x,
          dy: extrudeDir.y,
          dz: extrudeDir.z
        }, symmetric, {
          backMargin: backMargin,
          exitMargin: 0.5
        }) {
          case Ok(s): s;
          case Err(_): return false;
        };
        // A pocket goes down from its sketch, so it must not reach what stands above.
        startShift = isPocket && names != null ? -POCKET_CLEARANCE : span.startOffset;
        amount = span.endOffset - startShift;
    }

    final effSymmetric = throughAll ? false : symmetric;
    final effOrigin = startShift != 0.0
      ? HxonLowererValues.add3(planeOrigin, FeatureGraphCurveOps.scale3(extrudeDir, startShift))
      : planeOrigin;

    if (names == null && prof.isRectangle && prof.holes.length == 0 && snappedDir != null && !combinesTarget
      && !hasDraft) {
      final w = prof.width;
      final h = prof.height;
      final snappedExtrude = FeatureGraphCurveOps.scale3(snappedDir, sign);
      final halfSpan = HxonLowererValues.add3(FeatureGraphCurveOps.scale3(planeXDir, w * 0.5),
        FeatureGraphCurveOps.scale3(planeYDir, h * 0.5));
      final hx = Math.abs(halfSpan.x);
      final hy = Math.abs(halfSpan.y);
      final hz = Math.abs(halfSpan.z);
      final startVec = effSymmetric
        ? FeatureGraphCurveOps.scale3(snappedExtrude, -amount * 0.5)
        : {x: 0.0, y: 0.0, z: 0.0};
      final endVec = effSymmetric
        ? FeatureGraphCurveOps.scale3(snappedExtrude, amount * 0.5)
        : FeatureGraphCurveOps.scale3(snappedExtrude, amount);
      final xmin = effOrigin.x - hx + Math.min(startVec.x, endVec.x);
      final xmax = effOrigin.x + hx + Math.max(startVec.x, endVec.x);
      final ymin = effOrigin.y - hy + Math.min(startVec.y, endVec.y);
      final ymax = effOrigin.y + hy + Math.max(startVec.y, endVec.y);
      final zmin = effOrigin.z - hz + Math.min(startVec.z, endVec.z);
      final zmax = effOrigin.z + hz + Math.max(startVec.z, endVec.z);
      state.loweredFeatures.push(BlueprintFeature(toolId, "box", [
        "x" => Number(xmax - xmin, "length"),
        "y" => Number(ymax - ymin, "length"),
        "z" => Number(zmax - zmin, "length"),
        "ox" => Number(xmin, "length"),
        "oy" => Number(ymin, "length"),
        "oz" => Number(zmin, "length"),
        "align" => List([Text("min"), Text("min"), Text("min")])
      ]));
      state.boxMetaById.set(toolId, {
        xmin: xmin,
        xmax: xmax,
        ymin: ymin,
        ymax: ymax,
        zmin: zmin,
        zmax: zmax,
        faceHoles: Map()
      });
    } else if (names == null && prof.isCircle && prof.holes.length == 0 && !combinesTarget && !hasDraft) {
      final radius = prof.width;
      final fromVal = effSymmetric ? -amount * 0.5 : 0.0;
      final toVal = effSymmetric ? amount * 0.5 : amount;
      state.loweredFeatures.push(BlueprintFeature(toolId, "cylinder", [
        "radius" => Number(radius, "length"),
        "from" => Number(fromVal, "length"),
        "to" => Number(toVal, "length"),
        "origin_x" => Number(effOrigin.x, "length"),
        "origin_y" => Number(effOrigin.y, "length"),
        "origin_z" => Number(effOrigin.z, "length"),
        "axis" => List([Number(extrudeDir.x, ""), Number(extrudeDir.y, ""), Number(extrudeDir.z, "")])
      ]));
      state.cylMetaById.set(toolId, {
        origin: effOrigin,
        axis: extrudeDir,
        from: fromVal,
        to: toVal,
        radius: radius,
        faceHoles: Map()
      });
    } else if (names == null && (prof.shapeKind == "rounded_rect" || prof.shapeKind == "slot")
      && prof.holes.length == 0) {
      final signedNormalDir = FeatureGraphCurveOps.dot3(extrudeDir, planeNormal) >= 0.0 ? 1.0 : -1.0;
      final origin = effSymmetric
        ? HxonLowererValues.add3(effOrigin, FeatureGraphCurveOps.scale3(planeNormal, -amount * 0.5))
        : effOrigin;
      final heightVal = effSymmetric ? amount : amount * signedNormalDir;
      final featFields:Map<String, Value> = [
        "height" => Number(heightVal, "length"),
        "x" => Number(origin.x, "length"),
        "y" => Number(origin.y, "length"),
        "z" => Number(origin.z, "length"),
        "xAxis" => List([Number(planeXDir.x, ""), Number(planeXDir.y, ""), Number(planeXDir.z, "")]),
        "axis" => List([Number(planeNormal.x, ""), Number(planeNormal.y, ""), Number(planeNormal.z, "")])
      ];
      if (hasDraft) featFields.set("draft", Number(draftDeg, ""));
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
      state.loweredFeatures.push(BlueprintFeature(toolId, "extrude", featFields));
    } else {
      final signedNormalDir = FeatureGraphCurveOps.dot3(extrudeDir, planeNormal) >= 0.0 ? 1.0 : -1.0;
      final nudge = if (throughAll) 0.0 else if (names != null)(isPocket ? POCKET_CLEARANCE : 0.0) else if (isPocket)
        0.02 else if (isPad) 0.01 else 0.0;
      final baseOrigin = effSymmetric
        ? HxonLowererValues.add3(effOrigin, FeatureGraphCurveOps.scale3(planeNormal, -amount * 0.5))
        : HxonLowererValues.add3(effOrigin, FeatureGraphCurveOps.scale3(planeNormal, -signedNormalDir * nudge));
      final totalAmt = effSymmetric ? amount : (amount + nudge);
      final heightVal = effSymmetric ? totalAmt : totalAmt * signedNormalDir;
      final outerPts = names?.outline ?? HxonSketchLowerer.resolveProfileOuterPoints(prof);
      if (outerPts.length < 3) return false;
      final featFields:Map<String, Value> = [
        "points" => HxonLowererValues.encodePoint2DList(outerPts),
        "height" => Number(heightVal, "length"),
        "x" => Number(baseOrigin.x, "length"),
        "y" => Number(baseOrigin.y, "length"),
        "z" => Number(baseOrigin.z, "length"),
        "xAxis" => List([Number(planeXDir.x, ""), Number(planeXDir.y, ""), Number(planeXDir.z, "")]),
        "axis" => List([Number(planeNormal.x, ""), Number(planeNormal.y, ""), Number(planeNormal.z, "")])
      ];
      if (hasDraft) featFields.set("draft", Number(draftDeg, ""));
      if (names != null) {
        featFields.set("curves", names.encode());
        // A pocket is one feature in the document, so its walls carry its own name.
        if (isPocket) featFields.set("name_tag", Text(featId));
      }
      if (prof.holes.length > 0) {
        featFields.set("holes", List([for (holeLoop in prof.holes) HxonLowererValues.encodePoint2DList(holeLoop)]));
      }
      state.loweredFeatures.push(BlueprintFeature(toolId, "extrude", featFields));
      if (!combinesTarget && !hasDraft) {
        final ac = HxonLowererValues.polygonRegionAreaCentroid(outerPts, prof.holes);
        if (ac != null) {
          final loZ = Math.min(0.0, heightVal);
          final hiZ = Math.max(0.0, heightVal);
          if (hiZ > loZ + 1e-6) {
            state.extrudeCapMetaById.set(toolId, {
              origin: baseOrigin,
              xDir: planeXDir,
              yDir: planeYDir,
              normal: planeNormal,
              from: loZ,
              to: hiZ,
              outer: outerPts,
              holes: prof.holes,
              centroidU: ac.cx,
              centroidV: ac.cy,
              area: ac.area,
              faceHoles: Map()
            });
          }
        }
      }
    }

    if (combinesTarget && supportSolidId != null) {
      final boolKind = switch opMode {
        case ExtrudePad, ExtrudeFuse: "fuse";
        case ExtrudePocket, ExtrudeCut: "cut";
        case ExtrudeCommon: "common";
        case ExtrudeNew: "fuse";
      };
      state.loweredFeatures.push(BlueprintFeature(featId, boolKind, [
        "first" => Text(supportSolidId),
        "second" => Text(toolId)
      ]));
      state.consumed.set(supportSolidId, true);
      state.consumed.set(toolId, true);
    }
    return true;
  }

  public static function lowerRevolve(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final srcKey = HxonLowererValues.fieldRefId(node, "source");
    final prof = srcKey != null ? state.profileOf(srcKey) : null;
    if (prof == null) return false;

    final names = state.geometry == null ? null : prof.names;
    if (names == null && state.documentNames()) return false;
    final profOuter = names?.outline ?? HxonSketchLowerer.resolveProfileOuterPoints(prof);
    if (profOuter.length < 3) return false;

    final daRef = HxonLowererValues.fieldRefId(node, "datum_axis");
    final da = daRef != null ? state.resolveDatumAxisRef(daRef) : null;
    if (node.field("datum_axis") != null && da == null) return false;

    var axisDir = da != null
      ? da.direction
      : HxonLowererValues.resolveUnitVec3(eval, '$prefix.axis', {x: 0.0, y: 0.0, z: 1.0});
    var angleDeg = HxonLowererValues.resolveAngleDeg(eval, '$prefix.angle', 360.0);
    if (axisDir == null || !Math.isFinite(angleDeg) || Math.abs(angleDeg) <= 1e-6) return false;
    if (angleDeg < 0.0) {
      axisDir = FeatureGraphCurveOps.scale3(axisDir, -1.0);
      angleDeg = -angleDeg;
    }
    if (angleDeg > 360.0 + 1e-6) return false;
    if (angleDeg > 360.0) angleDeg = 360.0;

    final axOrigin:Vec3 = da != null
      ? da.origin
      : {
        x: HxonLowererValues.resolveNum(eval, '$prefix.origin_x', 0.0),
        y: HxonLowererValues.resolveNum(eval, '$prefix.origin_y', 0.0),
        z: HxonLowererValues.resolveNum(eval, '$prefix.origin_z', 0.0)
      };
    if (!Math.isFinite(axOrigin.x) || !Math.isFinite(axOrigin.y) || !Math.isFinite(axOrigin.z)) return false;

    final plane = prof.plane;
    final planeNormal:Vec3 = {x: plane.nx, y: plane.ny, z: plane.nz};
    final planeOrigin:Vec3 = {x: plane.ox, y: plane.oy, z: plane.oz};
    final planeXDir:Vec3 = {x: plane.xx, y: plane.xy, z: plane.xz};
    final planeYDir:Vec3 = {x: plane.yx, y: plane.yy, z: plane.yz};
    if (Math.abs(FeatureGraphCurveOps.dot3(axisDir, planeNormal)) > 1e-9
      || Math.abs(FeatureGraphCurveOps.dot3(FeatureGraphCurveOps.sub3(axOrigin, planeOrigin), planeNormal)) > 1e-6) {
      return false;
    }

    var radialDir = FeatureGraphCurveOps.norm3(FeatureGraphCurveOps.cross3(planeNormal, axisDir));
    var allNonNeg = true;
    var allNonPos = true;
    final rawOuter:Array<LoweredPoint2D> = [];
    for (pt in profOuter) {
      final world = HxonLowererValues.add3(HxonLowererValues.add3(planeOrigin,
        FeatureGraphCurveOps.scale3(planeXDir, pt.x)),
        FeatureGraphCurveOps.scale3(planeYDir, pt.y));
      final rel = FeatureGraphCurveOps.sub3(world, axOrigin);
      final r = FeatureGraphCurveOps.dot3(rel, radialDir);
      final z = FeatureGraphCurveOps.dot3(rel, axisDir);
      if (r < -1e-9) allNonNeg = false;
      if (r > 1e-9) allNonPos = false;
      rawOuter.push({x: r, y: z});
    }
    if (!allNonNeg && !allNonPos) return false;

    final flipRadial = !allNonNeg && allNonPos;
    if (flipRadial) radialDir = FeatureGraphCurveOps.scale3(radialDir, -1.0);
    final rzOuter:Array<LoweredPoint2D> = [];
    for (pt in rawOuter) {
      final r = flipRadial ? -pt.x : pt.x;
      rzOuter.push({x: r < 0.0 ? 0.0 : r, y: pt.y});
    }
    final rzHoles:Array<Array<LoweredPoint2D>> = [];
    for (holeLoop in prof.holes) {
      final projected:Array<LoweredPoint2D> = [];
      for (pt in holeLoop) {
        final world = HxonLowererValues.add3(HxonLowererValues.add3(planeOrigin,
          FeatureGraphCurveOps.scale3(planeXDir, pt.x)),
          FeatureGraphCurveOps.scale3(planeYDir, pt.y));
        final rel = FeatureGraphCurveOps.sub3(world, axOrigin);
        final r = FeatureGraphCurveOps.dot3(rel, radialDir);
        final z = FeatureGraphCurveOps.dot3(rel, axisDir);
        if (r <= 1e-9) return false;
        projected.push({x: r, y: z});
      }
      rzHoles.push(projected);
    }

    // The radial axis may turn the loops over.
    final turned = FeatureGraphProgram.signedArea2D(rzOuter) < 0.0;
    final revFields:Map<String, Value> = [
      "points" => HxonLowererValues.encodePoint2DList(FeatureGraphProgram.normalizeLoopWinding(rzOuter, true)),
      "angle" => Number(angleDeg, ""),
      "x" => Number(axOrigin.x, "length"),
      "y" => Number(axOrigin.y, "length"),
      "z" => Number(axOrigin.z, "length"),
      "axis" => List([Number(axisDir.x, ""), Number(axisDir.y, ""), Number(axisDir.z, "")]),
      "xAxis" => List([Number(radialDir.x, ""), Number(radialDir.y, ""), Number(radialDir.z, "")])
    ];
    if (rzHoles.length > 0) {
      revFields.set("holes", List([for (holeLoop in rzHoles)
        HxonLowererValues.encodePoint2DList(FeatureGraphProgram.normalizeLoopWinding(holeLoop, false))]));
    }
    if (names != null) revFields.set("curves", (turned ? names.reversedLoops() : names).encode());
    state.loweredFeatures.push(BlueprintFeature(featId, "revolve", revFields));
    return true;
  }

  public static function lowerLoft(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final secRefs = HxonLowererValues.fieldRefList(node, "sections");
    if (secRefs == null || secRefs.length < 2 || secRefs.length > FeatureGraphOpCode.MAX_LOFT_SECTIONS) return false;

    final seenSec = Map<String, Bool>();
    final profiles:Array<LoweredProfile2D> = [];
    for (key in secRefs) {
      if (seenSec.exists(key)) return false;
      seenSec.set(key, true);
      final prof = state.profileOf(key);
      if (prof == null || prof.holes.length > 0) return false;
      profiles.push(prof);
    }

    final basePlane = profiles[0].plane;
    final baseOrigin:Vec3 = {x: basePlane.ox, y: basePlane.oy, z: basePlane.oz};
    final baseX:Vec3 = {x: basePlane.xx, y: basePlane.xy, z: basePlane.xz};
    final baseY:Vec3 = {x: basePlane.yx, y: basePlane.yy, z: basePlane.yz};
    final baseN:Vec3 = {x: basePlane.nx, y: basePlane.ny, z: basePlane.nz};

    final exact = state.documentNames();
    final curves:Array<Value> = [];
    final sectionValues:Array<Value> = [];
    final stations:Array<Float> = [];
    for (prof in profiles) {
      final p = prof.plane;
      final pn:Vec3 = {x: p.nx, y: p.ny, z: p.nz};
      final facing = FeatureGraphCurveOps.dot3(pn, baseN);
      if (Math.abs(facing) < 1.0 - 1e-6) return false;
      final names = exact ? prof.names : null;
      if (exact) {
        // Exact sections lie on their own planes, all facing one way.
        if (names == null || facing < 1.0 - 1e-12) return false;
        if (names.encode() is List(values)) {
          for (value in values) curves.push(value);
        }
      }
      final rawPts = names?.outline ?? HxonSketchLowerer.resolveProfileOuterPoints(prof);
      if (rawPts.length < 3) return false;
      final pOrigin:Vec3 = {x: p.ox, y: p.oy, z: p.oz};
      final pX:Vec3 = {x: p.xx, y: p.xy, z: p.xz};
      final pY:Vec3 = {x: p.yx, y: p.yy, z: p.yz};
      final stationZ = FeatureGraphCurveOps.dot3(FeatureGraphCurveOps.sub3(pOrigin, baseOrigin), baseN);
      if (!Math.isFinite(stationZ)) return false;
      stations.push(stationZ);
      final projected:Array<LoweredPoint2D> = [];
      for (pt in rawPts) {
        final world = HxonLowererValues.add3(HxonLowererValues.add3(pOrigin, FeatureGraphCurveOps.scale3(pX, pt.x)),
          FeatureGraphCurveOps.scale3(pY, pt.y));
        final rel = FeatureGraphCurveOps.sub3(world, baseOrigin);
        projected.push({
          x: FeatureGraphCurveOps.dot3(rel, baseX),
          y: FeatureGraphCurveOps.dot3(rel, baseY)
        });
      }
      sectionValues.push(Record([
        "points" => HxonLowererValues.encodePoint2DList(projected),
        "z" => Number(stationZ, "length")
      ]));
    }

    var inc = true;
    var dec = true;
    for (k in 0...(stations.length - 1)) {
      final dz = stations[k + 1] - stations[k];
      if (!(dz > 1e-9)) inc = false;
      if (!(dz < -1e-9)) dec = false;
    }
    if (!inc && !dec) return false;

    final ruled = HxonLowererValues.resolveBool(state.eval, '$prefix.ruled', false);
    final spineKey = HxonLowererValues.fieldRefId(node, "spine");
    final spine = spineKey == null ? null : state.pathOf(spineKey);
    if (node.field("spine") != null && (spine == null || spine.closed || ruled)) return false;
    final loftFields:Map<String, Value> = [
      "sections" => List(sectionValues),
      "ruled" => Boolean(ruled),
      "x" => Number(baseOrigin.x, "length"),
      "y" => Number(baseOrigin.y, "length"),
      "z" => Number(baseOrigin.z, "length"),
      "xAxis" => List([Number(baseX.x, ""), Number(baseX.y, ""), Number(baseX.z, "")]),
      "axis" => List([Number(baseN.x, ""), Number(baseN.y, ""), Number(baseN.z, "")])
    ];
    if (exact) loftFields.set("curves", List(curves));
    if (spine != null) loftFields.set("path", encodePath(spine));
    state.loweredFeatures.push(BlueprintFeature(featId, "loft", loftFields));
    return true;
  }

  static function encodePath(path:HxonLoweredPath3D):Value return List([
    for (pt in path.points) List([Number(pt.x, "length"), Number(pt.y, "length"), Number(pt.z, "length")])
  ]);

  public static function lowerSweep(state:HxonLowererState, node:Block, featId:String):Bool {
    // Preserve clean Ok(null) fallback for edge-picked solid path sweeps.
    if (node.field("edge_name") != null || node.field("edge_geometry") != null) return false;
    final profKey = HxonLowererValues.fieldRefId(node, "profile");
    final pathKey = HxonLowererValues.fieldRefId(node, "path");
    final prof = profKey != null ? state.profileOf(profKey) : null;
    if (prof == null || pathKey == null || profKey == pathKey) return false;

    var spine:Null<HxonLoweredPath3D> = state.pathOf(pathKey);
    if (spine == null) {
      final pathProf = state.profileOf(pathKey);
      if (pathProf != null && pathProf.holes.length == 0) {
        final names = state.documentNames() ? pathProf.names : null;
        final loop2d = names?.outline ?? HxonSketchLowerer.resolveProfileOuterPoints(pathProf);
        if (loop2d.length >= 3) {
          final pp = pathProf.plane;
          spine = {
            plane: pp,
            points2d: loop2d,
            points: [for (pt in loop2d) HxonLowererValues.onPlane(pp, pt)],
            closed: true,
            curves: names == null ? null : [names.sketch].concat(names.outer)
          };
        }
      }
    }
    if (spine == null || spine.points.length < (spine.closed ? 3 : 2)) return false;

    final pathValue = encodePath(spine);
    if (state.documentNames()) {
      final names = prof.names;
      final pathCurves = spine.curves;
      if (names == null || pathCurves == null || spine.points.length > FeatureGraphOpCode.MAX_SWEEP_PATH_POINTS)
        return false;
      final curves = switch names.encode() {
        case List(values): values.concat([for (curve in pathCurves) Text(curve)]);
        default: return false;
      };
      final own = prof.plane;
      state.loweredFeatures.push(BlueprintFeature(featId, "sweep", [
        "points" => HxonLowererValues.encodePoint2DList(names.outline),
        "holes" => List([for (hole in prof.holes) HxonLowererValues.encodePoint2DList(hole)]),
        "path" => pathValue,
        "closed" => Boolean(spine.closed),
        "xAxis" => List([Number(own.xx, ""), Number(own.xy, ""), Number(own.xz, "")]),
        "normal" => List([Number(own.nx, ""), Number(own.ny, ""), Number(own.nz, "")]),
        "origin" => List([Number(own.ox, "length"), Number(own.oy, "length"), Number(own.oz, "length")]),
        "curves" => List(curves)
      ]));
      return true;
    }

    final profOuter = HxonSketchLowerer.resolveProfileOuterPoints(prof);
    if (profOuter.length < 3) return false;

    final p0 = spine.points[0];
    final p1 = spine.points[1];
    final seg0 = FeatureGraphCurveOps.sub3(p1, p0);
    final seg0Len = Math.sqrt(FeatureGraphCurveOps.dot3(seg0, seg0));
    if (seg0Len <= 1e-9) return false;

    final t0 = FeatureGraphCurveOps.scale3(seg0, 1.0 / seg0Len);
    final profPlane = prof.plane;
    final profOrig:Vec3 = {x: profPlane.ox, y: profPlane.oy, z: profPlane.oz};
    final profX:Vec3 = {x: profPlane.xx, y: profPlane.xy, z: profPlane.xz};
    final profY:Vec3 = {x: profPlane.yx, y: profPlane.yy, z: profPlane.yz};
    final profN:Vec3 = {x: profPlane.nx, y: profPlane.ny, z: profPlane.nz};
    // Profile plane must be perpendicular to initial tangent and pass through start point.
    if (Math.abs(FeatureGraphCurveOps.dot3(profN, t0)) < 1.0 - 1e-4
      || Math.abs(FeatureGraphCurveOps.dot3(FeatureGraphCurveOps.sub3(p0, profOrig), profN)) > 1e-3) {
      return false;
    }

    final sweepX = FeatureGraphCurveOps.norm3(FeatureGraphCurveOps.sub3(profX,
      FeatureGraphCurveOps.scale3(t0, FeatureGraphCurveOps.dot3(profX, t0))));
    final sweepY = FeatureGraphCurveOps.norm3(FeatureGraphCurveOps.cross3(t0, sweepX));
    function projectToSweepFrame(loop:Array<LoweredPoint2D>):Array<LoweredPoint2D> {
      return [for (pt in loop) {
        final world = HxonLowererValues.add3(HxonLowererValues.add3(profOrig, FeatureGraphCurveOps.scale3(profX, pt.x)),
          FeatureGraphCurveOps.scale3(profY, pt.y));
        final rel = FeatureGraphCurveOps.sub3(world, p0);
        {x: FeatureGraphCurveOps.dot3(rel, sweepX), y: FeatureGraphCurveOps.dot3(rel, sweepY)};
      }];
    }
    final sweepFields:Map<String, Value> = [
      "points" => HxonLowererValues.encodePoint2DList(projectToSweepFrame(profOuter)),
      "path" => pathValue,
      "closed" => Boolean(spine.closed),
      "xAxis" => List([Number(sweepX.x, ""), Number(sweepX.y, ""), Number(sweepX.z, "")])
    ];
    if (prof.holes.length > 0) {
      sweepFields.set("holes", List([
        for (h in prof.holes) HxonLowererValues.encodePoint2DList(projectToSweepFrame(h))
      ]));
    }
    state.loweredFeatures.push(BlueprintFeature(featId, "sweep", sweepFields));
    return true;
  }

  public static function lowerHelix(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final radius = HxonLowererValues.resolveOptNum(eval, '$prefix.radius');
    final endRadiusOpt = eval.hasBinding('$prefix.end_radius')
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.end_radius')
      : null;
    final pitchOpt = eval.hasBinding('$prefix.pitch') ? HxonLowererValues.resolveOptNum(eval, '$prefix.pitch') : null;
    final heightOpt = eval.hasBinding('$prefix.height')
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.height')
      : null;
    final turnsOpt = eval.hasBinding('$prefix.turns') ? HxonLowererValues.resolveOptNum(eval, '$prefix.turns') : null;
    final wireRadOpt = eval.hasBinding('$prefix.wire_radius')
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.wire_radius')
      : null;
    final wireDiaOpt = eval.hasBinding('$prefix.wire_diameter')
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.wire_diameter')
      : null;
    final segsOpt = eval.hasBinding('$prefix.segments_per_turn')
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.segments_per_turn')
      : null;
    if ((eval.hasBinding('$prefix.end_radius') && endRadiusOpt == null)
      || (eval.hasBinding('$prefix.pitch') && pitchOpt == null)
      || (eval.hasBinding('$prefix.height') && heightOpt == null)
      || (eval.hasBinding('$prefix.turns') && turnsOpt == null)
      || (node.field("wire_radius") != null && wireRadOpt == null)
      || (node.field("wire_diameter") != null && wireDiaOpt == null)
      || (eval.hasBinding('$prefix.segments_per_turn') && segsOpt == null)) {
      return false;
    }

    final hasLeftHanded = node.field("left_handed") != null || node.field("leftHanded") != null;
    final explicitLeftHanded:Null<Bool> = hasLeftHanded
      ? HxonLowererValues.resolveBool(eval,
      node.field("left_handed") != null ? '$prefix.left_handed' : '$prefix.leftHanded', false)
      : null;
    final handedness:Null<String> = node.field("handedness") != null
      ? HxonLowererValues.resolveText(eval, '$prefix.handedness', "")
      : null;
    final spec = switch PartFeatureSemantics.resolveHelixSpec({
      radius: radius,
      endRadius: endRadiusOpt,
      pitch: pitchOpt,
      height: heightOpt,
      turns: turnsOpt,
      hasProfile: node.field("profile") != null,
      wireRadius: wireRadOpt,
      wireDiameter: wireDiaOpt,
      startAngleDeg: HxonLowererValues.resolveAngleDeg(eval, '$prefix.start_angle', 0.0),
      explicitLeftHanded: explicitLeftHanded,
      handedness: handedness,
      segmentsPerTurn: segsOpt,
      operation: HxonLowererValues.resolveText(eval, '$prefix.operation', "new"),
      hasTarget: node.field("target") != null,
      allowOpAliases: false
    }) {
      case Ok(v): v;
      case Err(_): return false;
    };

    final daRef = HxonLowererValues.fieldRefId(node, "datum_axis");
    final da = daRef != null ? state.resolveDatumAxisRef(daRef) : null;
    if (node.field("datum_axis") != null && da == null) return false;
    final axis = da != null
      ? da.direction
      : HxonLowererValues.resolveUnitVec3(eval, '$prefix.axis', {x: 0.0, y: 0.0, z: 1.0});
    if (axis == null) return false;
    final ox = da != null ? da.origin.x : HxonLowererValues.resolveNum(eval, '$prefix.origin_x', 0.0);
    final oy = da != null ? da.origin.y : HxonLowererValues.resolveNum(eval, '$prefix.origin_y', 0.0);
    final oz = da != null ? da.origin.z : HxonLowererValues.resolveNum(eval, '$prefix.origin_z', 0.0);
    if (!Math.isFinite(ox) || !Math.isFinite(oy) || !Math.isFinite(oz)) return false;

    final helixFields:Map<String, Value> = [
      "radius" => Number(spec.dims.radius, "length"),
      "endRadius" => Number(spec.dims.endRadius, "length"),
      "pitch" => Number(spec.dims.pitch, "length"),
      "height" => Number(spec.dims.height, "length"),
      "turns" => Number(spec.dims.turns, ""),
      "origin" => List([Number(ox, "length"), Number(oy, "length"), Number(oz, "length")]),
      "axis" => List([Number(axis.x, ""), Number(axis.y, ""), Number(axis.z, "")]),
      "startAngle" => Number(spec.startAngleDeg, ""),
      "leftHanded" => Boolean(spec.leftHanded),
      "segmentsPerTurn" => Number(spec.segmentsPerTurn, "")
    ];
    if (node.field("x_axis") != null) {
      final xAx = HxonLowererValues.resolveUnitVec3(eval, '$prefix.x_axis', {x: 1.0, y: 0.0, z: 0.0});
      if (xAx == null) return false;
      helixFields.set("xAxis", List([Number(xAx.x, ""), Number(xAx.y, ""), Number(xAx.z, "")]));
    }

    switch spec.section {
      case ProfileSection:
        final profKey = HxonLowererValues.fieldRefId(node, "profile");
        final prof = profKey != null ? state.profileOf(profKey) : null;
        if (prof == null) return false;
        final outerPts = prof.names?.outline ?? HxonSketchLowerer.resolveProfileOuterPoints(prof);
        if (outerPts.length < 3) return false;
        helixFields.set("points", HxonLowererValues.encodePoint2DList(outerPts));
        if (prof.holes.length > 0) {
          helixFields.set("holes", List([for (h in prof.holes) HxonLowererValues.encodePoint2DList(h)]));
        }
      case WireSection(wr):
        helixFields.set("wireRadius", Number(wr, "length"));
    }

    if (spec.operation is Combine(boolOp)) {
      final targetId = state.solidInput(node, "target");
      if (targetId == null) return false;
      if (state.documentNames()) {
        state.pushTool(featId, "helix", helixFields, {
          kind: PartFeatureSemantics.booleanOpToken(boolOp),
          target: targetId
        }, "fg0");
        return true;
      }
      helixFields.set("target", Text(targetId));
      helixFields.set("boolean", Text(PartFeatureSemantics.booleanOpToken(boolOp)));
      state.consumed.set(targetId, true);
    }
    state.pushTool(featId, "helix", helixFields, null, state.documentNames() ? "fg0" : null);
    return true;
  }

  public static function lowerRib(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    var targetId:Null<String> = null;
    // Without a target or a body of its own to join, a rib is a separate solid.
    if (HxonLowererState.hasRef(node, "target") || state.scope.named != null) {
      targetId = state.solidInput(node, "target");
      if (targetId == null) return false;
    }

    final pathKey = HxonLowererValues.fieldRefId(node, "path");
    final profKey = HxonLowererValues.fieldRefId(node, "profile");
    final srcKey = HxonLowererValues.fieldRefId(node, "source");
    if (PartFeatureSemantics.validateRibSectionRefs(node.field("path") != null, node.field("profile") != null,
      node.field("source") != null).isErr()) {
      return false;
    }

    final openPath:Null<HxonLoweredPath3D> = if (pathKey != null) {
      state.pathOf(pathKey);
    } else if (profKey == null && srcKey != null) {
      state.pathOf(srcKey);
    } else {
      null;
    };

    final closedProf:Null<LoweredProfile2D> = if (openPath == null) {
      final key = profKey ?? srcKey;
      key != null ? state.profileOf(key) : null;
    } else {
      null;
    };

    if (openPath == null && closedProf == null) return false;

    final rawDepth = eval.hasBinding('$prefix.depth') ? HxonLowererValues.resolveOptNum(eval, '$prefix.depth') : null;
    final ribSpec = switch PartFeatureSemantics.resolveRibSpec(openPath != null,
      HxonLowererValues.resolveOptNum(eval, '$prefix.thickness'), rawDepth,
      HxonLowererValues.resolveAngleDeg(eval, '$prefix.draft', 0.0),
      HxonLowererValues.resolveText(eval, '$prefix.side', "midplane"),
      HxonLowererValues.resolveBool(eval, '$prefix.reversed', false), false) {
        case Ok(v): v;
        case Err(_): return false;
      };

    final ribFields:Map<String, Value> = [
      "thickness" => Number(ribSpec.thickness, "length"),
      "side" => Text(PartFeatureSemantics.ribSideToken(ribSpec.side))
    ];
    if (Math.abs(ribSpec.draftDeg) > 1e-12) ribFields.set("draft", Number(ribSpec.draftDeg, ""));
    final exact = state.documentNames();
    if (targetId != null && !exact) {
      ribFields.set("target", Text(targetId));
      state.consumed.set(targetId, true);
    }

    if (openPath != null) {
      final pl = openPath.plane;
      ribFields.set("path", HxonLowererValues.encodePoint2DList(openPath.web ?? openPath.points2d));
      ribFields.set("depth", Number(ribSpec.signedDepth, "length"));
      ribFields.set("origin", List([
        Number(pl.ox, "length"),
        Number(pl.oy, "length"),
        Number(pl.oz, "length")
      ]));
      ribFields.set("xAxis", List([Number(pl.xx, ""), Number(pl.xy, ""), Number(pl.xz, "")]));
      ribFields.set("axis", List([Number(pl.nx, ""), Number(pl.ny, ""), Number(pl.nz, "")]));
    } else if (closedProf != null) {
      final outerPts = closedProf.names?.outline ?? HxonSketchLowerer.resolveProfileOuterPoints(closedProf);
      if (outerPts.length < 3) return false;
      final pl = closedProf.plane;
      ribFields.set("points", HxonLowererValues.encodePoint2DList(outerPts));
      if (closedProf.holes.length > 0) {
        ribFields.set("holes", List([for (h in closedProf.holes) HxonLowererValues.encodePoint2DList(h)]));
      }
      ribFields.set("origin", List([
        Number(pl.ox, "length"),
        Number(pl.oy, "length"),
        Number(pl.oz, "length")
      ]));
      ribFields.set("xAxis", List([Number(pl.xx, ""), Number(pl.xy, ""), Number(pl.xz, "")]));
      ribFields.set("axis", List([Number(pl.nx, ""), Number(pl.ny, ""), Number(pl.nz, "")]));
    }

    state.pushTool(featId, "rib", ribFields, exact && targetId != null ? {kind: "fuse", target: targetId} : null,
      exact ? "fg0" : null);
    return true;
  }

  public static function lowerThread(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final targetId = state.solidInput(node, "target");
    if (targetId == null) return false;

    final pitchOpt = HxonLowererValues.resolveOptNum(eval, '$prefix.pitch');
    final majorOpt = eval.hasBinding('$prefix.major_diameter')
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.major_diameter')
      : null;
    final diaOpt = eval.hasBinding('$prefix.diameter')
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.diameter')
      : null;
    final nomOpt = eval.hasBinding('$prefix.nominal_diameter')
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.nominal_diameter')
      : null;
    final minorOpt = eval.hasBinding('$prefix.minor_diameter')
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.minor_diameter')
      : null;
    final lengthOpt = HxonLowererValues.resolveOptNum(eval, '$prefix.length');
    final segsOpt = eval.hasBinding('$prefix.segments_per_turn')
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.segments_per_turn')
      : null;
    final startsOpt = eval.hasBinding('$prefix.starts')
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.starts')
      : null;
    final leadInOpt = eval.hasBinding('$prefix.lead_in_chamfer')
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.lead_in_chamfer')
      : null;
    if ((eval.hasBinding('$prefix.major_diameter') && majorOpt == null)
      || (eval.hasBinding('$prefix.diameter') && diaOpt == null)
      || (eval.hasBinding('$prefix.nominal_diameter') && nomOpt == null)
      || (eval.hasBinding('$prefix.minor_diameter') && minorOpt == null)
      || (eval.hasBinding('$prefix.segments_per_turn') && segsOpt == null)
      || (eval.hasBinding('$prefix.starts') && startsOpt == null)
      || (eval.hasBinding('$prefix.lead_in_chamfer') && leadInOpt == null)) {
      return false;
    }

    final sideToken = HxonLowererValues.resolveText(eval, '$prefix.side', "external").trim().toLowerCase();
    if (sideToken != "external" && sideToken != "internal") return false;
    final hasExplicitInternal = node.field("is_internal") != null || node.field("internal") != null;
    final internal = if (node.field("is_internal") != null) {
      HxonLowererValues.resolveBool(eval, '$prefix.is_internal', false);
    } else if (node.field("internal") != null) {
      HxonLowererValues.resolveBool(eval, '$prefix.internal', false);
    } else {
      sideToken == "internal";
    };
    if (hasExplicitInternal && node.field("side") != null && internal != (sideToken == "internal")) {
      return false;
    }
    final cosmetic = HxonLowererValues.resolveBool(eval, '$prefix.cosmetic', false);
    final hasLeftHanded = node.field("left_handed") != null || node.field("leftHanded") != null;
    final explicitLeftHanded:Null<Bool> = hasLeftHanded
      ? HxonLowererValues.resolveBool(eval,
      node.field("left_handed") != null ? '$prefix.left_handed' : '$prefix.leftHanded', false)
      : null;
    final handedness:Null<String> = node.field("handedness") != null
      ? HxonLowererValues.resolveText(eval, '$prefix.handedness', "")
      : null;
    final spec = switch PartFeatureSemantics.resolveThreadSpec({
      majorDiameter: majorOpt,
      diameter: diaOpt,
      nominalDiameter: nomOpt,
      minorDiameter: minorOpt,
      pitch: pitchOpt,
      length: lengthOpt,
      internal: internal,
      explicitLeftHanded: explicitLeftHanded,
      handedness: handedness,
      cosmetic: cosmetic,
      startAngleDeg: HxonLowererValues.resolveAngleDeg(eval, '$prefix.start_angle', 0.0),
      segmentsPerTurn: segsOpt,
      starts: startsOpt,
      leadInChamfer: leadInOpt
    }) {
      case Ok(v): v;
      case Err(_): return false;
    };

    final daRef = HxonLowererValues.fieldRefId(node, "datum_axis");
    final da = daRef != null ? state.resolveDatumAxisRef(daRef) : null;
    if (node.field("datum_axis") != null && da == null) return false;
    final axis = da != null
      ? da.direction
      : HxonLowererValues.resolveUnitVec3(eval, '$prefix.axis', {x: 0.0, y: 0.0, z: 1.0});
    if (axis == null) return false;
    final ox = da != null ? da.origin.x : HxonLowererValues.resolveNum(eval, '$prefix.origin_x', 0.0);
    final oy = da != null ? da.origin.y : HxonLowererValues.resolveNum(eval, '$prefix.origin_y', 0.0);
    final oz = da != null ? da.origin.z : HxonLowererValues.resolveNum(eval, '$prefix.origin_z', 0.0);
    if (!Math.isFinite(ox) || !Math.isFinite(oy) || !Math.isFinite(oz)) return false;

    final threadFields:Map<String, Value> = [
      "target" => Text(targetId),
      "majorDiameter" => Number(spec.majorDiameter, "length"),
      "minorDiameter" => Number(spec.minorDiameter, "length"),
      "pitch" => Number(spec.pitch, "length"),
      "length" => Number(spec.length, "length"),
      "origin" => List([Number(ox, "length"), Number(oy, "length"), Number(oz, "length")]),
      "axis" => List([Number(axis.x, ""), Number(axis.y, ""), Number(axis.z, "")]),
      "startAngle" => Number(spec.startAngleDeg, ""),
      "internal" => Boolean(spec.internal),
      "leftHanded" => Boolean(spec.leftHanded),
      "cosmetic" => Boolean(spec.cosmetic),
      "starts" => Number(spec.starts, ""),
      "leadInChamfer" => Number(spec.leadInChamfer, "length"),
      "segmentsPerTurn" => Number(spec.segmentsPerTurn, "")
    ];
    var xAxis:Null<Vec3> = null;
    if (node.field("x_axis") != null) {
      xAxis = HxonLowererValues.resolveUnitVec3(eval, '$prefix.x_axis', {x: 1.0, y: 0.0, z: 0.0});
      if (xAxis == null) return false;
      threadFields.set("xAxis", List([Number(xAxis.x, ""), Number(xAxis.y, ""), Number(xAxis.z, "")]));
    }

    if (state.documentNames()) {
      if (spec.cosmetic) {
        state.loweredFeatures.push(BlueprintFeature(featId, "place", ["source" => Text(targetId)]));
        state.consumed.set(targetId, true);
        return true;
      }
      final cutter = state.geometry?.threadCutter(featId, spec, {x: ox, y: oy, z: oz}, axis, xAxis);
      if (cutter == null) return false;
      state.pushTool(featId, "import_mesh", ["meshIndex" => Number(state.importedMeshes.length, "")],
        {kind: "cut", target: targetId});
      state.importedMeshes.push(cutter);
      return true;
    }
    state.loweredFeatures.push(BlueprintFeature(featId, "thread", threadFields));
    state.consumed.set(targetId, true);
    return true;
  }
}
