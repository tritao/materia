import cadkit.Shape;
import cadkit.commands.CadCommandHandler;
import cadkit.commands.CadCommandService.CadCommandError;
import cadkit.threads.Threads;
import drawingkit.Sheet.DrawingRevision;
import drawingkit.Sheet.SheetDetails;
import drawingkit.SheetDxf;
import drawingkit.SheetPdf;
import drawingkit.SheetSvg;
import materia.drawing.DrawingProjection;
import materia.drawing.DrawingProjection.DrawingSectionSpec;
import materia.drawing.DrawingProjection.DrawingViewSpec;
import materia.drawing.DrawingProjection.ProjectedDrawingView;
import materia.drawing.DrawingSvgExporter;
import materia.drawing.DrawingSvgExporter.DrawingBomRow;
import materia.drawing.DrawingSvgExporter.MechanicalSheetOptions;
import materia.project.SceneArtifact.SceneArtifactPart;
import std.fs.Files;
import std.rpc.ServiceDispatch;

/** Parameters for `cad.export_drawing` (full HLR/section/ISO-thread/BOM 2D engineering drawing). */
@:wire struct ExportDrawingRequest {
  /** Destination file path ending in `.pdf`, `.svg`, or `.dxf`. */
  @:minLength(1) public final path:String;
  /** ISO paper format (`A4`, `A3`, `A2`, `A1`, `A0`). Defaults to `A3`. */
  public final format:String = "A3";
  /** Portrait orientation when true; landscape (default) when false. */
  public final portrait:Bool = false;
  /** Include Front/Top/Right/Isometric views; optionally include `section` for Section A-A. */
  public final includeSection:Bool = false;
  /** Section plane axis when `includeSection` is true: 0 = X, 1 = Y (default), 2 = Z. */
  public final sectionAxis:Int = 1;
  /** Show dashed hidden edges (default true). */
  public final showHiddenLines:Bool = true;
  /** Show overall view dimensions (default true). */
  public final showDimensions:Bool = true;
  /** Include PARTS LIST BOM table (default true). */
  public final showBom:Bool = true;
  /** Optional explicit model-to-paper scale factor (<= 0 for automatic best fit). */
  public final scale:Float = 0.0;
}

/** Result returned by `cad.export_drawing`. */
@:wire struct ExportDrawingResult {
  public final path:String;
  public final format:String;
  public final scale:Float;
  public final viewCount:Int;
  public final views:Array<String>;
}

/** Headless 2D mechanical engineering drawing export service over the open CAD part. */
interface DrawingCommandService {
  /**
   * Project the open CAD part into orthographic / isometric / section views with hidden-line
   * removal, ISO 6410-1 thread callouts, title block, and BOM table, and export to `.pdf`, `.svg`, or `.dxf`.
   */
  @:name("cad.export_drawing")
  public function exportDrawing(request:ExportDrawingRequest):Result<ExportDrawingResult, CadCommandError>;
}

function drawingCommands(handler:DrawingCommandService):Array<ServiceMethodInfo>
  return ServiceDispatch.of<DrawingCommandService>(handler);

class DrawingCommandHandler implements DrawingCommandService {
  final cad:CadCommandHandler;

  public function new(cad:CadCommandHandler) {
    this.cad = cad;
  }

