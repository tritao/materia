package materia.cad.ir;

import materia.cad.ir.HxonFeatureLowerer.HxonLowererState;
import materia.component.Blueprint;
import materia.cad.ir.FeatureGraphCurveOps.Vec3;
import materia.component.Blueprint.BlueprintFeature;
import std.document.Block;
import std.expression.Value;

/** Lowers patterns, `shell`, `mirror` and `split`. */
internal class HxonTransformLowerer {
  public static function lowerLinearPattern(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final countVal = switch PartFeatureSemantics.validatePatternCount(HxonLowererValues.resolveOptNum(eval,
      '$prefix.count'), 2) {
        case Ok(v): v;
        case Err(_): return false;
      };
    final spacing = HxonLowererValues.resolveOptNum(eval, '$prefix.spacing');
    final dir = HxonLowererValues.resolveUnitVec3(eval, '$prefix.direction', {x: 1.0, y: 0.0, z: 0.0});
    final centered = HxonLowererValues.resolveBool(eval, '$prefix.centered', true);
    if (spacing == null || dir == null || !Math.isFinite(spacing)) return false;

    final sourceId = state.solidInput(node, "source");
    if (sourceId == null) return false;

    final step = FeatureGraphCurveOps.scale3(dir, spacing);
    state.loweredFeatures.push(BlueprintFeature(featId, "linear_pattern", [
      "source" => Text(sourceId),
      "count" => Number(countVal, ""),
      "step" => List([Number(step.x, "length"), Number(step.y, "length"), Number(step.z, "length")]),
      "centered" => Boolean(centered)
    ]));
    state.consumed.set(sourceId, true);
    return true;
  }

  public static function lowerCircularPattern(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final countVal = switch PartFeatureSemantics.validatePatternCount(HxonLowererValues.resolveOptNum(eval,
      '$prefix.count'), 2) {
        case Ok(v): v;
        case Err(_): return false;
      };
    final radius = switch PartFeatureSemantics.validateCircularPatternRadius(HxonLowererValues.resolveOptNum(eval,
      '$prefix.radius')) {
        case Ok(v): v;
        case Err(_): return false;
      };
    var spanDeg = switch PartFeatureSemantics.validateCircularPatternSpanDeg(HxonLowererValues.resolveAngleDeg(eval,
      '$prefix.span', 360.0)) {
        case Ok(v): v;
        case Err(_): return false;
      };
    var startDeg = HxonLowererValues.resolveAngleDeg(eval, '$prefix.start', 0.0);
    final daRef = HxonLowererValues.fieldRefId(node, "datum_axis");
    final da = daRef != null ? state.resolveDatumAxisRef(daRef) : null;
    if (node.field("datum_axis") != null && da == null) return false;
    var axis = da != null
      ? da.direction
      : HxonLowererValues.resolveUnitVec3(eval, '$prefix.axis', {x: 0.0, y: 0.0, z: 1.0});
    final patOrigin:Vec3 = da != null ? da.origin : {x: 0.0, y: 0.0, z: 0.0};
    if (axis == null || !Math.isFinite(startDeg)) return false;

    final rawRadial = eval.hasBinding('$prefix.radial')
      ? HxonLowererValues.resolveUnitVec3(eval, '$prefix.radial', {x: 1.0, y: 0.0, z: 0.0})
      : PartFeatureSemantics.defaultPatternRadial(axis.x, axis.y, axis.z);
    if (rawRadial == null) return false;

    final projRadial = FeatureGraphCurveOps.sub3(rawRadial,
      FeatureGraphCurveOps.scale3(axis, FeatureGraphCurveOps.dot3(rawRadial, axis)));
    final projLen = Math.sqrt(FeatureGraphCurveOps.dot3(projRadial, projRadial));
    if (projLen <= 1e-9) return false;
    final radial = FeatureGraphCurveOps.scale3(projRadial, 1.0 / projLen);
    if (spanDeg < 0.0) {
      axis = FeatureGraphCurveOps.scale3(axis, -1.0);
      spanDeg = -spanDeg;
      startDeg = -startDeg;
    }
    final orient = HxonLowererValues.resolveBool(eval, '$prefix.orient', true);
    final sourceId = state.solidInput(node, "source");
    if (sourceId == null) return false;

    state.loweredFeatures.push(BlueprintFeature(featId, "circular_pattern", [
      "source" => Text(sourceId),
      "count" => Number(countVal, ""),
      "angle" => Number(spanDeg, ""),
      "startAngle" => Number(startDeg, ""),
      "radius" => Number(radius, "length"),
      "ox" => Number(patOrigin.x, "length"),
      "oy" => Number(patOrigin.y, "length"),
      "oz" => Number(patOrigin.z, "length"),
      "axis" => List([Number(axis.x, ""), Number(axis.y, ""), Number(axis.z, "")]),
      "radial" => List([Number(radial.x, ""), Number(radial.y, ""), Number(radial.z, "")]),
      "orient" => Boolean(orient)
    ]));
    state.consumed.set(sourceId, true);
    return true;
  }

