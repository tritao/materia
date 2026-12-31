package materia.project.drawing;

import materia.drawing.Sheet;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact.SceneArtifactPart;
import materia.project.drawing.AssemblyExplodePlanner;
import materia.project.drawing.AssemblyExplodePlanner.AssemblyExplodeOptions;
import materia.project.drawing.AssemblyExplodePlanner.ExplodeSubject;
import materia.project.drawing.AssemblyExplodePlanner.ExplosionTrailSegment;
import materia.project.drawing.DrawingProjection.DrawingAnalyticalCircle;
import materia.project.drawing.DrawingProjection.DrawingComponentAnchor;
import materia.project.drawing.DrawingProjection.DrawingViewSpec;
import materia.project.drawing.DrawingProjection.ProjectedDrawingView;
import materia.project.drawing.DrawingProjection.ProjectedTrailLine;
import materia.project.drawing.DrawingSvgExporter.DrawingBomRow;
import materia.project.drawing.DrawingSvgExporter.MechanicalSheetOptions;
import materia.project.drawing.HoleCalloutExtractor.DrawingFeatureMetadata;
import std.bytes.Bytes;

/** One posed component part fed into `AssemblyDrawingMerge.mergeSceneParts`. */
typedef MergeAssemblyItem = {
  final part:SceneArtifactPart;
  final frame:AssemblyFrame;
  final componentId:String;
  final label:String;
}

/** World-space anchor point representing one distinct BOM component item in an assembly drawing. */
struct AssemblyOccurrenceAnchor {
  public final item:String;
  public final componentId:String;
  public final worldX:Float;
  public final worldY:Float;
  public final worldZ:Float;
}

/** Merged world-space assembly geometry, bounding center, and aggregated BOM rows. */
typedef MergedAssemblyDrawing = {
  final artifact:SceneArtifactPart;
  final center:Array<Float>;
  final bomRows:Array<DrawingBomRow>;
  final occurrenceAnchors:Array<AssemblyOccurrenceAnchor>;
  /** World-space paths of exploded parts; empty when assembled. */
  final explosionTrails:Array<ExplosionTrailSegment>;
}

/** Optional project metadata, sheet number, analytical circles, and feature metadata for `AssemblyDrawingMerge.composeAutoSheet`. */
typedef AutoSheetOptions = {
  ?project:String,
  ?sheetNumber:String,
  ?analyticalCircles:Array<DrawingAnalyticalCircle>,
  ?features:DrawingFeatureMetadata,
  ?explosionTrails:Array<ExplosionTrailSegment>,
  ?occurrenceAnchors:Array<AssemblyOccurrenceAnchor>,
  /** Balloon the views' occurrence anchors; defaults to true when `occurrenceAnchors` are given. */
  ?autoBalloons:Bool
}

/** Auto-fitted standard engineering drawing sheet composed by `AssemblyDrawingMerge.composeAutoSheet`. */
typedef AutoComposedDrawingSheet = {
  final sheet:Sheet;
  final scale:Float;
  final bomLineCount:Int;
  final viewCount:Int;
}

/**
 * Shared Layer-2 assembly drawing helpers:
 * - merges posed `SceneArtifactPart` streams (optionally exploded by `AssemblyExplodePlanner`) and BOM counts;
 * - projects standard multi-view engineering drawings (`Front`, `Top`, `Right`, `Isometric`) with
 *   canonical A3 -> ortho-only A3 -> A2 auto-fit sheet composition.
 *
 * Shared across `materia.project.commands.DrawingCommandHandler`, `materia.cad.blueprint.commands.BlueprintCommandHandler`,
 * and `app.blueprint.BlueprintAssemblyExporter` so app, CLI, and MCP drawings stay identical.
 */
