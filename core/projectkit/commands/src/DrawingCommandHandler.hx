package projectkit.commands;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact.SceneArtifactPart;
import projectkit.commands.DrawingCommandService.DrawingValidationResult;
import projectkit.commands.DrawingCommandService.ExportDrawingRequest;
import projectkit.commands.DrawingCommandService.ExportDrawingResult;
import projectkit.commands.DrawingCommandService.ValidateDrawingRequest;
import projectkit.drawing.DrawingProjection;
import projectkit.drawing.DrawingProjection.ProjectedDrawingView;
import projectkit.drawing.DrawingSvgExporter;
import projectkit.drawing.DrawingSvgExporter.DrawingBomRow;
import projectkit.drawing.MechanicalDrawingDocument;
import projectkit.drawing.MechanicalDrawingDocument.MechanicalDrawingState;
import std.bytes.Bytes;

/** Prepared single-part geometry payload for generic `DrawingCommandHandler`. */
typedef DrawingPartInput = {
  final id:String;
  final title:String;
  final material:String;
  final metresPerUnit:Float;
  final boundsCenter:Array<Float>;
  final artifact:SceneArtifactPart;
}

/** Prepared multi-part assembly payload for generic `DrawingCommandHandler`. */
typedef DrawingAssemblyInput = {
  final title:String;
  final metresPerUnit:Float;
  final items:Array<{
    final part:SceneArtifactPart;
    final frame:AssemblyFrame;
    final componentId:String;
    final label:String;
  }>;
}

/**
 * Host-supplied geometry source bridge for `DrawingCommandHandler`.
 * Keeps `projectkit` free of `cadkit` dependencies while letting MCP, CLI, and app reuse one command handler.
 */
interface DrawingSourceProvider {
  public function resolvePart():Null<DrawingPartInput>;
  public function resolveAssembly():Null<DrawingAssemblyInput>;
}

/** Generic Materia command handler for `cad.validate_drawing` and `cad.export_drawing`. */
class DrawingCommandHandler implements DrawingCommandService {
  final provider:DrawingSourceProvider;

  public function new(provider:DrawingSourceProvider) {
    this.provider = provider;
  }

  public function validateDrawing(request:ValidateDrawingRequest):Result<DrawingValidationResult, CommandError> {
    if (request.path != null && request.source != null) {
      return Err(CommandError("invalid_input", 'Provide either "path" or "source", not both'));
    }
    if (request.path == null && request.source == null) {
      return Err(CommandError("invalid_input", 'Provide either "path" or "source"'));
    }
    final parsed = request.path != null
      ? MechanicalDrawingDocument.parseFile(request.path)
      : MechanicalDrawingDocument.parseHxon(request.source ?? "");
    return switch parsed {
      case Ok(state):
        Ok(DrawingValidationResult(true, state.sheetNumber, state.format,
          state.source == "" ? null : state.source,
          MechanicalDrawingDocument.enabledViews(state),
          MechanicalDrawingDocument.annotationCount(state),
          null));
      case Err(reason):
        Ok(DrawingValidationResult(false, null, null, null, [], 0, reason));
    };
  }

  public function exportDrawing(request:ExportDrawingRequest):Result<ExportDrawingResult, CommandError> {
    final lower = request.path.toLowerCase();
    if (!lower.endsWith(".pdf") && !lower.endsWith(".svg") && !lower.endsWith(".dxf")) {
      return Err(CommandError("invalid_format",
        'Unsupported drawing export path "${request.path}" (expected .pdf, .svg, or .dxf)'));
    }
    if (request.drawingPath != null && request.drawingSource != null) {
      return Err(CommandError("invalid_input", 'Provide either "drawingPath" or "drawingSource", not both'));
    }

    final sheetState:MechanicalDrawingState = if (request.drawingPath != null) {
      switch MechanicalDrawingDocument.parseFile(request.drawingPath) {
        case Ok(s): s;
        case Err(reason): return Err(CommandError("invalid_drawing", reason));
      }
    } else if (request.drawingSource != null) {
      switch MechanicalDrawingDocument.parseHxon(request.drawingSource) {
        case Ok(s): s;
        case Err(reason): return Err(CommandError("invalid_drawing", reason));
      }
    } else {
      {
        sheetNumber: "M101",
        source: "",
        explodeFactor: request.explodeFactor,
        format: request.format,
        portrait: request.portrait,
        scaleFactor: Math.max(0.0, request.scale),
        sectionAxis: request.sectionAxis,
        includeFront: true,
        includeTop: true,
        includeRight: true,
        includeIso: true,
        includeSection: request.includeSection,
        showHiddenLines: request.showHiddenLines,
        showDimensions: request.showDimensions,
        showBom: request.showBom,
        showBalloons: false,
        drawnBy: "Materia",
        checkedBy: "",
        revisionCode: "A",
        viewportOffsets: [],
        balloons: [],
        gdtFrames: [],
        dimensions: [],
        assocDimensions: [],
        diameterDims: [],
        detailViews: []
      };
    };

    final effectiveExplode = request.explodeFactor > 1e-6 ? request.explodeFactor : sheetState.explodeFactor;
    final reqSource = request.source.toLowerCase();
    var sourceKind = "part";
    var artifact:Null<SceneArtifactPart> = null;
    var metresPerUnit = 0.001;
    var boundsCenter = [0.0, 0.0, 0.0];
    var title = "Part";
    var bomRows:Array<DrawingBomRow> = [];

    final partInput = reqSource == "assembly" ? null : provider.resolvePart();
    if (partInput != null) {
      sourceKind = "part";
      artifact = partInput.artifact;
      metresPerUnit = partInput.metresPerUnit;
      boundsCenter = partInput.boundsCenter;
      title = partInput.title;
      bomRows = [new DrawingBomRow("1", partInput.id, partInput.title, "1", partInput.material)];
    } else if (reqSource != "part") {
      final asm = provider.resolveAssembly();
      if (asm != null && asm.items.length > 0) {
        sourceKind = "assembly";
        metresPerUnit = asm.metresPerUnit;
        title = asm.title;
        final merged = mergeAssembly(asm, effectiveExplode);
        artifact = merged.artifact;
        boundsCenter = merged.center;
        bomRows = merged.bomRows;
      }
    }

    if (artifact == null) {
      return Err(CommandError("no_geometry",
        'No evaluated $reqSource geometry is open to project into a 2D engineering drawing'));
    }

    final specs = DrawingProjection.standardViewSpecs(boundsCenter, sheetState.includeFront, sheetState.includeTop,
      sheetState.includeRight, sheetState.includeIso, sheetState.includeSection, sheetState.sectionAxis,
      sheetState.showHiddenLines);
    final views:Array<ProjectedDrawingView> = [];
    for (spec in specs) {
      try {
        views.push(DrawingProjection.project(artifact, metresPerUnit, spec));
      } catch (failure:Exception) {
        return Err(CommandError("projection_failed", failure.message));
      }
    }

    final suffix = sourceKind == "assembly" && effectiveExplode > 0.01
      ? " · Exploded Assembly Drawing" : " · Engineering Drawing";
    final composed = switch MechanicalDrawingDocument.composeSheet(sheetState, views, boundsCenter, title, bomRows,
      suffix, "Headless drawing export") {
        case Ok(res): res;
        case Err(reason): return Err(CommandError("layout_failed", reason));
      };

    return switch DrawingSvgExporter.writeFile(composed.sheet, request.path) {
      case Ok():
        Ok(ExportDrawingResult(request.path,
          sourceKind,
          sheetState.format,
          composed.scale,
          composed.sheet.views.length,
          [for (v in composed.sheet.views) v.id]));
      case Err(reason):
        Err(CommandError("export_failed", reason));
    };
  }