  public static function lowerShell(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final sourceId = state.solidInput(node, "source");
    if (sourceId == null) return false;
    final picks = HxonFinishLowerer.documentPicks(state, node, sourceId);
    if (picks == null && ((state.geometry?.requiresDocumentNames() ?? false)
      || (node.field("face_name") != null && HxonLowererValues.resolveText(eval, '$prefix.face_name', "") != ""))) {
      return false;
    }

    final hasOpenFacesField = node.field("open_faces") != null || node.field("openFaces") != null
      || node.field("faces") != null || node.field("selector") != null;
    final explicitOutward:Null<Bool> = node.field("outward") != null
      ? HxonLowererValues.resolveBool(eval, '$prefix.outward', false)
      : null;
    final shellThick = switch PartFeatureSemantics.resolveShellThickness(HxonLowererValues.resolveOptNum(eval,
      '$prefix.thickness'), explicitOutward, hasOpenFacesField) {
        case Ok(v): v;
        case Err(_): return false;
      };
    final shellFields:Map<String, Value> = [
      "source" => Text(sourceId),
      "thickness" => Number(shellThick.thickness, "length"),
      "outward" => Boolean(shellThick.outward)
    ];
    if (picks != null) {
      shellFields.set("picks", picks);
      state.loweredFeatures.push(BlueprintFeature(featId, "shell", shellFields));
      state.consumed.set(sourceId, true);
      return true;
    }
    final openKey = if (node.field("open_faces") != null) '$prefix.open_faces' else if (node.field("openFaces") != null)
      '$prefix.openFaces' else if (node.field("faces") != null) '$prefix.faces' else if (node.field("selector") != null)
      '$prefix.selector' else null;
    if (openKey != null) {
      final faceList = HxonLowererValues.resolveStringList(eval, openKey);
      if (faceList != null) {
        for (tok in faceList) {
          if (!PartFeatureSemantics.isValidShellFaceToken(tok)) return false;
        }
        shellFields.set("openFaces", List([for (tok in faceList) Text(tok)]));
      } else {
        final faceStr = HxonLowererValues.resolveText(eval, openKey, "");
        if (faceStr == "" || !PartFeatureSemantics.isValidShellFaceToken(faceStr)) return false;
        shellFields.set("openFaces", Text(faceStr));
      }
    } else if (node.field("face_axis") != null) {
      final ax = HxonLowererValues.resolveUnitVec3(eval, '$prefix.face_axis', {x: 0.0, y: 0.0, z: 1.0});
      if (ax == null) return false;
      shellFields.set("axis", List([Number(ax.x, ""), Number(ax.y, ""), Number(ax.z, "")]));
      shellFields.set("openFaces", Text("top"));
    }
    if (node.field("axis") != null) {
      final ax = HxonLowererValues.resolveUnitVec3(eval, '$prefix.axis', {x: 0.0, y: 0.0, z: 1.0});
      if (ax == null) return false;
      shellFields.set("axis", List([Number(ax.x, ""), Number(ax.y, ""), Number(ax.z, "")]));
    }
    if (node.field("x_axis") != null || node.field("xAxis") != null) {
      final xKey = node.field("x_axis") != null ? '$prefix.x_axis' : '$prefix.xAxis';
      final xAx = HxonLowererValues.resolveUnitVec3(eval, xKey, {x: 1.0, y: 0.0, z: 0.0});
      if (xAx == null) return false;
      shellFields.set("xAxis", List([Number(xAx.x, ""), Number(xAx.y, ""), Number(xAx.z, "")]));
    }
    final featRefKey = HxonLowererValues.fieldRefId(node, "feature")
      ?? HxonLowererValues.fieldRefId(node, "feature_tag");
    if (node.field("feature") != null || node.field("feature_tag") != null) {
      final tagTargetId = featRefKey != null ? (state.idByRef.get(featRefKey) ?? state.resolveRef(featRefKey)) : null;
      if (tagTargetId == null) return false;
      shellFields.set("feature", Text(tagTargetId));
    }
    state.loweredFeatures.push(BlueprintFeature(featId, "shell", shellFields));
    state.consumed.set(sourceId, true);
    return true;
  }

