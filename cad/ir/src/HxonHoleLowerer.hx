package materia.cad.ir;

import materia.cad.ir.FeatureGraphCurveOps.Vec3;
import materia.cad.ir.FeatureGraphLowerer.LoweredHoleFace;
import materia.cad.ir.HxonFeatureLowerer.HxonLowererState;
import materia.component.Blueprint.BlueprintFeature;
import std.document.Block;
import std.expression.Value;

/** Holes to drill in one face. A null `depth` goes through. */
private typedef FaceDrill = {
  final face:LoweredHoleFace;
  final radius:Float;
  final depth:Null<Float>;
  final recess:PartFeatureSemantics.HoleRecess;
  final centers:Array<{x:Float, y:Float}>;
  final boltCircle:Bool;
}

/** Lowers `hole` features: analytic primitive targets, or drill tools on a face found on the solid. */
internal class HxonHoleLowerer {
  public static function lowerHole(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final doCut = HxonLowererValues.resolveBool(eval, '$prefix.cut', true);
    final style = HxonLowererValues.resolveText(eval, '$prefix.style', "plain");
    final rawMode = HxonLowererValues.resolveText(eval, '$prefix.mode', "through-all");
    final hasExplicitMode = node.field("mode") != null;
    final hasExplicitThroughAll = node.field("through_all") != null;
    final throughAllVal = HxonLowererValues.resolveBool(eval, '$prefix.through_all', false);
    final hasExplicitDepth = node.field("depth") != null;
    final depthOpt = hasExplicitDepth ? HxonLowererValues.resolveOptNum(eval, '$prefix.depth') : 1.0;
    final resolvedDepth = switch PartFeatureSemantics.resolveHoleThroughAll(rawMode, hasExplicitMode,
      throughAllVal, hasExplicitThroughAll, hasExplicitDepth, depthOpt) {
        case Ok(v): v;
        case Err(_): return false;
      };
    final isThrough = resolvedDepth.throughAll;
    final depth = resolvedDepth.depth;
    final facePos = HxonLowererValues.resolveText(eval, '$prefix.face_position', "max");
    if (!doCut || (style != "plain" && style != "counterbore" && style != "countersink" && style != "tapped")
      || (style == "tapped" && node.field("thread") == null)
      || (node.field("face_name") != null && state.geometry == null)
      || (facePos != "max" && facePos != "min")) {
      return false;
    }
    final targetId = state.solidInput(node, "target");
    if (targetId == null) return false;
    final targetBox = state.boxMetaById.get(targetId);
    final targetCyl = targetBox == null ? state.cylMetaById.get(targetId) : null;
    final targetCap = (targetBox == null && targetCyl == null) ? state.extrudeCapMetaById.get(targetId) : null;
    final rawAxis = HxonLowererValues.resolveUnitVec3(eval, '$prefix.face_axis', {x: 0.0, y: 0.0, z: 1.0});
    if (rawAxis == null
      || (targetBox == null && targetCyl == null && targetCap == null && state.geometry == null)) {
      return false;
    }

    final diameter = HxonLowererValues.resolveOptNum(eval, '$prefix.diameter');
    final hxOff = HxonLowererValues.resolveNum(eval, '$prefix.x', 0.0);
    final hyOff = HxonLowererValues.resolveNum(eval, '$prefix.y', 0.0);
    if (diameter == null || !Math.isFinite(diameter) || diameter <= 0.0
      || !Math.isFinite(hxOff) || !Math.isFinite(hyOff)) {
      return false;
    }
    final hr = diameter * 0.5;

    final cboreRad = node.field("counterbore_radius") != null
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.counterbore_radius')
      : null;
    final cboreDia = node.field("counterbore_diameter") != null
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.counterbore_diameter')
      : null;
    final cboreDep = node.field("counterbore_depth") != null
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.counterbore_depth')
      : null;
    final csinkRad = node.field("countersink_radius") != null
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.countersink_radius')
      : null;
    final csinkDia = node.field("countersink_diameter") != null
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.countersink_diameter')
      : null;
    final csinkAng:Null<Float> = node.field("countersink_angle") != null
      ? HxonLowererValues.resolveAngleDeg(eval, '$prefix.countersink_angle', 90.0)
      : null;
    if ((node.field("counterbore_radius") != null && cboreRad == null)
      || (node.field("counterbore_diameter") != null && cboreDia == null)
      || (node.field("counterbore_depth") != null && cboreDep == null)
      || (node.field("countersink_radius") != null && csinkRad == null)
      || (node.field("countersink_diameter") != null && csinkDia == null)) {
      return false;
    }

    final bcdOpt = node.field("bolt_circle_diameter") != null
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.bolt_circle_diameter')
      : null;
    final bcrOpt = node.field("bolt_circle_radius") != null
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.bolt_circle_radius')
      : null;
    final countOpt = node.field("count") != null
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.count')
      : null;
    if ((node.field("bolt_circle_diameter") != null && bcdOpt == null)
      || (node.field("bolt_circle_radius") != null && bcrOpt == null)
      || (node.field("count") != null && countOpt == null)) {
      return false;
    }
    final bcStartDeg = HxonLowererValues.resolveAngleDeg(eval, '$prefix.start_angle', 0.0);
    final bcSpanDeg = HxonLowererValues.resolveAngleDeg(eval, '$prefix.span_angle', 360.0);
    final boltCircle = switch PartFeatureSemantics.resolveBoltCircle(bcdOpt, bcrOpt, countOpt,
      bcStartDeg, bcSpanDeg) {
        case Ok(v): v;
        case Err(_): return false;
      };

    final recessDia:Null<Float> = (style == "counterbore" || style == "countersink"
      || node.field("recess_diameter") != null)
      ? HxonLowererValues.resolveNum(eval, '$prefix.recess_diameter', 1.0)
      : null;
    final recessDep:Null<Float> = (style == "counterbore" || node.field("recess_depth") != null)
      ? HxonLowererValues.resolveNum(eval, '$prefix.recess_depth', 1.0)
      : null;
    final incAngleDeg:Null<Float> = (style == "countersink" || node.field("included_angle") != null)
      ? HxonLowererValues.resolveAngleDeg(eval, '$prefix.included_angle', 90.0)
      : null;

    final recessInput:PartFeatureSemantics.HoleRecessInput = {
      style: style,
      recessDiameter: recessDia,
      recessDepth: recessDep,
      includedAngleDeg: incAngleDeg,
      cboreRadius: cboreRad,
      cboreDiameter: cboreDia,
      cboreDepth: cboreDep,
      csinkRadius: csinkRad,
      csinkDiameter: csinkDia,
      csinkAngleDeg: csinkAng
    };
    final centers = boltCircle != null
      ? PartFeatureSemantics.boltCircleHoleCenters(hxOff, hyOff, boltCircle)
      : [{x: hxOff, y: hyOff}];
    final geometry = state.geometry;
    if (geometry != null) {
      final face = geometry.holeFace(node, targetId);
      if (face == null) return false;
      final recess = switch PartFeatureSemantics.resolveHoleRecess(hr, isThrough ? face.span : depth, recessInput) {
        case Ok(v): v;
        case Err(_): return false;
      };
      return drillFace(state, featId, targetId, {
        face: face,
        radius: hr,
        depth: isThrough ? null : depth,
        recess: recess,
        centers: centers,
        boltCircle: boltCircle != null
      });
    }

    var normal:Vec3;
    var faceCenter:Vec3;
    var xDir:Vec3;
    var yDir:Vec3;
    var span:Float;
    var faceArea:Float;
    var faceKey:String;
    var oppFaceKey:String;
    var existingHoles:Array<HxonLowererValues.HxonFaceHoleRecord>;
    var halfU = 0.0;
    var halfV = 0.0;
    var cylRadius = 0.0;
    var isBoxTarget = false;

    if (targetBox != null) {
      final snappedAxis = HxonLowererValues.snapCardinalAxis(rawAxis);
      if (snappedAxis == null) return false;
      isBoxTarget = true;
      normal = facePos == "max" ? snappedAxis : FeatureGraphCurveOps.scale3(snappedAxis, -1.0);
      final oppNormal = FeatureGraphCurveOps.scale3(normal, -1.0);
      faceKey = HxonLowererValues.cardinalFaceKey(normal);
      oppFaceKey = HxonLowererValues.cardinalFaceKey(oppNormal);

      final cx = (targetBox.xmin + targetBox.xmax) * 0.5;
      final cy = (targetBox.ymin + targetBox.ymax) * 0.5;
      final cz = (targetBox.zmin + targetBox.zmax) * 0.5;
      final hx = (targetBox.xmax - targetBox.xmin) * 0.5;
      final hy = (targetBox.ymax - targetBox.ymin) * 0.5;
      final hz = (targetBox.zmax - targetBox.zmin) * 0.5;

      xDir = HxonLowererValues.holeXDirection(normal);
      yDir = FeatureGraphCurveOps.cross3(normal, xDir);
      faceCenter = {x: cx + normal.x * hx, y: cy + normal.y * hy, z: cz + normal.z * hz};
      halfU = Math.abs(xDir.x) * hx + Math.abs(xDir.y) * hy + Math.abs(xDir.z) * hz;
      halfV = Math.abs(yDir.x) * hx + Math.abs(yDir.y) * hy + Math.abs(yDir.z) * hz;
      span = 2.0 * (Math.abs(normal.x) * hx + Math.abs(normal.y) * hy + Math.abs(normal.z) * hz);
      faceArea = 4.0 * halfU * halfV;
      existingHoles = targetBox.faceHoles.get(faceKey) ?? [];
    } else if (targetCyl != null) {
      final dotAx = FeatureGraphCurveOps.dot3(rawAxis, targetCyl.axis);
      if (Math.abs(dotAx) < 1.0 - 1e-6) return false;
      final alignedAxis = dotAx >= 0.0 ? targetCyl.axis : FeatureGraphCurveOps.scale3(targetCyl.axis, -1.0);
      normal = facePos == "max" ? alignedAxis : FeatureGraphCurveOps.scale3(alignedAxis, -1.0);
      final isTopEnd = FeatureGraphCurveOps.dot3(normal, targetCyl.axis) > 0.0;
      faceKey = isTopEnd ? "top" : "bottom";
      oppFaceKey = isTopEnd ? "bottom" : "top";
      final station = isTopEnd ? targetCyl.to : targetCyl.from;
      faceCenter = HxonLowererValues.add3(targetCyl.origin, FeatureGraphCurveOps.scale3(targetCyl.axis, station));
      xDir = HxonLowererValues.holeXDirection(normal);
      yDir = FeatureGraphCurveOps.cross3(normal, xDir);
      span = targetCyl.to - targetCyl.from;
      cylRadius = targetCyl.radius;
      faceArea = Math.PI * cylRadius * cylRadius;
      existingHoles = targetCyl.faceHoles.get(faceKey) ?? [];
    } else if (targetCap != null) {
      final dotAx = FeatureGraphCurveOps.dot3(rawAxis, targetCap.normal);
      if (Math.abs(dotAx) < 1.0 - 1e-6) return false;
      final alignedAxis = dotAx >= 0.0 ? targetCap.normal : FeatureGraphCurveOps.scale3(targetCap.normal, -1.0);
      normal = facePos == "max" ? alignedAxis : FeatureGraphCurveOps.scale3(alignedAxis, -1.0);
      final isTopEnd = FeatureGraphCurveOps.dot3(normal, targetCap.normal) > 0.0;
      faceKey = isTopEnd ? "top" : "bottom";
      oppFaceKey = isTopEnd ? "bottom" : "top";
      final station = isTopEnd ? targetCap.to : targetCap.from;
      faceCenter = HxonLowererValues.add3(HxonLowererValues.add3(targetCap.origin,
        FeatureGraphCurveOps.scale3(targetCap.normal, station)),
        HxonLowererValues.add3(FeatureGraphCurveOps.scale3(targetCap.xDir, targetCap.centroidU),
        FeatureGraphCurveOps.scale3(targetCap.yDir, targetCap.centroidV)));
      xDir = HxonLowererValues.holeXDirection(normal);
      yDir = FeatureGraphCurveOps.cross3(normal, xDir);
      span = targetCap.to - targetCap.from;
      faceArea = targetCap.area;
      existingHoles = targetCap.faceHoles.get(faceKey) ?? [];
    } else {
      return false;
    }

    if (!isThrough && (!Math.isFinite(depth) || depth <= 0.0 || depth >= span - 1e-3)) return false;

    final availableDepth = isThrough ? span : depth;
    final recess = switch PartFeatureSemantics.resolveHoleRecess(hr, availableDepth, recessInput) {
      case Ok(v): v;
      case Err(_): return false;
    };
    final entryRadius = switch recess {
      case HolePlain: hr;
      case HoleCounterbore(rr, rd):
        if (rd >= availableDepth - 1e-3) return false;
        rr;
      case HoleCountersink(sr, _, sd):
        if (sd >= availableDepth - 1e-3) return false;
        sr;
    };

    var removedArea = 0.0;
    var sumAu = 0.0;
    var sumAv = 0.0;
    for (h in existingHoles) {
      final a = Math.PI * h.r * h.r;
      removedArea += a;
      sumAu += a * h.u;
      sumAv += a * h.v;
    }
    final remainingArea = faceArea - removedArea;
    if (remainingArea <= 1e-6) return false;
    final centroidU = -sumAu / remainingArea;
    final centroidV = -sumAv / remainingArea;

    final placedUV:Array<{u:Float, v:Float}> = [];
    for (idx in 0...centers.length) {
      final hu = centroidU + centers[idx].x;
      final hv = centroidV + centers[idx].y;
      if (isBoxTarget) {
        if (Math.abs(hu) + entryRadius >= halfU - 1e-3 || Math.abs(hv) + entryRadius >= halfV - 1e-3) return false;
      } else if (targetCyl != null) {
        if (Math.sqrt(hu * hu + hv * hv) + entryRadius >= cylRadius - 1e-3) return false;
      } else if (targetCap != null) {
        final station = faceKey == "top" ? targetCap.to : targetCap.from;
        final capBase = HxonLowererValues.add3(targetCap.origin,
          FeatureGraphCurveOps.scale3(targetCap.normal, station));
        final worldPt = HxonLowererValues.add3(faceCenter,
          HxonLowererValues.add3(FeatureGraphCurveOps.scale3(xDir, hu), FeatureGraphCurveOps.scale3(yDir, hv)));
        final rel = FeatureGraphCurveOps.sub3(worldPt, capBase);
        final pu = FeatureGraphCurveOps.dot3(rel, targetCap.xDir);
        final pv = FeatureGraphCurveOps.dot3(rel, targetCap.yDir);
        if (!HxonLowererValues.circleStrictlyInsidePolygon(pu, pv, entryRadius, targetCap.outer,
          targetCap.holes)) {
          return false;
        }
      }
      for (h in existingHoles) {
        final du = hu - h.u;
        final dv = hv - h.v;
        if (Math.sqrt(du * du + dv * dv) <= entryRadius + h.r + 1e-3) return false;
      }
      for (prev in placedUV) {
        final du = hu - prev.u;
        final dv = hv - prev.v;
        if (Math.sqrt(du * du + dv * dv) <= 2.0 * entryRadius + 1e-3) return false;
      }
      placedUV.push({u: hu, v: hv});
    }

    final oppNormal = FeatureGraphCurveOps.scale3(normal, -1.0);
    final margin = Math.max(0.25, 1e-3 * Math.max(1.0, span));
    final boreLength = isThrough ? span + 2.0 * margin : depth + margin;

    var curTargetId = targetId;
    for (idx in 0...placedUV.length) {
      final hu = placedUV[idx].u;
      final hv = placedUV[idx].v;
      final localOrigin = HxonLowererValues.add3(HxonLowererValues.add3(faceCenter,
        FeatureGraphCurveOps.scale3(xDir, hu)),
        HxonLowererValues.add3(FeatureGraphCurveOps.scale3(yDir, hv), FeatureGraphCurveOps.scale3(normal, margin)));
      final opFeatId = idx + 1 == placedUV.length ? featId : '${featId}__bc$idx';
      final holeFields:Map<String, Value> = [
        "target" => Text(curTargetId),
        "radius" => Number(hr, "length"),
        "ox" => Number(localOrigin.x, "length"),
        "oy" => Number(localOrigin.y, "length"),
        "oz" => Number(localOrigin.z, "length"),
        "axis" => List([Number(oppNormal.x, ""), Number(oppNormal.y, ""), Number(oppNormal.z, "")]),
        "from" => Number(0.0, "length"),
        "to" => Number(boreLength, "length")
      ];
      switch recess {
        case HolePlain:
        case HoleCounterbore(rr, rd):
          holeFields.set("counterboreRadius", Number(rr, "length"));
          holeFields.set("counterboreDepth", Number(rd, "length"));
          holeFields.set("entryMargin", Number(margin, "length"));
        case HoleCountersink(sr, angDeg, _):
          holeFields.set("countersinkRadius", Number(sr, "length"));
          holeFields.set("countersinkAngle", Number(angDeg, ""));
          holeFields.set("entryMargin", Number(margin, "length"));
      }
      state.loweredFeatures.push(BlueprintFeature(opFeatId, "hole", holeFields));
      state.consumed.set(curTargetId, true);
      curTargetId = opFeatId;
    }

    if (targetBox != null) {
      final nextMeta = HxonLowererValues.cloneBoxMeta(targetBox);
      final nextFaceList = nextMeta.faceHoles.get(faceKey) ?? [];
      final cx = (targetBox.xmin + targetBox.xmax) * 0.5;
      final cy = (targetBox.ymin + targetBox.ymax) * 0.5;
      final cz = (targetBox.zmin + targetBox.zmax) * 0.5;
      final hx = (targetBox.xmax - targetBox.xmin) * 0.5;
      final hy = (targetBox.ymax - targetBox.ymin) * 0.5;
      final hz = (targetBox.zmax - targetBox.zmin) * 0.5;
      final oppCenter:Vec3 = {x: cx + oppNormal.x * hx, y: cy + oppNormal.y * hy, z: cz + oppNormal.z * hz};
      final oppXDir = HxonLowererValues.holeXDirection(oppNormal);
      final oppYDir = FeatureGraphCurveOps.cross3(oppNormal, oppXDir);
      final oppList = nextMeta.faceHoles.get(oppFaceKey) ?? [];
      for (uv in placedUV) {
        nextFaceList.push({u: uv.u, v: uv.v, r: entryRadius});
        if (isThrough) {
          final rel = FeatureGraphCurveOps.sub3(HxonLowererValues.add3(faceCenter,
            HxonLowererValues.add3(FeatureGraphCurveOps.scale3(xDir, uv.u), FeatureGraphCurveOps.scale3(yDir, uv.v))),
            oppCenter);
          oppList.push({
            u: FeatureGraphCurveOps.dot3(rel, oppXDir),
            v: FeatureGraphCurveOps.dot3(rel, oppYDir),
            r: hr
          });
        }
      }
      nextMeta.faceHoles.set(faceKey, nextFaceList);
      if (isThrough) nextMeta.faceHoles.set(oppFaceKey, oppList);
      state.boxMetaById.set(featId, nextMeta);
    } else if (targetCyl != null) {
      final nextCyl = HxonLowererValues.cloneCylMeta(targetCyl);
      final nextFaceList = nextCyl.faceHoles.get(faceKey) ?? [];
      final isTopEnd = faceKey == "top";
      final oppStation = isTopEnd ? targetCyl.from : targetCyl.to;
      final oppCenter = HxonLowererValues.add3(targetCyl.origin,
        FeatureGraphCurveOps.scale3(targetCyl.axis, oppStation));
      final oppXDir = HxonLowererValues.holeXDirection(oppNormal);
      final oppYDir = FeatureGraphCurveOps.cross3(oppNormal, oppXDir);
      final oppList = nextCyl.faceHoles.get(oppFaceKey) ?? [];
      for (uv in placedUV) {
        nextFaceList.push({u: uv.u, v: uv.v, r: entryRadius});
        if (isThrough) {
          final rel = FeatureGraphCurveOps.sub3(HxonLowererValues.add3(faceCenter,
            HxonLowererValues.add3(FeatureGraphCurveOps.scale3(xDir, uv.u), FeatureGraphCurveOps.scale3(yDir, uv.v))),
            oppCenter);
          oppList.push({
            u: FeatureGraphCurveOps.dot3(rel, oppXDir),
            v: FeatureGraphCurveOps.dot3(rel, oppYDir),
            r: hr
          });
        }
      }
      nextCyl.faceHoles.set(faceKey, nextFaceList);
      if (isThrough) nextCyl.faceHoles.set(oppFaceKey, oppList);
      state.cylMetaById.set(featId, nextCyl);
    } else if (targetCap != null) {
      final nextCap = HxonLowererValues.cloneExtrudeCapMeta(targetCap);
      final nextFaceList = nextCap.faceHoles.get(faceKey) ?? [];
      final isTopEnd = faceKey == "top";
      final oppStation = isTopEnd ? targetCap.from : targetCap.to;
      final oppCenter = HxonLowererValues.add3(HxonLowererValues.add3(targetCap.origin,
        FeatureGraphCurveOps.scale3(targetCap.normal, oppStation)),
        HxonLowererValues.add3(FeatureGraphCurveOps.scale3(targetCap.xDir, targetCap.centroidU),
        FeatureGraphCurveOps.scale3(targetCap.yDir, targetCap.centroidV)));
      final oppXDir = HxonLowererValues.holeXDirection(oppNormal);
      final oppYDir = FeatureGraphCurveOps.cross3(oppNormal, oppXDir);
      final oppList = nextCap.faceHoles.get(oppFaceKey) ?? [];
      for (uv in placedUV) {
        nextFaceList.push({u: uv.u, v: uv.v, r: entryRadius});
        if (isThrough) {
          final rel = FeatureGraphCurveOps.sub3(HxonLowererValues.add3(faceCenter,
            HxonLowererValues.add3(FeatureGraphCurveOps.scale3(xDir, uv.u), FeatureGraphCurveOps.scale3(yDir, uv.v))),
            oppCenter);
          oppList.push({
            u: FeatureGraphCurveOps.dot3(rel, oppXDir),
            v: FeatureGraphCurveOps.dot3(rel, oppYDir),
            r: hr
          });
        }
      }
      nextCap.faceHoles.set(faceKey, nextFaceList);
      if (isThrough) nextCap.faceHoles.set(oppFaceKey, oppList);
      state.extrudeCapMetaById.set(featId, nextCap);
    }
    return true;
  }

