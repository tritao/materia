package materia.cad.ui;

import materia.cad.Shape;
import materia.cad.modeling.Vector;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.DocumentHxon.HxonTimelineStep;
import materia.cad.parametric.DocumentHxonSchema.HxonPart;
import materia.cad.parametric.HxonBlockWriter;
import materia.cad.parametric.HxonEdgeSelector;
import materia.cad.parametric.HxonFaceSupport;
import materia.cad.parametric.ParameterKind;
import materia.cad.scene.PartSketch;
import materia.cad.sketch.FaceWorkplane;
import materia.cad.sketch.edit.DimensionInput;
import materia.cad.threads.Threads;
import materia.cad.ui.HxonDocumentSession.HxonSceneNode;
import materia.spatial.Vec3;
import std.document.StructureEdit;
import std.expression.Value;
import std.schema.HxonDocument;

/** Geometric summary of a picked cylindrical or conical face on an evaluated `.part.hxon` solid. */
typedef PickedCylinderInfo = {
  final faceIndex:Int;
  final originMm:Vector;
  final axis:Vector;
  final radiusMm:Float;
  final diameterMm:Float;
  final minAlongMm:Float;
  final maxAlongMm:Float;
  final lengthMm:Float;
  final isInternal:Bool;
  final isConical:Bool;
}

/**
 * Authoring operations for `HxonPartProject`: datum planes, extrusions, holes and threads, solid features, and
 * mirror, rib and split drafts.
 */
internal class HxonPartAuthoring {
  /** The depth a new pad or pocket starts with. */
  static inline final EXTRUSION_DEPTH:String = "5 mm";

  internal static function datumPlanes(part:HxonPartProject):Array<HxonSceneNode> {
    final doc = part.current.partDocument;
    if (doc == null) return [];
    return part.current.sceneTree().filter(node -> node.kind == "datumPlane" && doc.datumPlane(node.id) != null);
  }

  internal static function addDatumPlane(part:HxonPartProject, base:String, offsetMm:Float):Result<Bool, String> {
    final doc = part.current.partDocument;
    if (doc == null || part.editingFeature || part.rolledBack) return Err("Part is not ready for a datum plane");
    if (base != "XY" && base != "XZ" && base != "YZ") return Err("Choose XY, XZ, or YZ as base plane");
    if (!Math.isFinite(offsetMm)) return Err("Offset must be finite");
    final alloc = HxonBlockWriter.nextId(doc, "dp", part.current.sceneTree().map(n -> n.label), "Plane");
    final block = HxonBlockWriter.block("datumPlane", 'Plane ${alloc.number}', alloc.id)
      .text("mode", "offset").text("base", base).lengthMm("offset", offsetMm).build(true);
    final staged = try doc.hxon.restructure([StructureEdit.Insert(doc.hxon.document.roots[0], block)]);
    return part.publishEdit("Add datum plane", staged.source, null, alloc.id);
  }

  internal static function addFaceDatumPlane(part:HxonPartProject, index:Int,
      offsetMm:Float):Result<Bool, String> {
    final doc = part.current.partDocument;
    if (doc == null || part.editingFeature || part.rolledBack || index < 0) return Err("Pick a flat face first");
    if (!Math.isFinite(offsetMm)) return Err("Offset must be finite");
    try {
      final output = doc.document.outputFeature();
      final nodes = part.current.sceneTree();
      final node = nodes.find(n -> n.hasExplicitId && doc.featureByBlockId(n.id) == output);
      if (node == null) return Err("Give the supporting solid a persistent ID first");
      final support = HxonFaceSupport(doc, index, FaceWorkplane.xForNormal);
      final alloc = HxonBlockWriter.nextId(doc, "dp", nodes.map(n -> n.label), "Plane");
      final block = HxonBlockWriter.block("datumPlane", 'Plane ${alloc.number}', alloc.id)
        .text("mode", "offset").ref("support", node.id).rawFields(support.fields())
        .lengthMm("offset", offsetMm).build(true);
      final staged = try doc.hxon.restructure([StructureEdit.Insert(doc.hxon.document.roots[0], block)]);
      return part.publishEdit("Add offset datum plane", staged.source, null, alloc.id);
    } catch (problem:Exception) {
      part.report(problem.message);
      return Err(problem.message);
    }
  }

  /** A plane through `pivot` holding the measured ray and the protractor's normal. */
  internal static function addAngleDatumPlane(part:HxonPartProject, pivot:Vec3, ray:Vec3,
      normal:Vec3):Result<Bool, String> {
    final doc = part.current.partDocument;
    if (doc == null || part.editingFeature || part.rolledBack) return Err("Part is not ready for a datum plane");
    function list(point:Vec3):String
      return '[${point.x.roundTo(6) + 0.0}, ${point.y.roundTo(6) + 0.0}, ${point.z.roundTo(6) + 0.0}]';
    try {
      final alloc = HxonBlockWriter.nextId(doc, "dp", part.current.sceneTree().map(n -> n.label), "Plane");
      final block = HxonBlockWriter.block("datumPlane", 'Plane ${alloc.number}', alloc.id).text("mode", "threePoint")
        .rawFields('origin = ${list(pivot)} x_point = ${list(pivot.add(ray.scale(10.0)))} '
        + 'y_point = ${list(pivot.add(normal.scale(10.0)))}').build(true);
      final staged = try doc.hxon.restructure([StructureEdit.Insert(doc.hxon.document.roots[0], block)]);
      return part.publishEdit("Add angled datum plane", staged.source, null, alloc.id);
    } catch (problem:Exception) {
      part.report(problem.message);
      return Err(problem.message);
    }
  }

