package materia.cad.ir;

import materia.cad.ir.HxonFeatureLowerer.HxonLowererState;
import materia.cad.ir.FeatureGraphCurveOps.Vec3;
import materia.cad.ir.FeatureGraphLowerer.LoweredPoint2D;
import materia.cad.ir.SolidEdit;
import materia.cad.ir.SolidEdit.RadiusStop;
import materia.cad.ir.SolidEdit.SolidEdits;
import materia.component.Blueprint.BlueprintFeature;
import std.document.Block;
import std.expression.Value;
import std.schema.HxonPath;

/** Lowers `draft`, face edits, `fillet` and `chamfer`. */
internal class HxonFinishLowerer {
  public static function lowerDraft(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    // Only exact geometry can find the wall the document picks (e.g. examples/drafted-tray.part.hxon).
    if (!state.documentNames() && (node.field("face_name") != null || node.field("face_axis") != null)) return false;
    final sourceId = state.solidInput(node, "source");
    final angleDeg = switch PartFeatureSemantics.validateDraftAngleDeg(HxonLowererValues.resolveAngleDeg(eval,
      '$prefix.angle', 0.0), true) {
        case Ok(v): v;
        case Err(_): return false;
      };
    final pull = HxonLowererValues.resolveUnitVec3(eval, '$prefix.pull', {x: 0.0, y: 0.0, z: 1.0});
    if (sourceId == null || pull == null) return false;

    final neutralOrigin:Vec3 = if (node.field("neutral_origin") != null) {
      final rawOrig = HxonLowererValues.resolveRawVec3(eval, '$prefix.neutral_origin');
      if (rawOrig == null) return false;
      rawOrig;
    } else {
      final offsetVal = HxonLowererValues.resolveNum(eval, '$prefix.offset', 0.0);
      if (!Math.isFinite(offsetVal)) return false;
      FeatureGraphCurveOps.scale3(pull, offsetVal);
    };
    final draftFields:Map<String, Value> = [
      "source" => Text(sourceId),
      "angle" => Number(angleDeg, ""),
      "pull" => List([Number(pull.x, ""), Number(pull.y, ""), Number(pull.z, "")]),
      "neutralOrigin" => List([
        Number(neutralOrigin.x, "length"),
        Number(neutralOrigin.y, "length"),
        Number(neutralOrigin.z, "length")
      ])
    ];
    final featRefKey = HxonLowererValues.fieldRefId(node, "feature")
      ?? HxonLowererValues.fieldRefId(node, "feature_tag");
    if (node.field("feature") != null || node.field("feature_tag") != null) {
      final tagTargetId = featRefKey != null ? (state.idByRef.get(featRefKey) ?? state.resolveRef(featRefKey)) : null;
      if (tagTargetId == null) return false;
      draftFields.set("feature", Text(tagTargetId));
    }
    if (state.documentNames()) {
      final picks = documentPicks(state, node, sourceId);
      if (picks == null) return false;
      draftFields.set("picks", picks);
    }
    state.loweredFeatures.push(BlueprintFeature(featId, "draft", draftFields));
    state.consumed.set(sourceId, true);
    return true;
  }

  /** The elements the document picks for `node`, or null to leave them to the selector of its fields. */
  public static function documentPicks(state:HxonLowererState, node:Block, sourceId:String):Null<Value> {
    final picks = state.geometry?.pickedElements(node, sourceId);
    return picks == null ? null : List([for (index in picks) Text('$index')]);
  }

  public static function lowerFaceEdit(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final sourceId = state.solidInput(node, "source");
    if (sourceId == null) return false;
    var madeBy:Null<String> = null;
    if (node.field("feature") != null) {
      final maker = state.resolveRef(HxonLowererValues.fieldRefId(node, "feature"));
      if (maker == null) return false;
      madeBy = state.faceTag(maker);
    }
    final faces = HxonLowererValues.resolveStringList(eval, '$prefix.faces');
    final indices = HxonLowererValues.resolveIntList(eval, '$prefix.face_indices');
    final radius = HxonLowererValues.resolveOptNum(eval, '$prefix.radius');
    // What does not resolve is for the document to report.
    if ((node.field("faces") != null && faces == null) || (node.field("face_indices") != null && indices == null)
      || (node.field("radius") != null && radius == null)) {
      return false;
    }
    final selector = HxonLowererValues.resolveText(eval, '$prefix.select', "");
    final choice = SolidEdits.resolveFaces({
      faces: faces,
      indices: indices,
      madeBy: madeBy,
      selector: selector == "" ? null : selector,
      radius: radius
    });
    final edit = switch choice {
      case Ok(found) if (node.kind == "offset_face"):
        SolidEdits.resolveOffset(found, HxonLowererValues.resolveOptNum(eval, '$prefix.distance'));
      case Ok(found): Ok(DeleteFaces(found));
      case Err(reason): Err(reason);
    };
    return pushEdit(state, featId, sourceId, edit);
  }

