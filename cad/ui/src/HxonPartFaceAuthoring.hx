package materia.cad.ui;

import materia.cad.ElementNames;
import materia.cad.Shape;
import materia.cad.modeling.Vector;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.HxonBlockWriter;
import materia.cad.parametric.HxonEdgePicks;
import materia.cad.sheetmetal.Bend;
import materia.cad.sheetmetal.Sheet;
import materia.cad.sheetmetal.SheetEdgeReference;
import materia.cad.sheetmetal.SheetFeature;

/** Direct modeling for `HxonPartProject`: edge sets, face edits, and reopening authored steps as live drafts. */
internal class HxonPartFaceAuthoring {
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
        return HxonPartAuthoring.appendOutput(original, id, block);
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

  /** Open a live push/pull of the picked planar face. It starts at rest, so it previews from the first drag or typed distance. */
  internal static function beginPushPull(part:HxonPartProject):Bool {
    if (!part.flatFacePicked) return false;
    return openResting(part, PartPushPullDraft.open(part.current, part.scene.pickedFaceInfo()?.index ?? -1));
  }

  /** Open a live offset of the picked planar face's outer boundary, starting at rest. */
  internal static function beginFaceOffset(part:HxonPartProject):Bool {
    if (!part.flatFacePicked) return false;
    return openResting(part, PartFaceOffsetDraft.open(part.current, part.scene.pickedFaceInfo()?.index ?? -1));
  }

  /** Open live lettering on the picked planar face, previewed at its default depth. */
  internal static function beginEmbossText(part:HxonPartProject):Bool {
    if (!part.flatFacePicked || !HxonPartAuthoring.canModelSolid(part)) return false;
    return switch PartEmbossDraft.open(part.current, part.scene.pickedFaceInfo()?.index ?? -1) {
      case Ok(input): HxonPartAuthoring.openDraft(part, input);
      case Err(reason):
        part.report(reason);
        false;
    };
  }

  static function openResting<T:PartFeatureDraft.PartFeatureInput>(part:HxonPartProject,
      opened:Result<T, String>):Bool {
    switch opened {
      case Ok(input):
        _ = part.focusStep(-1);
        HxonPartDraftSupport.holdFailure(part);
        part.setFeatureDraft(PartFeatureDraft(input));
        return true;
      case Err(reason):
        part.report(reason);
        return false;
    }
  }

  /** Add the block that `write` builds on the output solid and publish it, as one undoable edit. */
  static function publishFaceEdit(part:HxonPartProject, edit:{kind:String, label:String, prefix:String},
      write:(HxonBlockWriter, Shape) -> Void):Bool {
    final doc = part.current.partDocument;
    if (doc == null || !part.solidFacePicked) return false;
    try {
      final nodes = part.current.sceneTree();
      final output = doc.document.outputFeature();
      final node = nodes.find(n -> n.hasExplicitId && doc.featureByBlockId(n.id) == output);
      if (node == null) throw Exception("Give the supporting solid a persistent ID first");
      final alloc = HxonBlockWriter.nextId(doc, edit.prefix, nodes.map(n -> n.label), edit.label);
      final block = HxonBlockWriter.block(edit.kind, '${edit.label} ${alloc.number}', alloc.id).ref("source", node.id);
      write(block, doc.result());
      final source = switch HxonPartAuthoring.appendOutput(doc, alloc.id, block.build()) {
        case Ok(value): value;
        case Err(reason): throw Exception(reason);
      };
      return switch part.publishEdit("Add " + edit.label.toLowerCase(), source, null, alloc.id) {
        case Ok(changed): changed;
        case Err(reason):
          part.report(reason);
          false;
      };
    } catch (problem:Exception) {
      part.report(problem.message);
      return false;
    }
  }

  /** A face of `shape` by its persistent name, which survives later edits, or else by index. */
  static function deleteFields(block:HxonBlockWriter, shape:Shape, index:Int):Void {
    final name = shape.elementName(CadKit.ShapeKind.Face, index);
    if (ElementNames.isStrong(name)) block.listStrings("faces", [name]);
    else block.rawFields('face_indices = [$index]');
  }

  internal static function deleteFace(part:HxonPartProject):Bool {
    final index = part.scene.pickedFaceInfo()?.index ?? -1;
    return publishFaceEdit(part, {kind: "delete_face", label: "Delete face", prefix: "df"},
      (block, shape) -> deleteFields(block, shape, index));
  }

  internal static function fullRoundFillet(part:HxonPartProject):Bool {
    if (!part.fullRoundPicked) return false;
    final index = part.scene.pickedFaceInfo()?.index ?? -1;
    final sides = fullRoundSides(part, index);
    if (sides == null) return false;
    return publishFaceEdit(part, {kind: "fillet", label: "Full round", prefix: "fr"}, (block, shape) -> {
      final center = shape.elementName(CadKit.ShapeKind.Face, index);
      if (!ElementNames.isStrong(center)) throw Exception("The face has no lasting name to round");
      block.text("mode", "full_round").text("center_face", center);
      final names = sides.map(side -> shape.elementName(CadKit.ShapeKind.Face, side));
      // Without both names the kernel finds the sides itself.
      if (!names.exists(name -> !ElementNames.isStrong(name))) block.listStrings("side_faces", names);
    });
  }