  /** `count` copies of the output solid over `spanDeg` about an axis at `pivot`, written as one edit. */
  internal static function addPivotPattern(part:HxonPartProject, pivot:Vec3, axis:Vec3, count:Int,
      spanDeg:Float):Result<Bool, String> {
    final doc = part.current.partDocument;
    if (doc == null || part.editingFeature || part.rolledBack) return Err("Part is not ready for a pattern");
    try {
      final nodes = part.current.sceneTree();
      final output = doc.document.outputFeature();
      final source = nodes.find(n -> n.hasExplicitId && doc.featureByBlockId(n.id) == output);
      if (source == null) return Err("Give the solid a persistent ID first");
      final labels = nodes.map(n -> n.label);
      final line = HxonBlockWriter.nextId(doc, "da", labels, "Pivot axis");
      final alloc = HxonBlockWriter.nextId(doc, "b", labels, "Circular pattern");
      final datum = HxonBlockWriter.block("datumAxis", 'Pivot axis ${line.number}', line.id)
        .lengthMm("origin_x", pivot.x.roundTo(6) + 0.0).lengthMm("origin_y", pivot.y.roundTo(6) + 0.0)
        .lengthMm("origin_z", pivot.z.roundTo(6) + 0.0)
        .rawFields('direction = [${axis.x}, ${axis.y}, ${axis.z}]').build(true);
      final staged = try doc.hxon.restructure([StructureEdit.Insert(doc.hxon.document.roots[0], datum)]);
      final pattern = HxonBlockWriter.block("circularPattern", 'Circular pattern ${alloc.number}', alloc.id)
        .ref("source", source.id).ref("datum_axis", line.id)
        .rawFields('count = $count radius = 0mm span = ${spanDeg.roundTo(6)}deg').build();
      final next = appendOutputTo(staged, alloc.id, pattern)?;
      return part.publishEdit("Add circular pattern", next, null, alloc.id);
    } catch (problem:Exception) {
      part.report(problem.message);
      return Err(problem.message);
    }
  }

  internal static function extrusionBlock(part:HxonPartProject, operation:String):Null<String> {
    if (part.rolledBack) return "Return to the end of history to edit";
    if (part.editingFeature) return "Finish the current edit before extruding";
    final view = part.selectedSketch;
    if (view == null) return "Draw a closed sketch first";
    if (view.openPath) return "The active sketch is an open path • choose a closed one";
    if (view.onOutput) return null;
    if (part.hasSolid) return "Choose a sketch on the current solid, or pick a flat face and use Sketch on face";
    return operation == "pocket" ? "A pocket needs a solid to cut" : null;
  }

  internal static function beginExtrusion(part:HxonPartProject, operation:String):Bool {
    final blocked = extrusionBlock(part, operation);
    final view = part.selectedSketch;
    final doc = part.current.partDocument;
    if (blocked != null || view == null || doc == null || view.revision != part.revision) {
      part.report(blocked ?? "Choose a sketch on the current solid");
      return false;
    }
    try {
      final original:DocumentHxon = doc;
      final feature = newExtrusion(part, original, view, operation);
      final draft = PartLengthDraft(part.current, feature.id, operation,
        amount -> appendOutput(original, feature.id, feature.block(amount)));
      draft.setInput(EXTRUSION_DEPTH, false);
      _ = part.focusStep(-1);
      HxonPartDraftSupport.holdFailure(part);
      part.setFeatureDraft(PartFeatureDraft(draft));
      _ = part.previewFeature();
      return true;
    } catch (problem:Exception) {
      part.report(problem.message);
      return false;
    }
  }

  internal static function extrudeSketch(part:HxonPartProject, operation:String,
      text:String):Result<Bool, String> {
    final result = addExtrusion(part, operation, text);
    switch result {
      case Ok(_): part.report("");
      case Err(reason): part.report(reason);
    }
    return result;
  }

  static function addExtrusion(part:HxonPartProject, operation:String, text:String):Result<Bool, String> {
    if (operation != "pad" && operation != "pocket") return Err("Unknown extrusion operation");
    final blocked = extrusionBlock(part, operation);
    if (blocked != null) return Err(blocked);
    final view = part.selectedSketch;
    final doc = part.current.partDocument;
    if (doc == null || view == null || view.revision != part.revision) {
      return Err("Choose a sketch on the current solid");
    }
    final depth = DimensionInput.parse(text, ParameterKind.Length, doc.part.length_unit);
    if (!depth.ok || depth.name != null || !Math.isFinite(depth.canonical) || depth.canonical <= 0) {
      return Err("Enter a positive extrusion depth");
    }
    final feature = newExtrusion(part, doc, view, operation);
    final source = try appendOutput(doc, feature.id, feature.block(depth.canonical));
    return part.publishEdit((operation == "pad" ? "Pad" : "Pocket") + " sketch", source);
  }