  static function pushEdit(state:HxonLowererState, featId:String, sourceId:String,
      edit:Result<SolidEdit, String>, ?picks:Array<Int>):Bool {
    return switch edit {
      case Ok(found):
        state.loweredFeatures.push(SolidEdits.blueprint(featId, sourceId, found, picks));
        state.consumed.set(sourceId, true);
        true;
      case Err(_): false;
    };
  }

  public static function lowerFinish(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final isFillet = node.kind == "fillet";
    final sourceId = state.solidInput(node, "source");
    if (sourceId == null) return false;
    final shaped = node.field("radius_start") != null || node.field("radius_end") != null
      || node.children.exists(child -> child.kind == "stop");
    if (isFillet && (shaped || node.field("mode") != null || node.field("center_face") != null
      || node.field("side_faces") != null)) {
      if (HxonLowererValues.resolveText(eval, '$prefix.mode', "constant") == "full_round") {
        final center = HxonLowererValues.resolveText(eval, '$prefix.center_face', "");
        final sides = HxonLowererValues.resolveStringList(eval, '$prefix.side_faces');
        if (shaped || node.field("radius") != null || (node.field("side_faces") != null && sides == null)) return false;
        return pushEdit(state, featId, sourceId, SolidEdits.resolveFullRound(center, sides));
      }
      if (shaped) return lowerVariableFillet(state, node, prefix, featId, sourceId);
      if (node.field("center_face") != null || node.field("side_faces") != null) return false;
    }
    final picks = documentPicks(state, node, sourceId);
    if (picks != null) {
      final amountField = isFillet ? "radius" : "distance";
      final amount = PartFeatureSemantics.validateFinishAmount(node.kind,
        HxonLowererValues.resolveOptNum(eval, '$prefix.$amountField'));
      return switch amount {
        case Ok(value):
          state.loweredFeatures.push(BlueprintFeature(featId, node.kind, [
            "source" => Text(sourceId),
            amountField => Number(value, "length"),
            "picks" => picks
          ]));
          state.consumed.set(sourceId, true);
          true;
        case Err(_): false;
      };
    }
    if (state.documentNames()) return false;
    return lowerSelectedFinish(state, node, prefix, featId, sourceId, isFillet
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.radius')
      : HxonLowererValues.resolveOptNum(eval, '$prefix.distance'));
  }

  static function lowerVariableFillet(state:HxonLowererState, node:Block, prefix:String, featId:String,
      sourceId:String):Bool {
    final eval = state.eval;
    if (node.field("radius") != null) return false;
    final stops:Array<RadiusStop> = [];
    for (child in node.children) {
      if (child.kind != "stop") continue;
      final path = HxonPath.blockPath(child);
      final u = HxonLowererValues.resolveOptNum(eval, '$path.at');
      final radius = HxonLowererValues.resolveOptNum(eval, '$path.radius');
      if (u == null || radius == null) return false;
      stops.push({u: u, radius: radius});
    }
    final edit = SolidEdits.resolveRadiusLaw(HxonLowererValues.resolveOptNum(eval, '$prefix.radius_start'),
      HxonLowererValues.resolveOptNum(eval, '$prefix.radius_end'), stops);
    final picks = state.geometry?.pickedElements(node, sourceId);
    if (picks != null) return pushEdit(state, featId, sourceId, edit, picks);
    if (state.documentNames()) return false;
    // The selector is that of a constant fillet, whose radius then makes way for the law.
    if (!edit.isOk() || !lowerSelectedFinish(state, node, prefix, featId, sourceId, 1.0)) return false;
    final feature = state.loweredFeatures.pop();
    if (feature == null) return false;
    feature.fields.remove("radius");
    return switch edit {
      case Ok(found):
        for (name => value in SolidEdits.blueprint(featId, sourceId, found).fields) feature.fields.set(name, value);
        state.loweredFeatures.push(feature);
        true;
      case Err(_): false;
    };
  }