class AssemblyDrawingMerge {
  /**
   * Merge posed assembly `SceneArtifactPart` streams and build BOM rows. `explode` selects a step or mate-axis
   * explosion; without it a positive `explodeFactor` explodes radially. `occurrenceIds`, parallel to `items`, names
   * the parts for explode steps and mate hints; without it they go by component ID.
   */
  public static function mergeSceneParts(title:String, items:Array<MergeAssemblyItem>,
      explodeFactor:Float = 0.0, ?explode:AssemblyExplodeOptions,
      ?occurrenceIds:Array<String>):MergedAssemblyDrawing {
    final n = items.length;
    final subjects = explodeSubjects(items, occurrenceIds);
    final planned = AssemblyExplodePlanner.plan(subjects, explode ?? AssemblyExplodeOptions(factor: explodeFactor));

    var totalVerts = 0;
    var totalIndices = 0;
    var totalEdgeBytes = 0;
    for (item in items) {
      totalVerts += item.part.vertexCount;
      totalIndices += item.part.indexCount;
      final edges = item.part.edgeSegments;
      if (edges != null) totalEdgeBytes += edges.length;
    }

    final verts = Bytes.alloc(totalVerts * 24);
    final norms = Bytes.alloc(totalVerts * 24);
    final idxs = Bytes.alloc(totalIndices * 4);
    final edges = Bytes.alloc(totalEdgeBytes);
    final edgeIds = Bytes.alloc((totalEdgeBytes / 48).toInt() * 4);

    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var minZ = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    var maxZ = Math.NEGATIVE_INFINITY;
    var vCursor = 0;
    var iCursor = 0;
    var eCursor = 0;
    final counts = Map<String, {partId:String, desc:String, qty:Int, mat:String}>();
    final firstWorldCenter = Map<String, {x:Float, y:Float, z:Float}>();
    final order:Array<String> = [];

    for (idx in 0...n) {
      final item = items[idx];
      final frame = planned.frames[idx];

      final part = item.part;
      var pMinX = Math.POSITIVE_INFINITY;
      var pMinY = Math.POSITIVE_INFINITY;
      var pMinZ = Math.POSITIVE_INFINITY;
      var pMaxX = Math.NEGATIVE_INFINITY;
      var pMaxY = Math.NEGATIVE_INFINITY;
      var pMaxZ = Math.NEGATIVE_INFINITY;
      for (v in 0...part.vertexCount) {
        final px = part.vertices.getDouble(v * 24);
        final py = part.vertices.getDouble(v * 24 + 8);
        final pz = part.vertices.getDouble(v * 24 + 16);
        final w = AssemblyFrames.transformPoint(frame, px, py, pz);
        verts.setDouble((vCursor + v) * 24, w.x);
        verts.setDouble((vCursor + v) * 24 + 8, w.y);
        verts.setDouble((vCursor + v) * 24 + 16, w.z);
        minX = Math.min(minX, w.x);
        minY = Math.min(minY, w.y);
        minZ = Math.min(minZ, w.z);
        maxX = Math.max(maxX, w.x);
        maxY = Math.max(maxY, w.y);
        maxZ = Math.max(maxZ, w.z);
        pMinX = Math.min(pMinX, w.x);
        pMinY = Math.min(pMinY, w.y);
        pMinZ = Math.min(pMinZ, w.z);
        pMaxX = Math.max(pMaxX, w.x);
        pMaxY = Math.max(pMaxY, w.y);
        pMaxZ = Math.max(pMaxZ, w.z);
      }
      if (!firstWorldCenter.exists(item.componentId) && part.vertexCount > 0) {
        firstWorldCenter.set(item.componentId, {
          x: (pMinX + pMaxX) * 0.5,
          y: (pMinY + pMaxY) * 0.5,
          z: (pMinZ + pMaxZ) * 0.5
        });
      }
      for (k in 0...part.indexCount) {
        idxs.setInt32((iCursor + k) * 4, part.indices.getInt32(k * 4) + vCursor);
      }
      final segs = part.edgeSegments;
      if (segs != null) {
        final segCount = (segs.length / 48).toInt();
        for (s in 0...segCount) {
          final base = s * 48;
          final a = AssemblyFrames.transformPoint(frame,
            segs.getDouble(base), segs.getDouble(base + 8), segs.getDouble(base + 16));
          final b = AssemblyFrames.transformPoint(frame,
            segs.getDouble(base + 24), segs.getDouble(base + 32), segs.getDouble(base + 40));
          edges.setDouble(eCursor, a.x);
          edges.setDouble(eCursor + 8, a.y);
          edges.setDouble(eCursor + 16, a.z);
          edges.setDouble(eCursor + 24, b.x);
          edges.setDouble(eCursor + 32, b.y);
          edges.setDouble(eCursor + 40, b.z);
          eCursor += 48;
        }
      }
      vCursor += part.vertexCount;
      iCursor += part.indexCount;

      final existing = counts.get(item.componentId);
      if (existing == null) {
        counts.set(item.componentId, {
          partId: item.componentId,
          desc: item.label,
          qty: 1,
          mat: part.materialId ?? ""
        });
        order.push(item.componentId);
      } else {
        counts.set(item.componentId,
          {partId: existing.partId, desc: existing.desc, qty: existing.qty + 1, mat: existing.mat});
      }
    }

    final bomRows:Array<DrawingBomRow> = [];
    final occurrenceAnchors:Array<AssemblyOccurrenceAnchor> = [];
    for (i in 0...order.length) {
      final compId = order[i];
      final row = counts.get(compId);
      final itemNum = '${i + 1}';
      if (row != null) bomRows.push(DrawingBomRow(itemNum, row.partId, row.desc, '${row.qty}', row.mat));
      final anchor = firstWorldCenter.get(compId);
      if (anchor != null) {
        occurrenceAnchors.push(AssemblyOccurrenceAnchor(itemNum, compId, anchor.x, anchor.y, anchor.z));
      }
    }
    final mergedArtifact:SceneArtifactPart = {
      id: title,
      name: title,
      red: 0.55,
      green: 0.62,
      blue: 0.70,
      vertexCount: totalVerts,
      indexCount: totalIndices,
      vertices: verts,
      normals: norms,
      indices: idxs,
      edgeSegments: edges,
      edgeIds: edgeIds,
      faceRanges: []
    };
    return {
      artifact: mergedArtifact,
      center: n == 0 ? [0.0, 0.0, 0.0] : [(minX + maxX) * 0.5, (minY + maxY) * 0.5, (minZ + maxZ) * 0.5],
      bomRows: bomRows,
      occurrenceAnchors: occurrenceAnchors,
      explosionTrails: planned.trails
    };
  }