  static function newExtrusion(part:HxonPartProject, doc:DocumentHxon, view:PartSketch,
      operation:String):{
        id:String,
        block:(Float) -> String
      } {
    final label = operation == "pad" ? "Pad" : "Pocket";
    final alloc = HxonBlockWriter.nextId(doc, "b", part.current.sceneTree().map(n -> n.label), label);
    final id = alloc.id;
    final name = label + " " + alloc.number;
    final normal = view.sketch.plane.normal;
    final profile = view.id;
    return {id: id,
      block: amount -> {
        final w = HxonBlockWriter.block("extrude", name, id).ref("source", profile);
        if (view.onOutput) {
          w.text("operation", operation);
        } else {
          w.listFloats("direction", [normal.x, normal.y, normal.z]);
        }
        return w.lengthMm("amount", amount).build();
      }
    };
  }

  internal static function appendOutput(doc:DocumentHxon, id:String, block:String):Result<String, String> {
    return appendOutputTo(doc.hxon, id, block);
  }

  internal static function appendOutputTo(hxon:HxonDocument<HxonPart>, id:String, block:String):Result<String, String> {
    var staged = try hxon.restructure([StructureEdit.Insert(hxon.document.roots[0], block)]);
    final output = staged.document.roots[0].field("output");
    if (output != null) {
      switch output.expression {
        case Text(_), Reference(_): staged = try staged.edit([{field: output, value: Value.Text(id)}]);
        default: return Err("Edit the part output expression before adding a feature");
      }
    }
    return Ok(staged.source);
  }

  /** Convert the hit from the centred viewport mesh into CadKit's hole workplane. */
  internal static function beginHole(part:HxonPartProject):Bool {
    final doc = part.current.partDocument;
    final pick = part.scene.pickedFaceInfo();
    final point = pick?.pointMm;
    if (doc == null || part.editingFeature || part.rolledBack || pick == null || point == null
      || part.scene.selectedId != part.objectId) {
      return false;
    }
    try {
      final shape = doc.result();
      final support = HxonFaceSupport(doc, pick.index, DocumentHxon.holeXDirection);
      final mm = doc.document.metresPerUnit * 1000;
      final center = HxonPartDraftSupport.meshCenter(shape);
      final local = support.plane.toLocal(Vector(center[0] + point[0] / mm, center[1] + point[1] / mm,
        center[2] + point[2] / mm));
      final nodes = part.current.sceneTree();
      final output = doc.document.outputFeature();
      final node = nodes.find(n -> n.hasExplicitId && doc.featureByBlockId(n.id) == output);
      if (node == null) throw Exception("Give the supporting solid a persistent ID first");
      final alloc = HxonBlockWriter.nextId(doc, "b", nodes.map(n -> n.label), "Hole");
      final id = alloc.id;
      final number = alloc.number;
      final target = node.id;
      final original:DocumentHxon = doc;
      final attachment = support.fields();
      final hole = PartHoleDraft(part.current, id, fields -> {
        final block = HxonBlockWriter.block("hole", 'Hole $number', id)
          .ref("target", target).rawFields(attachment).rawFields(fields).build();
        return appendOutput(original, id, block);
      }, (local.x * mm).roundTo(3), (local.y * mm).roundTo(3), {
        targetId: target,
        placementPlane: support.plane
      });
      _ = part.focusStep(-1);
      HxonPartDraftSupport.holdFailure(part);
      part.setFeatureDraft(PartFeatureDraft(hole));
      _ = part.previewFeature();
      return true;
    } catch (problem:Exception) {
      part.report(problem.message);
      return false;
    }
  }

  internal static function hasSweepEdge(part:HxonPartProject):Bool
    return part.scene.selectedId == part.objectId && part.scene.partEdgeSelection().length == 1;

  internal static function canAddSolid(part:HxonPartProject, kind:String):Bool {
    final doc = part.current.partDocument;
    if (doc == null || part.editingFeature || part.rolledBack || PartSolidDraft.title(kind) == "") return false;
    if (PartSolidDraft.needsFace(kind)) return part.scene.selectedId == part.objectId && part.flatFacePicked;
    if (kind == "sweep" && !hasSweepEdge(part)
      && PartSolidDraft.inputs(doc, part.timeline, "guide").length < 2) {
      return false;
    }
    final pair = kind == "boolean" || kind == "loft";
    return PartSolidDraft.inputs(doc, part.timeline, kind).length >= (pair ? 2 : 1);
  }