  public function exportDrawing(request:ExportDrawingRequest):Result<ExportDrawingResult, CadCommandError> {
    final doc = cad.document;
    if (doc == null || doc.isClosed()) {
      return Err(CadCommandError("no_document", "No CAD document is open"));
    }
    final hxon = cad.hxonDocument;
    final shape:Null<Shape> = hxon != null ? hxon.result() : doc.outputFeatureOrNull()?.currentShape();
    if (shape == null) {
      return Err(CadCommandError("no_output", "The open CAD document has no evaluated output shape"));
    }

    final lower = request.path.toLowerCase();
    if (!lower.endsWith(".pdf") && !lower.endsWith(".svg") && !lower.endsWith(".dxf")) {
      return Err(CadCommandError("invalid_format",
        'Unsupported drawing export path "${request.path}" (expected .pdf, .svg, or .dxf)'));
    }

    final bounds = shape.bounds();
    final lo = bounds.get_min(), hi = bounds.get_max();
    final center = [
      (lo.get_x() + hi.get_x()) * 0.5,
      (lo.get_y() + hi.get_y()) * 0.5,
      (lo.get_z() + hi.get_z()) * 0.5
    ];
    final label = hxon != null && hxon.part.header.labels.length > 0
      ? hxon.part.header.labels[0]
      : (hxon?.part?.header?.id ?? "Part");
    final id = hxon?.part?.header?.id ?? label;
    final mesh = shape.tessellate(0.08, 0.4);
    final threads = Threads.renderData(shape);
    final artifact:SceneArtifactPart = {
      id: id,
      name: label,
      red: 0.55,
      green: 0.62,
      blue: 0.70,
      vertexCount: mesh.vertexCount,
      indexCount: mesh.indexCount,
      vertices: mesh.vertices,
      normals: mesh.normals,
      indices: mesh.indices,
      edgeSegments: mesh.edgeSegments,
      edgeIds: mesh.edgeIds,
      faceRanges: [],
      threads: threads.length > 0 ? threads : null
    };

    final inv3 = 1.0 / Math.sqrt(3.0);
    final inv6 = 1.0 / Math.sqrt(6.0);
    final specs:Array<DrawingViewSpec> = [
      {id: "Front", direction: [0.0, -1.0, 0.0], up: [0.0, 0.0, 1.0], showHiddenLines: request.showHiddenLines},
      {id: "Top", direction: [0.0, 0.0, 1.0], up: [0.0, 1.0, 0.0], showHiddenLines: request.showHiddenLines},
      {id: "Right", direction: [1.0, 0.0, 0.0], up: [0.0, 0.0, 1.0], showHiddenLines: request.showHiddenLines},
      {id: "Isometric", direction: [inv3, -inv3, inv3], up: [-inv6, inv6, 2.0 * inv6], showHiddenLines: false}
    ];
    if (request.includeSection) {
      final axis = request.sectionAxis < 0 ? 0 : (request.sectionAxis > 2 ? 2 : request.sectionAxis);
      final normal = axis == 0 ? [1.0, 0.0, 0.0] : (axis == 1 ? [0.0, -1.0, 0.0] : [0.0, 0.0, 1.0]);
      final up = axis == 2 ? [0.0, 1.0, 0.0] : [0.0, 0.0, 1.0];
      specs.push({
        id: "Section A-A",
        direction: normal,
        up: up,
        showHiddenLines: false,
        section: new DrawingSectionSpec(center, normal, false)
      });
    }

    final views:Array<ProjectedDrawingView> = [];
    for (spec in specs) {
      try {
        views.push(DrawingProjection.project(artifact, doc.metresPerUnit, spec));
      } catch (failure:Exception) {
        return Err(CadCommandError("projection_failed", failure.message));
      }
    }

    final sheetMat = hxon?.sheetFeature()?.sheet()?.material?.id ?? "";
    final opts = new MechanicalSheetOptions(
      sheetId: "M101",
      project: label,
      title: label + " · Engineering Drawing",
      number: "M101",
      format: request.format,
      portrait: request.portrait,
      scale: request.scale > 0.0 ? request.scale : null,
      details: new SheetDetails("Materia", "", "Issued"),
      revision: new DrawingRevision("A", "Current", "MCP headless drawing export"),
      bomTitle: "PARTS LIST",
      bomRows: request.showBom ? [new DrawingBomRow("1", id, label, "1", sheetMat)] : null,
      showDimensions: request.showDimensions
    );

    final built = switch DrawingSvgExporter.toSheetWithScale(views, opts) {
      case Ok(res): res;
      case Err(reason): return Err(CadCommandError("layout_failed", reason));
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
          request.format,
          built.scale,
          built.sheet.views.length,
          [for (v in built.sheet.views) v.id]
        ));
      case Err(reason):
        Err(CadCommandError("export_failed", reason));
    };
  }
}