  /** The planner's view of merge items: item numbers follow BOM order, anchors are world bounding-box centres. */
  public static function explodeSubjects(items:Array<MergeAssemblyItem>,
      ?occurrenceIds:Array<String>):Array<ExplodeSubject> {
    final numbers = Map<String, String>();
    var next = 1;
    final out:Array<ExplodeSubject> = [];
    for (index in 0...items.length) {
      final item = items[index];
      var number = numbers.get(item.componentId);
      if (number == null) {
        number = '${next++}';
        numbers.set(item.componentId, number);
      }
      out.push(explodeSubject(occurrenceIds == null ? item.componentId : occurrenceIds[index], item.componentId, number,
        item.frame,
        item.part.vertices, item.part.vertexCount));
    }
    return out;
  }

  /** One planner subject from a part's local vertex stream (24-byte XYZ doubles) posed by `frame`. */
  public static function explodeSubject(occurrenceId:String, componentId:String, itemNumber:String,
      frame:AssemblyFrame, vertices:Bytes, vertexCount:Int):ExplodeSubject {
    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var minZ = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    var maxZ = Math.NEGATIVE_INFINITY;
    for (v in 0...vertexCount) {
      final w = AssemblyFrames.transformPoint(frame, vertices.getDouble(v * 24), vertices.getDouble(v * 24 + 8),
        vertices.getDouble(v * 24 + 16));
      minX = Math.min(minX, w.x);
      minY = Math.min(minY, w.y);
      minZ = Math.min(minZ, w.z);
      maxX = Math.max(maxX, w.x);
      maxY = Math.max(maxY, w.y);
      maxZ = Math.max(maxZ, w.z);
    }
    if (vertexCount <= 0) {
      minX = frame.x;
      maxX = frame.x;
      minY = frame.y;
      maxY = frame.y;
      minZ = frame.z;
      maxZ = frame.z;
    }
    return ExplodeSubject(occurrenceId, componentId, itemNumber, frame, (minX + maxX) * 0.5, (minY + maxY) * 0.5,
      (minZ + maxZ) * 0.5, minX, minY, minZ, maxX, maxY, maxZ);
  }