  /** Merge posed assembly `SceneArtifactPart` streams (with optional radial `explodeFactor`) and build BOM rows. */
  static function mergeAssembly(asm:DrawingAssemblyInput, explodeFactor:Float):{
    artifact:SceneArtifactPart,
    center:Array<Float>,
    bomRows:Array<DrawingBomRow>
  } {
    final items = asm.items;
    final n = items.length;
    var cx = 0.0, cy = 0.0, cz = 0.0;
    var minOx = Math.POSITIVE_INFINITY, minOy = Math.POSITIVE_INFINITY, minOz = Math.POSITIVE_INFINITY;
    var maxOx = Math.NEGATIVE_INFINITY, maxOy = Math.NEGATIVE_INFINITY, maxOz = Math.NEGATIVE_INFINITY;
    for (item in items) {
      final f = item.frame;
      cx += f.x;
      cy += f.y;
      cz += f.z;
      minOx = Math.min(minOx, f.x);
      minOy = Math.min(minOy, f.y);
      minOz = Math.min(minOz, f.z);
      maxOx = Math.max(maxOx, f.x);
      maxOy = Math.max(maxOy, f.y);
      maxOz = Math.max(maxOz, f.z);
    }
    cx /= n;
    cy /= n;
    cz /= n;
    final span = Math.max(40.0, Math.sqrt((maxOx - minOx) * (maxOx - minOx)
      + (maxOy - minOy) * (maxOy - minOy) + (maxOz - minOz) * (maxOz - minOz)));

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

    var minX = Math.POSITIVE_INFINITY, minY = Math.POSITIVE_INFINITY, minZ = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY, maxY = Math.NEGATIVE_INFINITY, maxZ = Math.NEGATIVE_INFINITY;
    var vCursor = 0;
    var iCursor = 0;
    var eCursor = 0;
    final counts = new Map<String, {partId:String, desc:String, qty:Int, mat:String}>();
    final order:Array<String> = [];

    for (idx in 0...n) {
      final item = items[idx];
      var frame = item.frame;
      if (explodeFactor > 1e-6 && n > 1) {
        var dx = frame.x - cx, dy = frame.y - cy, dz = frame.z - cz;
        final d = Math.sqrt(dx * dx + dy * dy + dz * dz);
        if (d < 1e-4) {
          dx = 0.0;
          dy = 0.0;
          dz = (idx - (n - 1) * 0.5) * (span * 0.35);
        } else {
          final push = (d * 0.65 + span * 0.15) / d;
          dx *= push;
          dy *= push;
          dz *= push;
        }
        frame = AssemblyFrames.withTranslation(frame,
          frame.x + dx * explodeFactor,
          frame.y + dy * explodeFactor,
          frame.z + dz * explodeFactor);
      }

      final part = item.part;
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
    for (i in 0...order.length) {
      final row = counts.get(order[i]);
      if (row != null) bomRows.push(new DrawingBomRow('${i + 1}', row.partId, row.desc, '${row.qty}', row.mat));
    }
    final mergedArtifact:SceneArtifactPart = {
      id: asm.title,
      name: asm.title,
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
      center: [(minX + maxX) * 0.5, (minY + maxY) * 0.5, (minZ + maxZ) * 0.5],
      bomRows: bomRows
    };
  }
}