  /** A fillet or chamfer of `size` on the edges its fields select rather than pick. */
  static function lowerSelectedFinish(state:HxonLowererState, node:Block, prefix:String, featId:String,
      sourceId:String, size:Null<Float>):Bool {
    final eval = state.eval;
    final isFillet = node.kind == "fillet";
    // Preserve clean Ok(null) fallback to DocumentHxon for explicit edge-ID picks,
    // edge geometry predicates or vertex picks.
    if (node.children.exists(child -> child.kind != "stop")
      || node.field("edge_name") != null
      || node.field("vertex") != null
      || node.field("vertices") != null) {
      return false;
    }
    var expectedCount:Null<Int> = null;
    if (node.field("expected_count") != null) {
      final rawCount = HxonLowererValues.resolveOptNum(eval, '$prefix.expected_count');
      if (rawCount == null || !Math.isFinite(rawCount) || rawCount <= 0.0 || Math.floor(rawCount) != rawCount) {
        return false;
      }
      expectedCount = Math.round(rawCount);
    }
    if (node.field("edge_geometry") != null) {
      final geom = HxonLowererValues.resolveText(eval, '$prefix.edge_geometry', "any");
      if (geom != "any") return false;
    }
    final amount = switch PartFeatureSemantics.validateFinishAmount(node.kind, size) {
      case Ok(v): v;
      case Err(_): return false;
    };

    final finishFields:Map<String, Value> = [
      "source" => Text(sourceId),
      (isFillet ? "radius" : "distance") => Number(amount, "length")
    ];
    var resolvedAxis:Null<Vec3> = null;
    final selectorTokens:Array<String> = [];

    // 1. Direct FeatureGraph selector fields (`edges` / `selector`)
    final edgesKey = if (node.field("edges") != null) '$prefix.edges' else if (node.field("selector") != null)
      '$prefix.selector' else null;
    if (edgesKey != null) {
      final edgeList = HxonLowererValues.resolveStringList(eval, edgesKey);
      if (edgeList != null) {
        for (tok in edgeList) selectorTokens.push(tok);
      } else {
        final edgeStr = HxonLowererValues.resolveText(eval, edgesKey, "");
        if (edgeStr == "") return false;
        selectorTokens.push(edgeStr);
      }
    }

    // 2. Standard .part.hxon geometric query fields (`edge_position`, `edge_parallel`, `edge_axis`)
    if (node.field("edge_position") != null) {
      switch PartFeatureSemantics.edgePositionSelectors(HxonLowererValues.resolveText(eval, '$prefix.edge_position',
        "all")) {
        case Ok(tokens):
          for (tok in tokens) selectorTokens.push(tok);
        case Err(_):
          return false;
      }
    }
    if (node.field("edge_axis") != null) {
      final ax = HxonLowererValues.resolveUnitVec3(eval, '$prefix.edge_axis', {x: 0.0, y: 0.0, z: 1.0});
      if (ax == null) return false;
      resolvedAxis = ax;
    } else if (node.field("axis") != null) {
      final ax = HxonLowererValues.resolveUnitVec3(eval, '$prefix.axis', {x: 0.0, y: 0.0, z: 1.0});
      if (ax == null) return false;
      resolvedAxis = ax;
    }
    if (node.field("edge_parallel") != null) {
      final par = HxonLowererValues.resolveUnitVec3(eval, '$prefix.edge_parallel', {x: 0.0, y: 0.0, z: 1.0});
      if (par == null) return false;
      if (resolvedAxis != null && Math.abs(FeatureGraphCurveOps.dot3(resolvedAxis, par)) < 1.0 - 1e-6) return false;
      resolvedAxis = par;
      selectorTokens.push("vertical");
    }

    // Validate and normalize every selector token via shared PartFeatureSemantics.
    final normalizedSelectors = switch PartFeatureSemantics.normalizeEdgeSelectorTokens(selectorTokens, false) {
      case Ok(kinds): kinds;
      case Err(_): return false;
    };
    if (normalizedSelectors.length == 1) {
      finishFields.set("edges", Text(PartFeatureSemantics.edgeSelectorToken(normalizedSelectors[0])));
    } else if (normalizedSelectors.length > 1) {
      finishFields.set("edges", List([
        for (kind in normalizedSelectors) Text(PartFeatureSemantics.edgeSelectorToken(kind))
      ]));
    }

    // 3. Optional feature tag lineage filter (`feature` / `feature_tag`)
    final featRefKey = HxonLowererValues.fieldRefId(node, "feature")
      ?? HxonLowererValues.fieldRefId(node, "feature_tag");
    if (node.field("feature") != null || node.field("feature_tag") != null) {
      final tagTargetId = featRefKey != null ? (state.idByRef.get(featRefKey) ?? state.resolveRef(featRefKey)) : null;
      if (tagTargetId == null) return false;
      finishFields.set("feature", Text(tagTargetId));
    }

    if (resolvedAxis != null) {
      finishFields.set("axis", List([
        Number(resolvedAxis.x, ""),
        Number(resolvedAxis.y, ""),
        Number(resolvedAxis.z, "")
      ]));
    }
    if (expectedCount != null) {
      finishFields.set("expectedCount", Number(expectedCount, ""));
    }

    state.loweredFeatures.push(BlueprintFeature(featId, isFillet ? "fillet" : "chamfer", finishFields));
    state.consumed.set(sourceId, true);

    // Preserve planar top/bottom cap metadata when rounding or chamfering the 4 edges of a box
    // parallel to a cardinal axis so downstream holes stay on the unified FeatureGraph engine.
    final sourceBox = state.boxMetaById.get(sourceId);
    final snappedAxis = resolvedAxis != null ? HxonLowererValues.snapCardinalAxis(resolvedAxis) : null;
    if (sourceBox != null && snappedAxis != null && normalizedSelectors.length == 1
      && normalizedSelectors[0] == SelectVertical && !sourceBox.faceHoles.keys().hasNext()) {
      final cx = (sourceBox.xmin + sourceBox.xmax) * 0.5;
      final cy = (sourceBox.ymin + sourceBox.ymax) * 0.5;
      final cz = (sourceBox.zmin + sourceBox.zmax) * 0.5;
      final hx = (sourceBox.xmax - sourceBox.xmin) * 0.5;
      final hy = (sourceBox.ymax - sourceBox.ymin) * 0.5;
      final hz = (sourceBox.zmax - sourceBox.zmin) * 0.5;
      final xDir = HxonLowererValues.holeXDirection(snappedAxis);
      final yDir = FeatureGraphCurveOps.cross3(snappedAxis, xDir);
      final halfU = Math.abs(xDir.x) * hx + Math.abs(xDir.y) * hy + Math.abs(xDir.z) * hz;
      final halfV = Math.abs(yDir.x) * hx + Math.abs(yDir.y) * hy + Math.abs(yDir.z) * hz;
      final halfN = Math.abs(snappedAxis.x) * hx + Math.abs(snappedAxis.y) * hy + Math.abs(snappedAxis.z) * hz;
      if (amount > 0.0 && amount < halfU - 1e-3 && amount < halfV - 1e-3) {
        final octagon:Array<LoweredPoint2D> = [
          {x: -halfU + amount, y: -halfV},
          {x: halfU - amount, y: -halfV},
          {x: halfU, y: -halfV + amount},
          {x: halfU, y: halfV - amount},
          {x: halfU - amount, y: halfV},
          {x: -halfU + amount, y: halfV},
          {x: -halfU, y: halfV - amount},
          {x: -halfU, y: -halfV + amount}
        ];
        final capArea = 4.0 * halfU * halfV - 2.0 * amount * amount;
        state.extrudeCapMetaById.set(featId, {
          origin: {x: cx, y: cy, z: cz},
          xDir: xDir,
          yDir: yDir,
          normal: snappedAxis,
          from: -halfN,
          to: halfN,
          outer: octagon,
          holes: [],
          centroidU: 0.0,
          centroidV: 0.0,
          area: capArea,
          faceHoles: Map()
        });
      }
    }
    return true;
  }
}