  /**
   * Project explosion trails through the same view cameras as the linework. Section views carry none, and a trail
   * seen end-on is dropped.
   */
  public static function attachExplosionTrails(views:Array<ProjectedDrawingView>, specs:Array<DrawingViewSpec>,
      metresPerUnit:Float, trails:Array<ExplosionTrailSegment>):Void {
    if (trails.length == 0) return;
    final specById = Map<String, DrawingViewSpec>();
    for (spec in specs) specById.set(spec.id, spec);
    for (index in 0...views.length) {
      final view = views[index];
      final spec = specById.get(view.viewId);
      if (spec == null || spec.section != null) continue;
      final projected:Array<ProjectedTrailLine> = [];
      for (t in trails) {
        final a = DrawingProjection.projectWorldPoint(spec, metresPerUnit, t.fromX, t.fromY, t.fromZ);
        final b = DrawingProjection.projectWorldPoint(spec, metresPerUnit, t.toX, t.toY, t.toZ);
        if (Math.abs(a.x - b.x) < 1e-6 && Math.abs(a.y - b.y) < 1e-6) continue;
        projected.push(ProjectedTrailLine(a.x, a.y, b.x, b.y, t.occurrenceId, t.itemNumber));
      }
      views[index] = DrawingProjection.withAssembly(view, view.componentAnchors, projected);
    }
  }

  /** Project world-space assembly occurrence anchors onto each projected view for accurate BOM balloons. */
  public static function attachComponentAnchors(views:Array<ProjectedDrawingView>, specs:Array<DrawingViewSpec>,
      metresPerUnit:Float, anchors:Array<AssemblyOccurrenceAnchor>):Void {
    if (anchors.length == 0) return;
    final specById = Map<String, DrawingViewSpec>();
    for (spec in specs) specById.set(spec.id, spec);
    for (index in 0...views.length) {
      final view = views[index];
      final spec = specById.get(view.viewId);
      if (spec == null) continue;
      final projected:Array<DrawingComponentAnchor> = [];
      for (a in anchors) {
        final pt = DrawingProjection.projectWorldPoint(spec, metresPerUnit, a.worldX, a.worldY, a.worldZ);
        projected.push(DrawingComponentAnchor(a.componentId, pt.x, pt.y));
      }
      views[index] = DrawingProjection.withAssembly(view, projected, view.explosionTrails);
    }
  }