  public static function lowerMirror(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final sourceId = state.solidInput(node, "source");
    if (sourceId == null) return false;

    final dpRef = HxonLowererValues.fieldRefId(node, "datum_plane");
    final dp = dpRef != null ? state.resolveDatumPlaneRef(dpRef) : null;
    if (node.field("datum_plane") != null && dp == null) return false;
    var defaultNormal:Vec3 = {x: 1.0, y: 0.0, z: 0.0};
    if (node.field("plane") != null) {
      final preset = switch PartFeatureSemantics.parsePlanePreset(HxonLowererValues.resolveText(eval, '$prefix.plane',
        "YZ")) {
          case Ok(p): p;
          case Err(_): return false;
        };
      final basis = PartFeatureSemantics.planePresetBasis(preset);
      defaultNormal = preset == PlaneXZ ? {x: 0.0, y: 1.0, z: 0.0} : {x: basis.nx, y: basis.ny, z: basis.nz};
    }
    final normal = dp != null
      ? {x: dp.nx, y: dp.ny, z: dp.nz}
      : HxonLowererValues.resolveUnitVec3(eval, '$prefix.normal', defaultNormal);
    if (normal == null) return false;
    final offsetVal = HxonLowererValues.resolveNum(eval, '$prefix.offset', 0.0);
    if (!Math.isFinite(offsetVal)) return false;

    final origin:Vec3 = dp != null ? {x: dp.ox, y: dp.oy, z: dp.oz} : FeatureGraphCurveOps.scale3(normal, offsetVal);
    final mode = HxonLowererValues.resolveText(eval, '$prefix.mode', "both");
    final explicitKeep:Null<Bool> = if (node.field("merge") != null) {
      HxonLowererValues.resolveBool(eval, '$prefix.merge', false);
    } else if (node.field("keep_original") != null) {
      HxonLowererValues.resolveBool(eval, '$prefix.keep_original', false);
    } else if (node.field("keepOriginal") != null) {
      HxonLowererValues.resolveBool(eval, '$prefix.keepOriginal', false);
    } else {
      null;
    };
    final keepOriginal = switch PartFeatureSemantics.resolveMirrorKeepOriginal(mode, explicitKeep) {
      case Ok(v): v;
      case Err(_): return false;
    };
    state.loweredFeatures.push(BlueprintFeature(featId, "mirror", [
      "source" => Text(sourceId),
      "origin" => List([
        Number(origin.x, "length"),
        Number(origin.y, "length"),
        Number(origin.z, "length")
      ]),
      "normal" => List([Number(normal.x, ""), Number(normal.y, ""), Number(normal.z, "")]),
      "keepOriginal" => Boolean(keepOriginal)
    ]));
    state.consumed.set(sourceId, true);
    return true;
  }

  public static function lowerSplit(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final rawKeep = HxonLowererValues.resolveText(eval, '$prefix.keep', "positive");
    final keepsBoth = PartFeatureSemantics.splitKeepsBoth(rawKeep);
    if (!keepsBoth && node.field("secondary_body") != null) return false;
    final targetId = keepsBoth ? state.splitInput(node) : state.solidInput(node, "target");
    if (targetId == null) return false;

    final hasPlaneField = node.field("plane") != null;
    final dpRef = HxonLowererValues.fieldRefId(node, "plane");
    final dp = dpRef != null ? state.resolveDatumPlaneRef(dpRef) : null;
    if (hasPlaneField && dp == null) return false;

    final hasOrigin = node.field("origin") != null;
    final rawOrigin = hasOrigin ? HxonLowererValues.resolveRawVec3(eval, '$prefix.origin') : {x: 0.0, y: 0.0, z: 0.0};
    if (hasOrigin && rawOrigin == null) return false;
    final hasNormal = node.field("normal") != null;
    final rawNormal = hasNormal
      ? HxonLowererValues.resolveRawVec3(eval, '$prefix.normal')
      : {x: 0.0, y: 0.0, z: 1.0};
    if (hasNormal && rawNormal == null) return false;

    final offsetVal = HxonLowererValues.resolveNum(eval, '$prefix.offset', 0.0);
    final resolved = switch PartFeatureSemantics.resolveSplitPlane({
      datum: dp != null ? {ox: dp.ox, oy: dp.oy, oz: dp.oz, nx: dp.nx, ny: dp.ny, nz: dp.nz} : null,
      hasExplicitOrigin: hasOrigin,
      rawOx: rawOrigin?.x ?? 0.0,
      rawOy: rawOrigin?.y ?? 0.0,
      rawOz: rawOrigin?.z ?? 0.0,
      hasExplicitNormal: hasNormal,
      rawNx: rawNormal?.x ?? 0.0,
      rawNy: rawNormal?.y ?? 0.0,
      rawNz: rawNormal?.z ?? 1.0,
      offset: offsetVal,
      rawKeep: keepsBoth ? "positive" : rawKeep
    }) {
      case Ok(v): v;
      case Err(_): return false;
    };

    pushSplitHalf(state, featId, targetId, resolved, resolved.keepNegative);
    if (keepsBoth) {
      final secondary = node.field("secondary_body") == null ? null
        : HxonLowererValues.resolveText(eval, '$prefix.secondary_body', "");
      final secondaryName = switch Blueprint.parseBodyName(secondary ?? "_") {
        case Ok(name): secondary == null ? null : name;
        case Err(_): return false;
      };
      final names = switch state.bodies.splitNames(state.scope, targetId, secondaryName) {
        case Ok(found): found;
        case Err(_): return false;
      };
      final negativeId = featId + SPLIT_NEGATIVE_SUFFIX;
      pushSplitHalf(state, negativeId, targetId, resolved, true);
      state.negativeHalf = {id: negativeId, names: names};
    }
    state.consumed.set(targetId, true);
    return true;
  }