  internal static function beginSolid(part:HxonPartProject, kind:String):Bool {
    if (!canAddSolid(part, kind)) return false;
    try {
      final doc = part.current.partDocument ?? throw Exception("Missing part");
      final label = PartSolidDraft.title(kind);
      final alloc = HxonBlockWriter.nextId(doc, "b", part.timeline.map(step -> step.label), label);
      final id = alloc.id;
      final number = alloc.number;
      final preferred = part.focusedStep?.id
        ?? (if (kind == "revolve" || kind == "sweep") part.activeSketch?.id else null);
      var attachment = "";
      var support:Null<HxonFaceSupport> = null;
      var edgeSource:Null<HxonTimelineStep> = null;
      if (kind == "sweep" && hasSweepEdge(part)) {
        final output = doc.document.outputFeature();
        final source = part.timeline.find(step -> doc.featureByBlockId(step.id) == output)
          ?? throw Exception("Assign a persistent ID to the path solid first");
        edgeSource = source;
        final shape = doc.result();
        final edge = shape.subshape(CadKit.ShapeKind.Edge, part.scene.partEdgeSelection()[0]);
        defer edge.close();
        attachment = 'path = "${source.id}" ${HxonEdgeSelector.fields(shape, edge)} ';
      } else if (PartSolidDraft.needsFace(kind)) {
        final output = doc.document.outputFeature();
        final source = part.timeline.find(step -> doc.featureByBlockId(step.id) == output)
          ?? throw Exception("Assign a persistent ID to the supporting solid first");
        support = HxonFaceSupport(doc, part.scene.pickedFaceInfo()?.index ?? -1, FaceWorkplane.xForNormal);
        attachment = 'source = "${source.id}" ${support.fields()} ';
      }
      final input = PartSolidDraft(part.current, part.timeline, id, kind, {
        create: fields -> appendOutput(doc, id,
          HxonBlockWriter.block(kind, '$label $number', id).rawFields(attachment).rawFields(fields).build()),
        preferred: preferred,
        support: support,
        edgeSource: edgeSource
      });
      _ = part.focusStep(-1);
      HxonPartDraftSupport.holdFailure(part);
      part.setFeatureDraft(PartFeatureDraft(input));
      _ = part.previewFeature();
      return true;
    } catch (problem:Exception) {
      part.report(problem.message);
      return false;
    }
  }

  // --- Wave 5-7 Direct Modeling Authoring (Cylinder detection, Split, Thread, Coaxial Hole, Sheet Flange Draft) ---

  static function outputNodeId(part:HxonPartProject, doc:DocumentHxon):Null<String> {
    final output = doc.document.outputFeature();
    final node = part.current.sceneTree().find(n -> n.hasExplicitId && doc.featureByBlockId(n.id) == output);
    return node?.id;
  }

  static function solidProjectionRange(shape:Shape, baseOrigin:Vector, normal:Vector):{min:Float, max:Float} {
    final bounds = shape.bounds();
    final lo = bounds.get_min();
    final hi = bounds.get_max();
    final xs = [lo.get_x(), hi.get_x()];
    final ys = [lo.get_y(), hi.get_y()];
    final zs = [lo.get_z(), hi.get_z()];
    var minD = Math.POSITIVE_INFINITY;
    var maxD = Math.NEGATIVE_INFINITY;
    for (x in xs) {
      for (y in ys) {
        for (z in zs) {
          final d = (x - baseOrigin.x) * normal.x + (y - baseOrigin.y) * normal.y + (z - baseOrigin.z) * normal.z;
          if (d < minD) minD = d;
          if (d > maxD) maxD = d;
        }
      }
    }
    return {min: minD, max: maxD};
  }

  /** Detect cylindrical or conical surface geometry on the picked face (or explicit `faceIndex`). */
  internal static function pickedCylinderInfo(part:HxonPartProject, ?faceIndex:Int):Null<PickedCylinderInfo> {
    final doc = part.current.partDocument;
    if (doc == null || part.editingFeature || part.rolledBack || !part.hasSolid) return null;
    final idx = faceIndex ?? (part.scene.pickedFaceInfo()?.index ?? -1);
    if (idx < 0) return null;
    final shape = doc.result();
    if (idx >= shape.subshapeCount(CadKit.ShapeKind.Face)) return null;
    final face = shape.subshape(CadKit.ShapeKind.Face, idx);
    defer face.close();
    final kind = face.surfaceKind();
    if (kind != CadKit.SurfaceKind.Cylinder && kind != CadKit.SurfaceKind.Cone) return null;
    try {
      final geoAxis = face.faceAxis();
      final radius = geoAxis.get_radius();
      if (!Math.isFinite(radius) || radius <= 1e-9) return null;
      final mm = doc.document.metresPerUnit * 1000.0;
      final axisOrig = Vector.fromNative(geoAxis.get_origin());
      final axisDir = Vector.fromNative(geoAxis.get_direction()).normalized();
      final span = Threads.extent(face);
      final faceCenter = Vector.fromNative(face.center());
      final faceNormal = Vector.fromNative(face.faceNormal()).normalized();
      final rel = faceCenter.subtract(axisOrig);
      final radial = rel.subtract(axisDir.scale(rel.dot(axisDir)));
      var isInternal = false;
      if (radial.length() > radius * 0.05) {
        isInternal = radial.dot(faceNormal) < 0.0;
      } else {
        final fmesh = face.tessellate(Math.max(0.05, radius * 0.1), 0.5);
        if (fmesh.vertexCount > 0) {
          final vp = Vector(fmesh.vertices.getDouble(0), fmesh.vertices.getDouble(8), fmesh.vertices.getDouble(16));
          final vn = Vector(fmesh.normals.getDouble(0), fmesh.normals.getDouble(8), fmesh.normals.getDouble(16));
          final vRel = vp.subtract(axisOrig);
          final vRad = vRel.subtract(axisDir.scale(vRel.dot(axisDir)));
          isInternal = vRad.dot(vn) < 0.0;
        }
      }
      final startWorld = axisOrig.add(axisDir.scale(span.minimum));
      final radiusMm = radius * mm;
      return {
        faceIndex: idx,
        originMm: startWorld.scale(mm),
        axis: axisDir,
        radiusMm: radiusMm,
        diameterMm: radiusMm * 2.0,
        minAlongMm: span.minimum * mm,
        maxAlongMm: span.maximum * mm,
        lengthMm: (span.maximum - span.minimum) * mm,
        isInternal: isInternal,
        isConical: kind == CadKit.SurfaceKind.Cone
      };
    } catch (_:Exception) {
      return null;
    }
  }