  /** Drill holes in a face found on the solid itself, as tools named the way the document names its hole tools. */
  static function drillFace(state:HxonLowererState, featId:String, targetId:String, drill:FaceDrill):Bool {
    final plane = drill.face.plane;
    final normal:Vec3 = {x: plane.nx, y: plane.ny, z: plane.nz};
    final into = FeatureGraphCurveOps.scale3(normal, -1.0);
    final span = drill.face.span;
    final margin = 1e-7 * Math.max(1.0, span);
    final available = drill.depth ?? span;
    final entryRadius = switch drill.recess {
      case HolePlain: drill.radius;
      case HoleCounterbore(radius, depth):
        if (drill.depth != null && depth >= available) return false;
        radius;
      case HoleCountersink(radius, _, depth):
        if (depth >= available) return false;
        radius;
    };
    // The document numbers the joins of overlapping holes by feature, which this cannot know.
    for (i in 0...drill.centers.length) {
      for (k in 0...i) {
        final dx = drill.centers[i].x - drill.centers[k].x;
        final dy = drill.centers[i].y - drill.centers[k].y;
        if (Math.sqrt(dx * dx + dy * dy) <= 2.0 * entryRadius + 1e-6) return false;
      }
    }

    function push(id:String, kind:String, fields:Map<String, Value>, tag:String):Void {
      fields.set("name_tag", Text(tag));
      state.loweredFeatures.push(BlueprintFeature(id, kind, fields));
    }
    function join(id:String, kind:String, first:String, second:String):Void {
      push(id, kind, ["first" => Text(first), "second" => Text(second)], id);
      state.consumed.set(first, true);
      state.consumed.set(second, true);
    }

    var tool:Null<String> = null;
    for (index in 0...drill.centers.length) {
      final center = drill.centers[index];
      final origin:Vec3 = {
        x: plane.ox + plane.xx * center.x + plane.yx * center.y + normal.x * margin,
        y: plane.oy + plane.xy * center.x + plane.yy * center.y + normal.y * margin,
        z: plane.oz + plane.xz * center.x + plane.yz * center.y + normal.z * margin
      };
      final holeId = drill.boltCircle ? '$featId-bc$index' : '$featId-tool';
      function cylinder(id:String, radius:Float, length:Float, part:String):Void {
        push(id, "cylinder", [
          "radius" => Number(radius, "length"),
          "from" => Number(0.0, "length"),
          "to" => Number(length, "length"),
          "origin_x" => Number(origin.x, "length"),
          "origin_y" => Number(origin.y, "length"),
          "origin_z" => Number(origin.z, "length"),
          "axis" => List([Number(into.x, ""), Number(into.y, ""), Number(into.z, "")])
        ], '$holeId:$part');
      }
      final plain = drill.recess.match(HolePlain);
      final boreId = plain ? holeId : holeId + "-bore";
      final depth = drill.depth;
      cylinder(boreId, drill.radius, depth == null ? span + 2.0 * margin : depth + margin, "bore");
      switch drill.recess {
        case HolePlain:
        case HoleCounterbore(radius, recessDepth):
          cylinder(holeId + "-recess", radius, recessDepth + margin, "counterbore");
          join(holeId, "fuse", boreId, holeId + "-recess");
        case HoleCountersink(radius, _, sinkDepth):
          final bottom = sinkDepth + margin;
          push(holeId + "-recess", "revolve", [
            "points" => HxonLowererValues.encodePoint2DList([
              {x: 0.0, y: 0.0},
              {x: radius, y: 0.0},
              {x: radius, y: margin},
              {x: drill.radius, y: bottom},
              {x: 0.0, y: bottom}
            ]),
            "angle" => Number(360.0, ""),
            "x" => Number(origin.x, "length"),
            "y" => Number(origin.y, "length"),
            "z" => Number(origin.z, "length"),
            "axis" => List([Number(into.x, ""), Number(into.y, ""), Number(into.z, "")]),
            "xAxis" => List([Number(plane.xx, ""), Number(plane.xy, ""), Number(plane.xz, "")])
          ], '$holeId:countersink');
          join(holeId, "fuse", boreId, holeId + "-recess");
      }
      final previous = tool;
      if (previous == null) {
        tool = holeId;
      } else {
        final joined = '$featId-bolts$index';
        join(joined, "fuse", previous, holeId);
        tool = joined;
      }
    }
    if (tool == null) return false;
    join(featId, "cut", targetId, tool);
    return true;
  }
}