  /** Feature ID of a split's negative half after that of its positive half, when it keeps both. */
  static inline final SPLIT_NEGATIVE_SUFFIX = "__negative";

  /** One side of a split. Both sides of a two-sided split take the same solid. */
  static function pushSplitHalf(state:HxonLowererState, featId:String, targetId:String,
      resolved:PartFeatureSemantics.ResolvedSplitPlane, keepNegative:Bool):Void {
    state.loweredFeatures.push(BlueprintFeature(featId, "split", [
      "target" => Text(targetId),
      "origin" => List([
        Number(resolved.ox, "length"),
        Number(resolved.oy, "length"),
        Number(resolved.oz, "length")
      ]),
      "normal" => List([Number(resolved.nx, ""), Number(resolved.ny, ""), Number(resolved.nz, "")]),
      "keep" => Text(keepNegative ? "negative" : "positive")
    ]));

    final keepN:Vec3 = keepNegative
      ? {x: -resolved.nx, y: -resolved.ny, z: -resolved.nz}
      : {x: resolved.nx, y: resolved.ny, z: resolved.nz};
    final targetBox = state.boxMetaById.get(targetId);
    final snappedKeep = HxonLowererValues.snapCardinalAxis(keepN);
    if (targetBox != null && snappedKeep != null && !targetBox.faceHoles.keys().hasNext()) {
      var xmin = targetBox.xmin;
      var xmax = targetBox.xmax;
      var ymin = targetBox.ymin;
      var ymax = targetBox.ymax;
      var zmin = targetBox.zmin;
      var zmax = targetBox.zmax;
      if (snappedKeep.x > 0.5) xmin = Math.max(xmin, resolved.ox)
      else if (snappedKeep.x < -0.5) xmax = Math.min(xmax, resolved.ox)
      else if (snappedKeep.y > 0.5) ymin = Math.max(ymin, resolved.oy)
      else if (snappedKeep.y < -0.5) ymax = Math.min(ymax, resolved.oy)
      else if (snappedKeep.z > 0.5) zmin = Math.max(zmin, resolved.oz)
      else if (snappedKeep.z < -0.5) zmax = Math.min(zmax, resolved.oz);
      if (xmax > xmin + 1e-6 && ymax > ymin + 1e-6 && zmax > zmin + 1e-6) {
        state.boxMetaById.set(featId, {
          xmin: xmin,
          xmax: xmax,
          ymin: ymin,
          ymax: ymax,
          zmin: zmin,
          zmax: zmax,
          faceHoles: Map()
        });
      }
    } else {
      final targetCyl = state.cylMetaById.get(targetId);
      if (targetCyl != null && !targetCyl.faceHoles.keys().hasNext()) {
        final dotAx = FeatureGraphCurveOps.dot3(keepN, targetCyl.axis);
        if (Math.abs(dotAx) > 1.0 - 1e-6) {
          final planeStation = FeatureGraphCurveOps.dot3(FeatureGraphCurveOps.sub3({
            x: resolved.ox,
            y: resolved.oy,
            z: resolved.oz
          }, targetCyl.origin),
            targetCyl.axis);
          var fromVal = targetCyl.from;
          var toVal = targetCyl.to;
          if (dotAx > 0.0) fromVal = Math.max(fromVal, planeStation)
          else toVal = Math.min(toVal, planeStation);
          if (toVal > fromVal + 1e-6) {
            state.cylMetaById.set(featId, {
              origin: targetCyl.origin,
              axis: targetCyl.axis,
              from: fromVal,
              to: toVal,
              radius: targetCyl.radius,
              faceHoles: Map()
            });
          }
        }
      }
    }
  }
}
