package cadkit.ui;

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
import cadkit.sheetmetal.SheetEdgeReference;
import cadkit.sheetmetal.SheetHxon;
import cadkit.sketch.FaceWorkplane;
import cadkit.sketch.edit.DimensionInput;
import cadkit.ui.HxonDocumentSession.HxonSceneNode;
import std.collections.ReadonlyArray;
import std.document.StructureEdit;
import std.expression.Value;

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
      }, (local.x * mm).roundTo(3), (local.y * mm).roundTo(3));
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
}