  /** Open a live `PartSplitDraft` positioned on the picked planar face. */
  internal static function beginFaceSplit(part:HxonPartProject):Bool {
    final doc = part.current.partDocument;
    final pick = part.scene.pickedFaceInfo();
    if (doc == null || part.editingFeature || part.rolledBack || !part.hasSolid || pick == null || !part.flatFacePicked)
      {
      return false;
    }
    try {
      final target = outputNodeId(part, doc) ?? throw Exception("Give the supporting solid a persistent ID first");
      final shape = doc.result();
      final face = shape.subshape(CadKit.ShapeKind.Face, pick.index);
      defer face.close();
      if (face.surfaceKind() != CadKit.SurfaceKind.Plane) throw Exception("Select a flat face");
      final normal = Vector.fromNative(face.faceNormal()).normalized();
      final fc = Vector.fromNative(face.center());
      final mm = doc.document.metresPerUnit * 1000.0;
      final range = solidProjectionRange(shape, fc, normal);
      final span = range.max - range.min;
      var initOffsetMm = 0.0;
      var initKeep = "positive";
      if (range.max <= 1e-3 * Math.max(1.0, span)) {
        initOffsetMm = -Math.max(0.5, (span * mm * 0.25).roundTo(1));
        initKeep = "negative";
      } else if (range.min >= -1e-3 * Math.max(1.0, span)) {
        initOffsetMm = Math.max(0.5, (span * mm * 0.25).roundTo(1));
        initKeep = "positive";
      }
      final baseOriginMm = fc.scale(mm);
      final ox = baseOriginMm.x.roundTo(4);
      final oy = baseOriginMm.y.roundTo(4);
      final oz = baseOriginMm.z.roundTo(4);
      final nx = normal.x.roundTo(6);
      final ny = normal.y.roundTo(6);
      final nz = normal.z.roundTo(6);
      final alloc = HxonBlockWriter.nextId(doc, "sp", part.current.sceneTree().map(n -> n.label), "Split");
      final id = alloc.id;
      final number = alloc.number;
      final original:DocumentHxon = doc;
      final draft = PartSplitDraft(part.current, id, {create: (offMm, keepSide) -> {
        final block = HxonBlockWriter.block("split", 'Split $number', id)
          .ref("target", target)
          .listFloats("origin", [ox, oy, oz])
          .listFloats("normal", [nx, ny, nz])
          .lengthMm("offset", offMm)
          .text("keep", keepSide)
          .build();
        return appendOutput(original, id, block);
      },
        targetId: target,
        baseOriginMm: baseOriginMm,
        normal: normal,
        initialOffsetMm: initOffsetMm,
        initialKeep: initKeep});
      _ = part.focusStep(-1);
      HxonPartDraftSupport.holdFailure(part);
      part.setFeatureDraft(PartFeatureDraft(draft));
      _ = part.previewFeature();
      return true;
    } catch (problem:Exception) {
      part.report(problem.message);
      return false;
    }
  }

  /** Open a live `PartSplitDraft` referencing an authored datum plane `plane = #<datumId>`. */
  internal static function beginDatumPlaneSplit(part:HxonPartProject, datumId:String):Bool {
    final doc = part.current.partDocument;
    if (doc == null || part.editingFeature || part.rolledBack || !part.hasSolid) return false;
    final dp = doc.datumPlane(datumId);
    if (dp == null) return false;
    try {
      final target = outputNodeId(part, doc) ?? throw Exception("Give the supporting solid a persistent ID first");
      final shape = doc.result();
      final mm = doc.document.metresPerUnit * 1000.0;
      final normal = dp.normal.normalized();
      final range = solidProjectionRange(shape, dp.origin, normal);
      var initOffsetMm = 0.0;
      var initKeep = "positive";
      if (!(range.min < -1e-3 && range.max > 1e-3)) {
        initOffsetMm = ((range.min + range.max) * 0.5 * mm).roundTo(1);
        initKeep = "positive";
      }
      final alloc = HxonBlockWriter.nextId(doc, "sp", part.current.sceneTree().map(n -> n.label), "Split");
      final id = alloc.id;
      final number = alloc.number;
      final original:DocumentHxon = doc;
      final draft = PartSplitDraft(part.current, id, {create: (offMm, keepSide) -> {
        final block = HxonBlockWriter.block("split", 'Split $number', id)
          .ref("target", target)
          .rawFields('plane = #$datumId')
          .lengthMm("offset", offMm)
          .text("keep", keepSide)
          .build();
        return appendOutput(original, id, block);
      },
        targetId: target,
        planeRef: datumId,
        baseOriginMm: dp.origin.scale(mm),
        normal: normal,
        initialOffsetMm: initOffsetMm,
        initialKeep: initKeep});
      _ = part.focusStep(-1);
      HxonPartDraftSupport.holdFailure(part);
      part.setFeatureDraft(PartFeatureDraft(draft));
      _ = part.previewFeature();
      return true;
    } catch (problem:Exception) {
      part.report(problem.message);
      return false;
    }
  }