  /**
   * The narrowest pair of parallel faces that meet the flat face `index` on opposite edges and face away from each
   * other, or null when it has none.
   */
  internal static function fullRoundSides(part:HxonPartProject, index:Int):Null<Array<Int>> {
    final doc = part.current.partDocument;
    if (doc == null) return null;
    final shape = doc.result();
    final center = shape.subshape(CadKit.ShapeKind.Face, index);
    defer center.close();
    final up = Vector.fromNative(center.faceNormal()).normalized();
    final edges = [for (i in 0...center.subshapeCount(CadKit.ShapeKind.Edge))
      center.subshape(CadKit.ShapeKind.Edge, i)];
    defer for (edge in edges) edge.close();
    function meets(face:Shape):Bool {
      for (i in 0...face.subshapeCount(CadKit.ShapeKind.Edge)) {
        final edge = face.subshape(CadKit.ShapeKind.Edge, i);
        defer edge.close();
        if (edges.exists(own -> own.sameAs(edge))) return true;
      }
      return false;
    }
    final sides:Array<{index:Int, normal:Vector, center:Vector}> = [];
    for (i in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      if (i == index) continue;
      final face = shape.subshape(CadKit.ShapeKind.Face, i);
      defer face.close();
      if (face.surfaceKind() != CadKit.SurfaceKind.Plane) continue;
      final normal = Vector.fromNative(face.faceNormal()).normalized();
      if (Math.abs(normal.dot(up)) > 1e-6 || !meets(face)) continue;
      sides.push({index: i, normal: normal, center: Vector.fromNative(face.center())});
    }
    var found:Null<Array<Int>> = null;
    var narrowest = Math.POSITIVE_INFINITY;
    for (i => first in sides) {
      for (second in sides.slice(i + 1)) {
        final width = first.center.subtract(second.center).dot(first.normal);
        if (first.normal.dot(second.normal) < -1.0 + 1e-6 && width > 1e-9 && width < narrowest) {
          narrowest = width;
          found = [first.index, second.index];
        }
      }
    }
    return found;
  }

  internal static function beginStretchFace(part:HxonPartProject):Bool {
    if (!part.flatFacePicked) return false;
    return openResting(part, PartBrepEditDraft.stretch(part.current, part.scene.pickedFaceInfo()?.index ?? -1));
  }

  internal static function beginVariableFillet(part:HxonPartProject, edgeIndex:Int):Bool {
    final doc = part.current.partDocument;
    if (doc == null || edgeIndex < 0 || !HxonPartAuthoring.canModelSolid(part)) return false;
    try {
      final output = doc.document.outputFeature();
      final nodes = part.current.sceneTree();
      final node = nodes.find(n -> n.hasExplicitId && doc.featureByBlockId(n.id) == output);
      if (node == null) throw Exception("Give the supporting solid a persistent ID first");
      final picks = HxonEdgePicks(doc, node.id, []);
      picks.select([edgeIndex]);
      final fields = picks.source();
      final sourceId = node.id;
      final alloc = HxonBlockWriter.nextId(doc, "fr", nodes.map(n -> n.label), "Variable fillet");
      return HxonPartAuthoring.openDraft(part, PartBrepEditDraft.variableFillet(doc, alloc,
        block -> block.ref("source", sourceId).rawFields(fields)));
    } catch (problem:Exception) {
      part.report(problem.message);
      return false;
    }
  }

  /** Reopen the authored `rib`, `sheetJog`, `sheetHem` or `sheetCorner` block `id` as its live draft. */
  internal static function reopenDraft(session:HxonDocumentSession, kind:String,
      id:String):Null<PartFeatureDraft.PartFeatureInput> {
    final doc = session.partDocument ?? throw Exception("Missing part");
    final mm = doc.document.metresPerUnit * 1000.0;
    function sheetOf(source:String):Sheet {
      final feature = doc.featureByBlockId(source) as? SheetFeature
        ?? throw Exception("The sheet feature this step edits is missing");
      return feature.sheet();
    }
    return switch kind {
      case "mirror": PartMirrorDraft(session, id);
      case "offset_face": PartBrepEditDraft.reopen(session, kind, id);
      case "fillet" if (doc.blockById(id)?.field("radius_start") != null):
        PartBrepEditDraft.reopen(session, kind, id);
      case "rib": PartRibDraft(session, id);
      case "sheetJog":
        final data = doc.part.sheetJog.find(item -> item.header.id == id)
          ?? throw Exception("Assign a persistent ID to the sheet jog first");
        final sheet = sheetOf(data.source);
        SheetJogDraft(session, id, {
          frame: HxonPartSheetAuthoring.resolveSheetEdgeFrame(sheet, SheetEdgeReference(data.wall, data.edge_id), mm),
          thicknessMm: sheet.thickness() * mm,
          radiusMm: sheet.material.defaultRadius(data.angle.value) * mm
        });
      case "sheetHem":
        final data = doc.part.sheetHem.find(item -> item.header.id == id)
          ?? throw Exception("Assign a persistent ID to the sheet hem first");
        final sheet = sheetOf(data.source);
        SheetHemDraft(session, id, {
          frame: HxonPartSheetAuthoring.resolveSheetEdgeFrame(sheet, SheetEdgeReference(data.wall, data.edge_id), mm),
          thicknessMm: sheet.thickness() * mm
        });
      case "sheetCorner":
        final data = doc.part.sheetCorner.find(item -> item.header.id == id)
          ?? throw Exception("Assign a persistent ID to the sheet corner first");
        final sheet = sheetOf(data.source);
        function incoming(wall:Int):Bend
          return sheet.bends().find(bend -> bend.wallB == wall) ?? throw Exception("The corner's flange is missing");
        final corner = HxonPartSheetAuthoring.sheetCorner(sheet, sheet.evaluate(sheet.folded()),
          incoming(data.first_wall),
          incoming(data.second_wall), mm) ?? throw Exception("The corner's bend seams do not meet");
        SheetCornerReliefDraft(session, id, {
          frame: corner.frame,
          thicknessMm: sheet.thickness() * mm,
          sourceId: data.source
        });
      default: null;
    };
  }
}
