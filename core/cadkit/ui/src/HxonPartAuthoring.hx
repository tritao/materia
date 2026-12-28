package cadkit.ui;

import cadkit.Shape;
import cadkit.modeling.Vector;
import cadkit.parametric.DocumentHxon;
import cadkit.parametric.DocumentHxon.HxonTimelineStep;
import cadkit.parametric.HxonBlockWriter;
import cadkit.parametric.HxonEdgePicks;
import cadkit.parametric.HxonEdgeSelector;
import cadkit.parametric.HxonFaceSupport;
import cadkit.parametric.ParameterKind;
import cadkit.scene.PartSketch;
import cadkit.sheetmetal.FlatBend;
import cadkit.sheetmetal.FlatPattern;
import cadkit.sheetmetal.Sheet;
import cadkit.sheetmetal.SheetEdgeReference;
import cadkit.sheetmetal.SheetFeature;
import cadkit.sheetmetal.SheetHxon;
import cadkit.sketch.FaceWorkplane;
import cadkit.sketch.edit.DimensionInput;
import cadkit.threads.Threads;
import cadkit.ui.HxonDocumentSession.HxonSceneNode;
import std.collections.ReadonlyArray;
import std.document.StructureEdit;
import std.expression.Value;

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

/** Resolved sheet-metal wall edge reference and 3D frame (in canonical mm) for live flange drafts. */
internal typedef SheetEdgePickInfo = {
  final sourceId:String;
  final ref:SheetEdgeReference;
  final midpointMm:Vector;
  final wallNormal:Vector;
  final edgeOutward:Vector;
  final edgeTangent:Vector;
  final defaultRadiusMm:Float;
}