  /** Open a live `PartThreadDraft` auto-configured from the picked cylindrical/conical face. */
  internal static function beginThread(part:HxonPartProject):Bool {
    final doc = part.current.partDocument;
    if (doc == null || part.editingFeature || part.rolledBack || !part.hasSolid) return false;
    final cyl = pickedCylinderInfo(part);
    if (cyl == null) return false;
    try {
      final target = outputNodeId(part, doc) ?? throw Exception("Give the supporting solid a persistent ID first");
      final iso = PartThreadDraft.inferIsoMetric(cyl.diameterMm, cyl.isInternal);
      final side = cyl.isInternal ? "internal" : "external";
      final defaultLen = Math.min(cyl.lengthMm, Math.max(iso.pitch * 2.0, (cyl.lengthMm * 0.75).roundTo(1))).roundTo(2);
      final effLen = defaultLen > iso.pitch ? defaultLen : Math.max(iso.pitch, cyl.lengthMm.roundTo(2));
      final ox = cyl.originMm.x.roundTo(4);
      final oy = cyl.originMm.y.roundTo(4);
      final oz = cyl.originMm.z.roundTo(4);
      final ax = cyl.axis.x.roundTo(6);
      final ay = cyl.axis.y.roundTo(6);
      final az = cyl.axis.z.roundTo(6);
      final alloc = HxonBlockWriter.nextId(doc, "th", part.current.sceneTree().map(n -> n.label), "Thread");
      final id = alloc.id;
      final number = alloc.number;
      final original:DocumentHxon = doc;
      final draft = PartThreadDraft(part.current, id, {create: fields -> {
        final block = HxonBlockWriter.block("thread", 'Thread $number', id)
          .ref("target", target)
          .lengthMm("origin_x", ox)
          .lengthMm("origin_y", oy)
          .lengthMm("origin_z", oz)
          .listFloats("axis", [ax, ay, az])
          .rawFields(fields)
          .build();
        return appendOutput(original, id, block);
      },
        targetId: target,
        originMm: cyl.originMm,
        axis: cyl.axis,
        diameterMm: iso.nominal,
        pitchMm: iso.pitch,
        lengthMm: effLen,
        side: side,
        cosmetic: false});
      _ = part.focusStep(-1);
      HxonPartDraftSupport.holdFailure(part);
      part.setFeatureDraft(PartFeatureDraft(draft));
      _ = part.previewFeature();
      return true;
    } catch (problem:Exception) {
      part.report(problem.message);
      return false;
    }
  }

  static function findCoaxialEndFace(shape:Shape, cyl:PickedCylinderInfo, mm:Float,
      pickPointMm:Null<Array<Float>>):Int {
    final count = shape.subshapeCount(CadKit.ShapeKind.Face);
    final cylStart = cyl.originMm.scale(1.0 / mm);
    final cylEnd = cylStart.add(cyl.axis.scale(cyl.lengthMm / mm));
    final centerMesh = HxonPartDraftSupport.meshCenter(shape);
    final pickWorld = pickPointMm == null
      ? cylEnd
      : Vector(centerMesh[0] + pickPointMm[0] / mm, centerMesh[1] + pickPointMm[1] / mm,
      centerMesh[2] + pickPointMm[2] / mm);
    var bestIdx = -1;
    var bestScore = Math.POSITIVE_INFINITY;
    for (i in 0...count) {
      final f = shape.subshape(CadKit.ShapeKind.Face, i);
      defer f.close();
      if (f.surfaceKind() != CadKit.SurfaceKind.Plane) continue;
      final fn = Vector.fromNative(f.faceNormal()).normalized();
      final dot = fn.dot(cyl.axis);
      if (Math.abs(dot) < 0.999) continue;
      final fc = Vector.fromNative(f.center());
      final t = fc.subtract(cylStart).dot(fn) / dot;
      final hit = cylStart.add(cyl.axis.scale(t));
      final bb = f.bounds();
      final lo = bb.get_min();
      final hi = bb.get_max();
      final tol = Math.max(1e-3, cyl.radiusMm / mm * 0.05);
      if (hit.x < lo.get_x() - tol || hit.x > hi.get_x() + tol
        || hit.y < lo.get_y() - tol || hit.y > hi.get_y() + tol
        || hit.z < lo.get_z() - tol || hit.z > hi.get_z() + tol) {
        continue;
      }
      final distToEnd = Math.min(hit.subtract(cylStart).length(), hit.subtract(cylEnd).length());
      final distToPick = hit.subtract(pickWorld).length();
      final score = distToEnd * 10.0 + distToPick;
      if (score < bestScore) {
        bestScore = score;
        bestIdx = i;
      }
    }
    return bestIdx;
  }

  internal static function canBeginCoaxialHole(part:HxonPartProject, ?faceIndex:Int):Bool {
    final doc = part.current.partDocument;
    final cyl = pickedCylinderInfo(part, faceIndex);
    if (doc == null || cyl == null) return false;
    final mm = doc.document.metresPerUnit * 1000.0;
    return findCoaxialEndFace(doc.result(), cyl, mm, part.scene.pickedFaceInfo()?.pointMm) >= 0;
  }

