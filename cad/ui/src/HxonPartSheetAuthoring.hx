package materia.cad.ui;

import materia.cad.modeling.Vector;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.HxonBlockWriter;
import materia.cad.sheetmetal.Bend;
import materia.cad.sheetmetal.FlatBend;
import materia.cad.sheetmetal.FlatPattern;
import materia.cad.sheetmetal.Sheet;
import materia.cad.sheetmetal.SheetEdgeReference;
import materia.cad.sheetmetal.SheetEvaluation;
import materia.cad.sheetmetal.SheetFeature;
import materia.cad.sheetmetal.SheetHxon;
import materia.cad.ui.SheetCornerReliefDraft.SheetCornerFrame;
import std.collections.ReadonlyArray;

/** World frame (mm) of one straight wall edge on the folded sheet. */
typedef SheetEdgeFrame = {
  final midpointMm:Vector;
  final wallNormal:Vector;
  final edgeOutward:Vector;
  final edgeTangent:Vector;
}

/** Two flanges bent up from one parent wall, and the corner their bend seams meet in. */
internal typedef SheetCornerPick = {
  final first:SheetEdgeReference;
  final second:SheetEdgeReference;
  final frame:SheetCornerFrame;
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

/** Sheet-metal authoring for `HxonPartProject`: flat-pattern views, edge and corner picks, and live sheet drafts. */
internal class HxonPartSheetAuthoring {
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
    final source = try HxonPartAuthoring.appendOutput(doc, alloc.id, block);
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
    final source = try HxonPartAuthoring.appendOutput(doc, alloc.id, block);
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
    final source = try HxonPartAuthoring.appendOutput(doc, alloc.id, block);
    return part.publishEdit("Add sheet hem", source, null, alloc.id);
  }

  static function isSheetEdgeBent(sheet:Sheet, wallId:Int, edgeIdentity:String):Bool {
    for (b in sheet.bends()) {
      if (b.wallA == wallId && b.edgeA.identity == edgeIdentity) return true;
      if (b.wallB == wallId && b.edgeB.identity == edgeIdentity) return true;
    }
    return false;
  }

  internal static function resolveSheetEdgeFrame(sheet:Sheet, ref:SheetEdgeReference, mm:Float):SheetEdgeFrame {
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
        return HxonPartAuthoring.appendOutput(original, id, block);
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

  static function canEditSheet(part:HxonPartProject):Bool
    return !part.editingFeature && !part.rolledBack && isSheetPart(part) && !part.sheetFlatView;

  static function sheetThicknessMm(doc:DocumentHxon):Float
    return (SheetHxon.sheetFeature(doc)?.sheet()?.thickness() ?? 1.0) * doc.document.metresPerUnit * 1000.0;

  /** Open a live `SheetJogDraft` on the picked free sheet edge (or wall-side face). */
  internal static function beginSheetJog(part:HxonPartProject, ?edgeIndex:Int):Bool {
    final doc = part.current.partDocument;
    if (doc == null || !canEditSheet(part)) return false;
    try {
      final picked = switch pickedSheetEdgePickInfo(part, edgeIndex) {
        case Ok(v): v;
        case Err(reason): throw Exception(reason);
      };
      final alloc = HxonBlockWriter.nextId(doc, "jg", part.current.sceneTree().map(n -> n.label), "Jog");
      final id = alloc.id;
      final thickness = sheetThicknessMm(doc);
      return HxonPartAuthoring.openDraft(part, SheetJogDraft(part.current, id, {create: spec -> {
        final writer = HxonBlockWriter.block("sheetJog", 'Jog ${alloc.number}', id).ref("source", picked.sourceId)
          .int("wall", picked.ref.wall).text("edge_id", picked.ref.identity).lengthMm("offset", spec.offsetMm)
          .lengthMm("height", spec.heightMm).angleDeg("angle", spec.angleDeg).lengthMm("radius", spec.radiusMm);
        if (spec.bendDeductionMm != null) writer.lengthMm("bend_deduction", spec.bendDeductionMm);
        if (spec.flipped) writer.text("side", "B");
        return HxonPartAuthoring.appendOutput(doc, id, writer.build(true));
      },
        frame: picked,
        thicknessMm: thickness,
        offsetMm: Math.max(10.0, Math.ceil(2.0 * picked.defaultRadiusMm + 3.0 * thickness)),
        heightMm: 15.0,
        radiusMm: picked.defaultRadiusMm}));
    } catch (problem:Exception) {
      part.report(problem.message);
      return false;
    }
  }

  /** Open a live `SheetHemDraft` on the picked free sheet edge (or wall-side face). */
  internal static function beginSheetHem(part:HxonPartProject, ?edgeIndex:Int):Bool {
    final doc = part.current.partDocument;
    if (doc == null || !canEditSheet(part)) return false;
    try {
      final picked = switch pickedSheetEdgePickInfo(part, edgeIndex) {
        case Ok(v): v;
        case Err(reason): throw Exception(reason);
      };
      final alloc = HxonBlockWriter.nextId(doc, "hm", part.current.sceneTree().map(n -> n.label), "Hem");
      final id = alloc.id;
      final thickness = sheetThicknessMm(doc);
      return HxonPartAuthoring.openDraft(part, SheetHemDraft(part.current, id, {create: spec -> {
        final writer = HxonBlockWriter.block("sheetHem", 'Hem ${alloc.number}', id).ref("source", picked.sourceId)
          .int("wall", picked.ref.wall).text("edge_id", picked.ref.identity).text("style", spec.style)
          .lengthMm("length", spec.lengthMm);
        if (spec.gapMm != null) writer.lengthMm("gap", spec.gapMm);
        if (spec.flip) writer.bool("flip", true);
        return HxonPartAuthoring.appendOutput(doc, id, writer.build(true));
      },
        frame: picked,
        thicknessMm: thickness,
        lengthMm: Math.max(8.0, (4.0 * thickness).roundTo(1))}));
    } catch (problem:Exception) {
      part.report(problem.message);
      return false;
    }
  }

  /** Every corner between two active flanges of one parent wall whose bend seams meet at a point. */
  static function sheetCorners(sheet:Sheet, mm:Float):Array<SheetCornerPick> {
    final evaluated = sheet.evaluate(sheet.folded());
    final bends = [for (bend in sheet.bends()) if (!sheet.isRipped(bend.id)) bend];
    final found:Array<SheetCornerPick> = [];
    for (i in 0...bends.length) {
      for (j in (i + 1)...bends.length) {
        final a = bends[i];
        final b = bends[j];
        if (a.wallA != b.wallA || a.wallB == b.wallB) continue;
        final pick = sheetCorner(sheet, evaluated, a, b, mm);
        if (pick != null) found.push(pick);
      }
    }
    return found;
  }

  internal static function sheetCorner(sheet:Sheet, evaluated:SheetEvaluation, a:Bend, b:Bend,
      mm:Float):Null<SheetCornerPick> {
    final sa = a.edgeA.span;
    final sb = b.edgeA.span;
    final adx = (sa.end.x - sa.start.x) / sa.length();
    final ady = (sa.end.y - sa.start.y) / sa.length();
    final bdx = (sb.end.x - sb.start.x) / sb.length();
    final bdy = (sb.end.y - sb.start.y) / sb.length();
    final determinant = adx * bdy - ady * bdx;
    if (Math.abs(determinant) < 1e-8) return null;
    final along = ((sb.start.x - sa.start.x) * bdy - (sb.start.y - sa.start.y) * bdx) / determinant;
    final x = sa.start.x + along * adx;
    final y = sa.start.y + along * ady;
    // Seams that only meet well past their ends belong to opposite corners of the wall.
    final reach = 4.0 * (sheet.thickness() + Math.max(a.radius, b.radius));
    function past(px:Float, py:Float):Float return Math.sqrt((px - x) * (px - x) + (py - y) * (py - y));
    if (Math.min(past(sa.start.x, sa.start.y), past(sa.end.x, sa.end.y)) > reach
      || Math.min(past(sb.start.x, sb.start.y), past(sb.end.x, sb.end.y)) > reach) {
      return null;
    }
    final parent = evaluated.wall(a.wallA);
    final corner = parent.plane.toWorld(Vector(x, y, 0.0));
    final first = flangeEndAt(sheet, evaluated, a, corner);
    final second = flangeEndAt(sheet, evaluated, b, corner);
    if (first == null || second == null) return null;
    // An outer edge runs with its material on the left.
    final inward = Vector(-ady - bdy, adx + bdx, 0.0).normalized();
    return {
      first: first,
      second: second,
      frame: {
        cornerMm: corner.scale(mm),
        wallNormal: parent.direction(Vector.Z()).normalized(),
        seam: parent.direction(Vector(adx, ady, 0.0)).normalized(),
        inward: parent.direction(inward).normalized()
      }
    };
  }

  /** The end edge of the flange `bend` carries that comes closest to `corner`. */
  static function flangeEndAt(sheet:Sheet, evaluated:SheetEvaluation, bend:Bend,
      corner:Vector):Null<SheetEdgeReference> {
    final outline = sheet.wall(bend.wallB).outline;
    final plane = evaluated.wall(bend.wallB).plane;
    final loop = outline.loops()[0];
    var best = Math.POSITIVE_INFINITY;
    var identity:Null<String> = null;
    for (index in 0...loop.length) {
      final segment = loop[index];
      final name = outline.identity(0, index);
      if (name == bend.edgeB.identity || !segment.isLine()) continue;
      final start = plane.toWorld(Vector(segment.start.x, segment.start.y, 0.0)).subtract(corner).length();
      final end = plane.toWorld(Vector(segment.end.x, segment.end.y, 0.0)).subtract(corner).length();
      final distance = Math.min(start, end);
      if (distance < best - 1e-9) {
        best = distance;
        identity = name;
      }
    }
    return identity == null ? null : SheetEdgeReference(bend.wallB, identity);
  }

  /** The flange corner nearest the picked edge, or nearest the picked bend face. */
  static function pickedSheetCorner(part:HxonPartProject, ?edgeIndex:Int):Null<SheetCornerPick> {
    final doc = part.current.partDocument;
    if (doc == null || !canEditSheet(part)) return null;
    final feature = SheetHxon.sheetFeature(doc);
    if (feature == null) return null;
    final mm = doc.document.metresPerUnit * 1000.0;
    final sheet = feature.sheet();
    final corners = sheetCorners(sheet, mm);
    if (corners.length == 0) return null;
    final shape = doc.result();
    final explicitEdge = edgeIndex ?? part.scene.selectedCadEdgeIndex;
    final isEdge = explicitEdge >= 0;
    final index = isEdge ? explicitEdge : (part.scene.pickedFaceInfo()?.index ?? -1);
    final kind = isEdge ? CadKit.ShapeKind.Edge : CadKit.ShapeKind.Face;
    if (index < 0 || index >= shape.subshapeCount(kind)) return null;
    final picked = shape.subshape(kind, index);
    defer picked.close();
    if (!isEdge && picked.surfaceKind() != CadKit.SurfaceKind.Cylinder) return null;
    final bounds = picked.bounds();
    final low = Vector.fromNative(bounds.get_min()).scale(mm);
    final high = Vector.fromNative(bounds.get_max()).scale(mm);
    function distance(corner:SheetCornerPick):Float {
      final at = corner.frame.cornerMm;
      function outside(value:Float, min:Float, max:Float):Float
        return Math.max(0.0, Math.max(min - value, value - max));
      return Vector(outside(at.x, low.x, high.x), outside(at.y, low.y, high.y), outside(at.z, low.z, high.z)).length();
    }
    var nearest = corners[0];
    for (corner in corners) {
      if (distance(corner) < distance(nearest) - 1e-9) nearest = corner;
    }
    // Anything farther than the bends' own size belongs to another part of the sheet.
    return distance(nearest) <= 4.0 * sheet.thickness() * mm + 1e-6 ? nearest : null;
  }

  internal static function canBeginSheetCorner(part:HxonPartProject, ?edgeIndex:Int):Bool
    return try pickedSheetCorner(part, edgeIndex) != null catch (_:Exception) false;

  /** Open a live `SheetCornerReliefDraft` at the flange corner nearest the picked edge or bend face. */
  internal static function beginSheetCorner(part:HxonPartProject, ?edgeIndex:Int):Bool {
    final doc = part.current.partDocument;
    if (doc == null || !canEditSheet(part)) return false;
    try {
      final picked = pickedSheetCorner(part, edgeIndex)
        ?? throw Exception("Pick an edge or bend where two flanges of one wall meet");
      final feature = SheetHxon.sheetFeature(doc);
      final node = part.current.sceneTree().find(n -> n.hasExplicitId && doc.featureByBlockId(n.id) == feature)
        ?? throw Exception("Give the sheet output feature a persistent ID first");
      final alloc = HxonBlockWriter.nextId(doc, "cr", part.current.sceneTree().map(n -> n.label), "Corner relief");
      final id = alloc.id;
      final thickness = sheetThicknessMm(doc);
      return HxonPartAuthoring.openDraft(part, SheetCornerReliefDraft(part.current, id, {
        create: spec -> HxonPartAuthoring.appendOutput(doc, id,
          HxonBlockWriter.block("sheetCorner", 'Corner relief ${alloc.number}', id).ref("source", node.id)
          .int("first_wall", picked.first.wall).text("first_edge", picked.first.identity)
          .int("second_wall", picked.second.wall).text("second_edge", picked.second.identity).text("join", "gap")
          .lengthMm("gap", (thickness * 0.5).roundTo(3)).text("relief", spec.relief)
          .lengthMm("relief_size", spec.sizeMm).build(true)),
        frame: picked.frame,
        thicknessMm: thickness,
        sourceId: node.id,
        radiusMm: Math.max(1.0, thickness).roundTo(2)
      }));
    } catch (problem:Exception) {
      part.report(problem.message);
      return false;
    }
  }
}