  /**
   * Project a part or merged assembly into standard views (`Front`, `Top`, `Right`, `Isometric`)
   * and compose a best-fit `materia.drawing.Sheet` (trying A3 -> ortho-only A3 -> A2 automatically).
   */
  public static function composeAutoSheet(part:SceneArtifactPart, metresPerUnit:Float, boundsCenter:Array<Float>,
      title:String, bomRows:Array<DrawingBomRow>, ?options:AutoSheetOptions):Result<AutoComposedDrawingSheet, String> {
    final project = options?.project;
    final sheetNumber = options?.sheetNumber;
    final analyticalCircles = options?.analyticalCircles;
    final features = options?.features;
    final specs = DrawingProjection.standardViewSpecs(boundsCenter, {
      includeFront: true,
      includeTop: true,
      includeRight: true,
      includeIso: true,
      includeSection: false,
      sectionAxis: 1,
      showHiddenLines: true
    });
    final orthoViews:Array<ProjectedDrawingView> = [];
    final allViews:Array<ProjectedDrawingView> = [];
    var firstError:Null<String> = null;
    for (spec in specs) {
      try {
        final projected = DrawingProjection.project(part, metresPerUnit, spec, analyticalCircles, features);
        allViews.push(projected);
        if (spec.id != "Isometric") orthoViews.push(projected);
      } catch (error:Exception) {
        if (spec.id != "Isometric" && firstError == null) firstError = error.message;
      }
    }
    if (allViews.length == 0) {
      return Err('Drawing HLR projection failed: ${firstError ?? "no projected views"}');
    }

    final trails = options?.explosionTrails;
    if (trails != null) attachExplosionTrails(allViews, specs, metresPerUnit, trails);
    final anchors = options?.occurrenceAnchors;
    if (anchors != null) attachComponentAnchors(allViews, specs, metresPerUnit, anchors);
    final balloons = anchors != null && anchors.length > 0 && bomRows.length > 0 && (options?.autoBalloons ?? true);

    final attempts:Array<{views:Array<ProjectedDrawingView>, format:String}> = [{views: allViews, format: "A3"}];
    if (orthoViews.length > 0 && orthoViews.length < allViews.length) {
      attempts.push({views: orthoViews, format: "A3"});
    }
    attempts.push({views: allViews, format: "A2"});

    final sheetId = sheetNumber ?? "M101";
    final projectName = project ?? "Materia";
    var lastErr = "Drawing sheet layout failed";
    for (attempt in attempts) {
      final opts = MechanicalSheetOptions(sheetId:,
        project: projectName,
        title:,
        number: sheetId,
        format: attempt.format,
        portrait: false,
        bomTitle: "PARTS LIST",
        bomRows: bomRows.length > 0 ? bomRows : null,
        showDimensions: true,
        balloonViewId: balloons ? DrawingSvgExporter.balloonViewId([for (v in attempt.views) v.viewId]) : null);
      switch DrawingSvgExporter.toSheetWithScale(attempt.views, opts) {
        case Ok(res):
          if (balloons) {
            final missing = DrawingSvgExporter.appendPerimeterBalloons(res.sheet, attempt.views, bomRows);
            if (missing > 0) {
              lastErr = 'no room for $missing BOM balloon(s)';
              continue;
            }
          }
          return Ok({
            sheet: res.sheet,
            scale: res.scale,
            bomLineCount: bomRows.length,
            viewCount: attempt.views.length
          });
        case Err(reason):
          lastErr = reason;
      }
    }
    return Err('Drawing sheet composition failed: $lastErr');
  }

  /** Format a BOM quantity as an integer string when whole, else up to 4 decimals. */
  public static function formatQuantity(qty:Float):String {
    final rounded = Math.round(qty);
    if (Math.abs(qty - rounded) <= 1e-6) return '$rounded';
    return '${qty.roundTo(4)}';
  }

  /** Truncate a BOM description cleanly to at most `maxChars` Unicode codepoints with `"..."`. */
  public static function truncateText(raw:String, maxChars:Int):String {
    final trimmed = raw.trim();
    if (trimmed.codePointCount() <= maxChars) return trimmed;
    final keep = maxChars > 3 ? maxChars - 3 : maxChars;
    var count = 0;
    for (idx in trimmed.indices()) {
      if (count == keep) return trimmed.slice(trimmed.startIndex(), idx).trim() + "...";
      count++;
    }
    return trimmed;
  }
}