  /** Open a live `PartHoleDraft` locked coaxially onto the end face of the picked cylindrical face. */
  internal static function beginCoaxialHole(part:HxonPartProject):Bool {
    final doc = part.current.partDocument;
    if (doc == null || part.editingFeature || part.rolledBack || !part.hasSolid) return false;
    final cyl = pickedCylinderInfo(part);
    if (cyl == null) return false;
    try {
      final shape = doc.result();
      final mm = doc.document.metresPerUnit * 1000.0;
      final endFaceIdx = findCoaxialEndFace(shape, cyl, mm, part.scene.pickedFaceInfo()?.pointMm);
      if (endFaceIdx < 0) throw Exception("No perpendicular planar end face found for coaxial hole");
      final support = HxonFaceSupport(doc, endFaceIdx, DocumentHxon.holeXDirection);
      final axisOrigin = cyl.originMm.scale(1.0 / mm);
      final denom = cyl.axis.dot(support.plane.normal);
      if (Math.abs(denom) <= 1e-9) throw Exception("End face is parallel to cylinder axis");
      final t = support.plane.origin.subtract(axisOrigin).dot(support.plane.normal) / denom;
      final hitWorld = axisOrigin.add(cyl.axis.scale(t));
      final local = support.plane.toLocal(hitWorld);
      final target = outputNodeId(part, doc) ?? throw Exception("Give the supporting solid a persistent ID first");
      final nodes = part.current.sceneTree();
      final alloc = HxonBlockWriter.nextId(doc, "b", nodes.map(n -> n.label), "Hole");
      final id = alloc.id;
      final number = alloc.number;
      final original:DocumentHxon = doc;
      final attachment = support.fields();
      final defaultDia = Math.min(5.0, Math.max(1.0, (cyl.diameterMm * 0.5).roundTo(1)));
      final hole = PartHoleDraft(part.current, id, fields -> {
        final block = HxonBlockWriter.block("hole", 'Hole $number', id)
          .ref("target", target).rawFields(attachment).rawFields(fields).build();
        return appendOutput(original, id, block);
      }, (local.x * mm).roundTo(3), (local.y * mm).roundTo(3), {
        diameterMm: defaultDia,
        targetId: target,
        placementPlane: support.plane
      });
      _ = part.focusStep(-1);
      HxonPartDraftSupport.holdFailure(part);
      part.setFeatureDraft(PartFeatureDraft(hole));
      _ = part.previewFeature();
      return true;
    } catch (problem:Exception) {
      part.report(problem.message);
      return false;
    }
  }

  internal static function openDraft(part:HxonPartProject, input:PartFeatureDraft.PartFeatureInput):Bool {
    _ = part.focusStep(-1);
    HxonPartDraftSupport.holdFailure(part);
    part.setFeatureDraft(PartFeatureDraft(input));
    _ = part.previewFeature();
    return true;
  }

  internal static function canModelSolid(part:HxonPartProject):Bool
    return !part.editingFeature && !part.rolledBack && part.hasSolid;

  /** Allocate and open a `PartMirrorDraft` of the output solid on the plane `placement` describes. */
  static function beginMirror(part:HxonPartProject, doc:DocumentHxon, placement:{
    ?datumId:String,
    ?plane:String,
    ?normal:Vector,
    ?originMm:Vector,
    ?offsetMm:Float
  }):Bool {
    final source = outputNodeId(part, doc) ?? throw Exception("Give the supporting solid a persistent ID first");
    final alloc = HxonBlockWriter.nextId(doc, "mr", part.current.sceneTree().map(n -> n.label), "Mirror");
    final id = alloc.id;
    return openDraft(part, PartMirrorDraft(part.current, id, {create: spec -> {
      final writer = HxonBlockWriter.block("mirror", 'Mirror ${alloc.number}', id).ref("source", source);
      if (spec.datumId != null) {
        writer.rawFields('datum_plane = #${spec.datumId}');
      } else {
        if (spec.plane != null) writer.text("plane", spec.plane);
        else writer.listFloats("normal", [spec.normal.x, spec.normal.y, spec.normal.z]);
        writer.lengthMm("offset", spec.offsetMm);
      }
      return appendOutput(doc, id, writer.bool("merge", spec.merge).build());
    },
      sourceId: source,
      datumId: placement.datumId,
      plane: placement.plane,
      normal: placement.normal,
      originMm: placement.originMm,
      offsetMm: placement.offsetMm}));
  }

  /** Open a live `PartMirrorDraft` across the picked planar face. */
  internal static function beginFaceMirror(part:HxonPartProject):Bool {
    final doc = part.current.partDocument;
    final pick = part.scene.pickedFaceInfo();
    if (doc == null || pick == null || !canModelSolid(part) || !part.flatFacePicked) return false;
    try {
      final face = doc.result().subshape(CadKit.ShapeKind.Face, pick.index);
      defer face.close();
      final normal = Vector.fromNative(face.faceNormal()).normalized();
      final center = Vector.fromNative(face.center()).scale(doc.document.metresPerUnit * 1000.0);
      final plane = PartMirrorDraft.canonicalPlane(normal);
      final along = plane == null ? normal : PartMirrorDraft.canonicalNormal(plane);
      return beginMirror(part, doc, {plane: plane, normal: along, offsetMm: center.dot(along).roundTo(6)});
    } catch (problem:Exception) {
      part.report(problem.message);
      return false;
    }
  }

