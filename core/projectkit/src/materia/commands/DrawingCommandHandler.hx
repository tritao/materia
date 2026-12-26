package materia.commands;

import drawingkit.Sheet.DrawingRevision;
import drawingkit.Sheet.SheetDetails;
import drawingkit.SheetDxf;
import drawingkit.SheetPdf;
import drawingkit.SheetSvg;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.commands.CommandError;
import materia.commands.DrawingCommandService.ExportDrawingRequest;
import materia.commands.DrawingCommandService.ExportDrawingResult;
import materia.drawing.DrawingProjection;
import materia.drawing.DrawingProjection.ProjectedDrawingView;
import materia.drawing.DrawingSvgExporter;
import materia.drawing.DrawingSvgExporter.DrawingBomRow;
import materia.drawing.DrawingSvgExporter.MechanicalSheetOptions;
import materia.project.SceneArtifact.SceneArtifactPart;
import std.bytes.Bytes;
import std.fs.Files;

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

/** Generic Materia command handler for `cad.export_drawing` (parts and posed/exploded assemblies). */
class DrawingCommandHandler implements DrawingCommandService {
  final provider:DrawingSourceProvider;

  public function new(provider:DrawingSourceProvider) {
    this.provider = provider;
  }

  public function exportDrawing(request:ExportDrawingRequest):Result<ExportDrawingResult, CommandError> {
    final lower = request.path.toLowerCase();
    if (!lower.endsWith(".pdf") && !lower.endsWith(".svg") && !lower.endsWith(".dxf")) {
      return Err(CommandError("invalid_format",
        'Unsupported drawing export path "${request.path}" (expected .pdf, .svg, or .dxf)'));
    }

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
        final merged = mergeAssembly(asm, request.explodeFactor);
        artifact = merged.artifact;
        boundsCenter = merged.center;
        bomRows = merged.bomRows;
      }
    }

    if (artifact == null) {
      return Err(CommandError("no_geometry",
        'No evaluated $reqSource geometry is open to project into a 2D engineering drawing'));
    }

    final specs = DrawingProjection.standardViewSpecs(boundsCenter, true, true, true, true,
      request.includeSection, request.sectionAxis, request.showHiddenLines);
    final views:Array<ProjectedDrawingView> = [];
    for (spec in specs) {
      try {
        views.push(DrawingProjection.project(artifact, metresPerUnit, spec));
      } catch (failure:Exception) {
        return Err(CommandError("projection_failed", failure.message));
      }
    }

    final opts = new MechanicalSheetOptions(
      sheetId: "M101",
      project: title,
      title: title + (sourceKind == "assembly" && request.explodeFactor > 0.01
        ? " · Exploded Assembly Drawing" : " · Engineering Drawing"),
      number: "M101",
      format: request.format,
      portrait: request.portrait,
      scale: request.scale > 0.0 ? request.scale : null,
      details: new SheetDetails("Materia", "", "Issued"),
      revision: new DrawingRevision("A", "Current", "Headless drawing export"),
      bomTitle: "PARTS LIST",
      bomRows: request.showBom ? bomRows : null,
      showDimensions: request.showDimensions
    );

    final built = switch DrawingSvgExporter.toSheetWithScale(views, opts) {
      case Ok(res): res;
      case Err(reason): return Err(CommandError("layout_failed", reason));
    };

    final writeRes:Result<Void, String> = if (lower.endsWith(".pdf")) {
      SheetPdf.write([built.sheet], request.path);
    } else if (lower.endsWith(".svg")) {
      switch SheetSvg.render(built.sheet) {
        case Ok(svg): Files.writeAtomicText(request.path, svg).mapErr(e -> e.describe());
        case Err(reason): Err(reason);
      }
    } else {
      SheetDxf.write(built.sheet, request.path);
    };

    return switch writeRes {
      case Ok():
        Ok(ExportDrawingResult(
          request.path,
          sourceKind,
          request.format,
          built.scale,
          built.sheet.views.length,
          [for (v in built.sheet.views) v.id]
        ));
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
        existing.qty++;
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