/**
 * Authoring operations for `HxonPartProject`: datum planes, sheet-metal authoring and flat-pattern
 * views, extrusions, holes, solid features, and edge picks.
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

  internal static function isSheetPart(part:HxonPartProject):Bool {
    final doc = part.current.partDocument;
    return doc != null && SheetHxon.sheetFeature(doc) != null;
  }

  internal static function sheetFlatPattern(part:HxonPartProject):Null<FlatPattern> {
    final doc = part.current.partDocument;
    return doc == null ? null : SheetHxon.flatPattern(doc);
  }

  internal static function sheetBends(part:HxonPartProject):ReadonlyArray<FlatBend> {
    final pattern = sheetFlatPattern(part);
    return pattern == null ? [] : pattern.bends();
  }

  internal static function setSheetFlatView(part:HxonPartProject, flat:Bool):Bool {
    final doc = part.current.partDocument;
    if (doc == null || part.editingFeature || part.rolledBack || !isSheetPart(part)) return false;
    if (part.sheetFlatView == flat) return true;
    try {
      if (flat) {
        final flatShape = SheetHxon.flatShape(doc);
        if (flatShape == null) return false;
        defer flatShape.close();
        final preview = HxonPartDraftSupport.project(part.current, part.revision, {
          withSketch: false,
          serial: part.nextPreviewSerial(),
          overrideShape: flatShape
        });
        part.scene.replacePartGeometry(preview.item, preview.meshes);
      } else {
        final preview = HxonPartDraftSupport.project(part.current, part.revision, {
          withSketch: false,
          serial: part.nextPreviewSerial()
        });
        part.scene.replacePartGeometry(preview.item, preview.meshes);
      }
      part.setSheetFlatViewFlag(flat);
      part.scene.partFocusChanged();
      part.report("");
      return true;
    } catch (failure:Exception) {
      part.report(failure.message);
      return false;
    }
  }

  internal static function exportSheetFlat(part:HxonPartProject, svg:Bool):Result<String, String> {
    final doc = part.current.partDocument;
    if (doc == null || !isSheetPart(part)) return Err("Current part is not a sheet-metal part");
    return try Ok(SheetHxon.exportFlat(doc, svg)) catch (failure:Exception) Err(failure.message);
  }

  internal static function canAddSheetBase(part:HxonPartProject):Bool {
    final view = part.selectedSketch;
    return !part.editingFeature && !part.rolledBack && !part.hasSolid && view != null && !view.openPath;
  }

  internal static function addSheetBase(part:HxonPartProject, thicknessMm:Float, material:String,
      kFactor:Float):Result<Bool, String> {
    final doc = part.current.partDocument;
    final view = part.selectedSketch;
    if (doc == null || view == null || !canAddSheetBase(part)) return Err("Draw a closed profile sketch first");
    if (!Math.isFinite(thicknessMm) || thicknessMm <= 0) return Err("Thickness must be positive");
    final alloc = HxonBlockWriter.nextId(doc, "sh", part.current.sceneTree().map(n -> n.label), "Sheet Base");
    final block = HxonBlockWriter.block("sheetBase", 'Sheet Base ${alloc.number}', alloc.id)
      .ref("source", view.id).text("material", material).lengthMm("thickness", thicknessMm)
      .float("k_factor", kFactor).build(true);
    final source = try appendOutput(doc, alloc.id, block);
    return part.publishEdit("Add sheet base", source, null, alloc.id);
  }

  internal static function canAddSheetFlange(part:HxonPartProject):Bool
    return !part.editingFeature && !part.rolledBack && isSheetPart(part) && !part.sheetFlatView
      && part.scene.selectedId == part.objectId && part.scene.pickedFaceInfo() != null;

  static function pickedSheetEdge(part:HxonPartProject):Result<{sourceId:String, ref:SheetEdgeReference}, String> {
    final doc = part.current.partDocument;
    final pick = part.scene.pickedFaceInfo();
    if (doc == null || pick == null || !isSheetPart(part) || part.sheetFlatView) {
      return Err("Pick a straight wall-side face on the folded sheet");
    }
    final sheet = SheetHxon.sheetFeature(doc);
    if (sheet == null) return Err("Current part has no sheet-metal output");
    final nodes = part.current.sceneTree();
    final node = nodes.find(n -> n.hasExplicitId && doc.featureByBlockId(n.id) == sheet);
    if (node == null) return Err("Give the sheet output feature a persistent ID first");
    final shape = doc.result();
    if (pick.index < 0 || pick.index >= shape.subshapeCount(CadKit.ShapeKind.Face)) {
      return Err("Picked face is out of range");
    }
    final face = shape.subshape(CadKit.ShapeKind.Face, pick.index);
    defer face.close();
    return try Ok({sourceId: node.id, ref: SheetEdgeReference.fromFace(sheet.sheet(), face)})
      catch (failure:Exception) Err(failure.message);
  }

  internal static function addSheetFlange(part:HxonPartProject, lengthMm:Float, angleDeg:Float,
      radiusMm:Float):Result<Bool, String> {
    final doc = part.current.partDocument;
    if (doc == null || !canAddSheetFlange(part)) return Err("Pick a straight wall-side face on the folded sheet");
    final picked = switch pickedSheetEdge(part) {
      case Ok(v): v;
      case Err(reason):
        part.report(reason);
        return Err(reason);
    };
    final alloc = HxonBlockWriter.nextId(doc, "fl", part.current.sceneTree().map(n -> n.label), "Flange");
    final block = HxonBlockWriter.block("sheetFlange", 'Flange ${alloc.number}', alloc.id)
      .ref("source", picked.sourceId).int("wall", picked.ref.wall).text("edge_id", picked.ref.identity)
      .lengthMm("length", lengthMm).angleDeg("angle", angleDeg).lengthMm("radius", radiusMm).build(true);
    final source = try appendOutput(doc, alloc.id, block);
    return part.publishEdit("Add sheet flange", source, null, alloc.id);
  }

  internal static function addSheetHem(part:HxonPartProject, lengthMm:Float, gapMm:Float,
      type:String):Result<Bool, String> {
    final doc = part.current.partDocument;
    if (doc == null || !canAddSheetFlange(part)) return Err("Pick a straight wall-side face on the folded sheet");
    final picked = switch pickedSheetEdge(part) {
      case Ok(v): v;
      case Err(reason):
        part.report(reason);
        return Err(reason);
    };
    final alloc = HxonBlockWriter.nextId(doc, "hm", part.current.sceneTree().map(n -> n.label), "Hem");
    final block = HxonBlockWriter.block("sheetHem", 'Hem ${alloc.number}', alloc.id)
      .ref("source", picked.sourceId).int("wall", picked.ref.wall).text("edge_id", picked.ref.identity)
      .text("type", type).lengthMm("length", lengthMm).lengthMm("gap", gapMm).build(true);
    final source = try appendOutput(doc, alloc.id, block);
    return part.publishEdit("Add sheet hem", source, null, alloc.id);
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

  static function appendOutput(doc:DocumentHxon, id:String, block:String):Result<String, String> {
    var staged = try doc.hxon.restructure([StructureEdit.Insert(doc.hxon.document.roots[0], block)]);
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

  internal static function editEdges(part:HxonPartProject):Bool {
    final draft = part.featureDraft;
    final picks = draft?.length?.picks;
    if (draft == null || picks == null || part.pickingEdges) return false;
    if (draft.pending) _ = part.previewFeature();
    HxonPartDraftSupport.showFeature(part, part.current, picks.producer);
    part.scene.showPartEdges(part.objectId, picks.indices);
    draft.validSource = null;
    part.setPickingEdges(true);
    HxonPartDraftSupport.clearFailure(part);
    return true;
  }

  internal static function previewEdges(part:HxonPartProject):Bool {
    final picks = part.featureDraft?.length?.picks;
    if (!part.pickingEdges || picks == null) return false;
    try picks.select(part.scene.partEdgeSelection()) catch (problem:Exception) {
      part.report(problem.message);
      return false;
    }
    part.setPickingEdges(false);
    return part.previewFeature();
  }

  internal static function beginEdgeSet(part:HxonPartProject, kind:String, indices:Array<Int>):Bool {
    final doc = part.current.partDocument;
    if (doc == null || part.editingFeature || part.rolledBack || indices.length == 0
      || (kind != "fillet" && kind != "chamfer")) {
      return false;
    }
    try {
      final output = doc.document.outputFeature();
      final nodes = part.current.sceneTree();
      final node = nodes.find(n -> n.hasExplicitId && doc.featureByBlockId(n.id) == output);
      if (node == null) throw Exception("Give the supporting solid a persistent ID first");
      final picks = HxonEdgePicks(doc, node.id, []);
      picks.select(indices);
      final label = kind == "fillet" ? "Fillet" : "Chamfer";
      final field = kind == "fillet" ? "radius" : "distance";
      final alloc = HxonBlockWriter.nextId(doc, "b", nodes.map(n -> n.label), label);
      final id = alloc.id;
      final number = alloc.number;
      final sourceId = node.id;
      final original:DocumentHxon = doc;
      final draft = PartLengthDraft(part.current, id, kind, amount -> {
        final block = HxonBlockWriter.block(kind, '$label $number', id)
          .ref("source", sourceId).lengthMm(field, amount).rawFields(picks.source()).build();
        return appendOutput(original, id, block);
      }, picks);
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

  static function isSheetEdgeBent(sheet:Sheet, wallId:Int, edgeIdentity:String):Bool {
    for (b in sheet.bends()) {
      if (b.wallA == wallId && b.edgeA.identity == edgeIdentity) return true;
      if (b.wallB == wallId && b.edgeB.identity == edgeIdentity) return true;
    }
    return false;
  }

  static function resolveSheetEdgeFrame(sheet:Sheet, ref:SheetEdgeReference, mm:Float):{
    midpointMm:Vector,
    wallNormal:Vector,
    edgeOutward:Vector,
    edgeTangent:Vector
  } {
    final wall = sheet.wall(ref.wall);
    final edgeRef = ref.resolve(sheet);
    final segment = wall.outline.loops()[edgeRef.loop][edgeRef.segment];
    final evaluated = sheet.evaluate(sheet.folded());
    final placement = evaluated.wall(ref.wall);
    final segStart = placement.plane.toWorld(Vector(segment.start.x, segment.start.y, 0.0));
    final segEnd = placement.plane.toWorld(Vector(segment.end.x, segment.end.y, 0.0));
    final mid = segStart.add(segEnd).scale(0.5);
    final tangent = placement.direction(Vector(segment.end.x - segment.start.x,
      segment.end.y - segment.start.y, 0.0).normalized()).normalized();
    final outward = placement.direction(Vector(segment.end.y - segment.start.y,
      segment.start.x - segment.end.x, 0.0).normalized()).normalized();
    final normal = placement.direction(Vector.Z()).normalized();
    return {
      midpointMm: mid.scale(mm),
      wallNormal: normal,
      edgeOutward: outward,
      edgeTangent: tangent
    };
  }

  static function pickedSheetEdgeFromCadEdge(part:HxonPartProject, edgeIndex:Int):Result<SheetEdgePickInfo, String> {
    final doc = part.current.partDocument;
    if (doc == null || !isSheetPart(part) || part.sheetFlatView || edgeIndex < 0) {
      return Err("Pick a straight boundary edge on the folded sheet");
    }
    final sheetFeat = SheetHxon.sheetFeature(doc);
    if (sheetFeat == null) return Err("Current part has no sheet-metal output");
    final nodes = part.current.sceneTree();
    final node = nodes.find(n -> n.hasExplicitId && doc.featureByBlockId(n.id) == sheetFeat);
    if (node == null) return Err("Give the sheet output feature a persistent ID first");
    final shape = doc.result();
    if (edgeIndex >= shape.subshapeCount(CadKit.ShapeKind.Edge)) return Err("Picked edge is out of range");
    final edge = shape.subshape(CadKit.ShapeKind.Edge, edgeIndex);
    defer edge.close();
    if (edge.curveKind() != CadKit.CurveKind.Line) return Err("Sheet flange requires a straight sheet edge");
    final eb = edge.bounds();
    final eLo = eb.get_min();
    final eHi = eb.get_max();
    final mid = Vector((eLo.get_x() + eHi.get_x()) * 0.5, (eLo.get_y() + eHi.get_y()) * 0.5,
      (eLo.get_z() + eHi.get_z()) * 0.5);
    final edgeDir = Vector.fromNative(edge.tangentAt(0.5)).normalized();
    final sheet = sheetFeat.sheet();
    final evaluated = sheet.evaluate(sheet.folded());
    final thickness = sheet.thickness();
    final mm = doc.document.metresPerUnit * 1000.0;
    final tol = Math.max(1e-4, thickness * 1e-3);
    var match:Null<SheetEdgeReference> = null;
    for (wall in sheet.walls()) {
      final placement = evaluated.wall(wall.id);
      final loops = wall.outline.loops();
      final depthAxis = placement.direction(Vector.Z()).normalized();
      for (loop in 0...loops.length) {
        for (index in 0...loops[loop].length) {
          final edgeIdentity = wall.outline.identity(loop, index);
          if (isSheetEdgeBent(sheet, wall.id, edgeIdentity)) continue;
          final segment = loops[loop][index];
          if (!segment.isLine()) continue;
          final segLen = segment.length();
          final tangent = placement.direction(Vector(segment.end.x - segment.start.x,
            segment.end.y - segment.start.y, 0.0).normalized()).normalized();
          if (Math.abs(edgeDir.dot(tangent)) < 1.0 - 1e-4) continue;
          final outward = placement.direction(Vector(segment.end.y - segment.start.y,
            segment.start.x - segment.end.x, 0.0).normalized()).normalized();
          final offset = mid.subtract(placement.plane.toWorld(Vector(segment.start.x, segment.start.y, 0.0)));
          final along = offset.dot(tangent);
          final depth = offset.dot(depthAxis);
          if (Math.abs(offset.dot(outward)) <= tol && along >= -tol && along <= segLen + tol
            && depth <= tol && depth >= -thickness - tol) {
            match = SheetEdgeReference(wall.id, wall.outline.identity(loop, index));
            break;
          }
        }
        if (match != null) break;
      }
      if (match != null) break;
    }
    if (match == null) return Err("Picked edge is not a free straight sheet-metal boundary edge");
    final frame = resolveSheetEdgeFrame(sheet, match, mm);
    final defaultRad = Math.max(0.5, (sheet.material.defaultRadius(Math.PI * 0.5) * mm).roundTo(2));
    return Ok({
      sourceId: node.id,
      ref: match,
      midpointMm: frame.midpointMm,
      wallNormal: frame.wallNormal,
      edgeOutward: frame.edgeOutward,
      edgeTangent: frame.edgeTangent,
      defaultRadiusMm: defaultRad
    });
  }

  static function pickedSheetEdgePickInfo(part:HxonPartProject, ?edgeIndex:Int):Result<SheetEdgePickInfo, String> {
    final explicitEdge = edgeIndex ?? part.scene.selectedCadEdgeIndex;
    if (explicitEdge >= 0) return pickedSheetEdgeFromCadEdge(part, explicitEdge);
    final facePick = try pickedSheetEdge(part);
    final doc = part.current.partDocument;
    if (doc == null) return Err("Missing part");
    final sheetFeat = SheetHxon.sheetFeature(doc);
    if (sheetFeat == null) return Err("Missing sheet feature");
    final sheet = sheetFeat.sheet();
    final mm = doc.document.metresPerUnit * 1000.0;
    final frame = resolveSheetEdgeFrame(sheet, facePick.ref, mm);
    final defaultRad = Math.max(0.5, (sheet.material.defaultRadius(Math.PI * 0.5) * mm).roundTo(2));
    return Ok({
      sourceId: facePick.sourceId,
      ref: facePick.ref,
      midpointMm: frame.midpointMm,
      wallNormal: frame.wallNormal,
      edgeOutward: frame.edgeOutward,
      edgeTangent: frame.edgeTangent,
      defaultRadiusMm: defaultRad
    });
  }

  internal static function canBeginSheetFlange(part:HxonPartProject, ?edgeIndex:Int):Bool {
    if (part.editingFeature || part.rolledBack || !isSheetPart(part) || part.sheetFlatView) return false;
    return pickedSheetEdgePickInfo(part, edgeIndex).isOk();
  }

  /** Open a live `SheetFlangeDraft` anchored to the picked sheet edge (or wall-side face). */
  internal static function beginSheetFlange(part:HxonPartProject, ?edgeIndex:Int):Bool {
    final doc = part.current.partDocument;
    if (doc == null || part.editingFeature || part.rolledBack || !isSheetPart(part) || part.sheetFlatView) {
      return false;
    }
    final picked = switch pickedSheetEdgePickInfo(part, edgeIndex) {
      case Ok(v): v;
      case Err(reason):
        part.report(reason);
        return false;
    };
    try {
      final alloc = HxonBlockWriter.nextId(doc, "fl", part.current.sceneTree().map(n -> n.label), "Flange");
      final id = alloc.id;
      final number = alloc.number;
      final original:DocumentHxon = doc;
      final draft = SheetFlangeDraft(part.current, id, {create: (lenMm, angDeg, radMm) -> {
        final block = HxonBlockWriter.block("sheetFlange", 'Flange $number', id)
          .ref("source", picked.sourceId)
          .int("wall", picked.ref.wall)
          .text("edge_id", picked.ref.identity)
          .lengthMm("length", lenMm)
          .angleDeg("angle", angDeg)
          .lengthMm("radius", radMm)
          .build(true);
        return appendOutput(original, id, block);
      },
        sourceId: picked.sourceId,
        wall: picked.ref.wall,
        edgeId: picked.ref.identity,
        edgeMidpointMm: picked.midpointMm,
        wallNormal: picked.wallNormal,
        edgeOutward: picked.edgeOutward,
        edgeTangent: picked.edgeTangent,
        lengthMm: 25.0,
        angleDeg: 90.0,
        radiusMm: picked.defaultRadiusMm,
        flipped: false});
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

  /** Resolve 3D edge frame options for editing an existing `block "sheetFlange"` feature. */
  internal static function flangeDraftFrameOptions(doc:DocumentHxon,
      id:String):Null<SheetFlangeDraft.SheetFlangeDraftOptions> {
    final data = doc.part.sheetFlange.find(f -> f.header.id == id);
    if (data == null) return null;
    final srcFeat = doc.featureByBlockId(data.source) as? SheetFeature;
    if (srcFeat == null) return null;
    try {
      final mm = doc.document.metresPerUnit * 1000.0;
      final frame = resolveSheetEdgeFrame(srcFeat.sheet(), SheetEdgeReference(data.wall, data.edge_id), mm);
      return {
        edgeMidpointMm: frame.midpointMm,
        wallNormal: frame.wallNormal,
        edgeOutward: frame.edgeOutward,
        edgeTangent: frame.edgeTangent
      };
    } catch (_:Exception) {
      return null;
    }
  }
}