  /** Open a live `PartMirrorDraft` across an authored datum plane. */
  internal static function beginDatumPlaneMirror(part:HxonPartProject, datumId:String):Bool {
    final doc = part.current.partDocument;
    if (doc == null || !canModelSolid(part)) return false;
    final datum = doc.datumPlane(datumId);
    if (datum == null) return false;
    try {
      return beginMirror(part, doc, {
        datumId: datumId,
        normal: datum.normal,
        originMm: datum.origin.scale(doc.document.metresPerUnit * 1000.0)
      });
    } catch (problem:Exception) {
      part.report(problem.message);
      return false;
    }
  }

  /** Open a live `PartMirrorDraft` across a canonical `XY` / `XZ` / `YZ` plane. */
  internal static function beginPlaneMirror(part:HxonPartProject, plane:String, offsetMm:Float):Bool {
    final doc = part.current.partDocument;
    if (doc == null || !canModelSolid(part) || !PartMirrorDraft.isCanonicalPlane(plane)) return false;
    try {
      return beginMirror(part, doc, {plane: plane, offsetMm: offsetMm});
    } catch (problem:Exception) {
      part.report(problem.message);
      return false;
    }
  }

  /**
   * Open a live `PartRibDraft` standing on the picked planar face. The web follows a straight open path through the
   * face's centre along its longer side, authored as a sketch on that face in the same edit, so it can be redrawn later.
   */
  internal static function beginRib(part:HxonPartProject):Bool {
    final doc = part.current.partDocument;
    final pick = part.scene.pickedFaceInfo();
    if (doc == null || pick == null || !canModelSolid(part) || !part.flatFacePicked) return false;
    try {
      final target = outputNodeId(part, doc) ?? throw Exception("Give the supporting solid a persistent ID first");
      final mm = doc.document.metresPerUnit * 1000.0;
      final support = HxonFaceSupport(doc, pick.index, FaceWorkplane.xForNormal);
      final plane = support.plane;
      final normal = plane.normal.normalized();
      final face = doc.result().subshape(CadKit.ShapeKind.Face, pick.index);
      defer face.close();
      final center = Vector.fromNative(face.center());
      final local = plane.toLocal(center);
      final xDirection = plane.xDirection.normalized();
      final yDirection = plane.yDirection.normalized();
      final spanX = solidProjectionRange(face, center, xDirection);
      final spanY = solidProjectionRange(face, center, yDirection);
      final alongX = spanX.max - spanX.min >= spanY.max - spanY.min;
      final span = alongX ? spanX : spanY;
      final reach = Math.min(-span.min, span.max) * 0.8;
      if (reach * mm < 0.5) throw Exception("The picked face is too small for a rib");
      final length = 2.0 * reach * mm;
      final cx = local.x * mm;
      final cy = local.y * mm;
      final half = reach * mm;
      final ax = (alongX ? cx - half : cx).roundTo(3);
      final ay = (alongX ? cy : cy - half).roundTo(3);
      final bx = (alongX ? cx + half : cx).roundTo(3);
      final by = (alongX ? cy : cy + half).roundTo(3);
      final labels = part.current.sceneTree().map(n -> n.label);
      final sketch = HxonBlockWriter.nextId(doc, "f", labels, "Rib path");
      final alloc = HxonBlockWriter.nextId(doc, "rb", labels, "Rib");
      final id = alloc.id;
      final path = HxonBlockWriter.block("constrained", 'Rib path ${sketch.number}', sketch.id)
        .ref("support", target).rawFields(support.fields()).bool("open_path", true)
        .rawFields('point #a { x = ${ax}mm y = ${ay}mm }').rawFields('point #b { x = ${bx}mm y = ${by}mm }')
        .rawFields('line #web { start = "a" end = "b" }').build(true);
      return openDraft(part, PartRibDraft(part.current, id, {create: spec -> {
        final staged = try doc.hxon.restructure([StructureEdit.Insert(doc.hxon.document.roots[0], path)]);
        final writer = HxonBlockWriter.block("rib", 'Rib ${alloc.number}', id).ref("target", target)
          .ref("path", sketch.id).lengthMm("thickness", spec.thicknessMm);
        if (spec.depthMm != null) writer.lengthMm("depth", spec.depthMm);
        if (spec.draftAngleDeg != 0.0) writer.angleDeg("draft", spec.draftAngleDeg);
        return appendOutputTo(staged, id, writer.text("side", spec.side).build(true));
      },
        targetId: target,
        frame: {
          originMm: center.scale(mm),
          normal: normal,
          tangent: alongX ? xDirection : yDirection,
          straightMm: length
        },
        thicknessMm: Math.max(1.0, (length * 0.06).roundTo(1)),
        depthMm: Math.max(2.0, (length * 0.2).roundTo(1))}));
    } catch (problem:Exception) {
      part.report(problem.message);
      return false;
    }
  }
}
