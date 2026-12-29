package materia.project.commands;

import haxeon.mcp.CommandError;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.HxonInput;
import materia.project.SceneArtifact.SceneArtifactPart;
import materia.project.commands.DrawingCommandService.DrawingValidationResult;
import materia.project.commands.DrawingCommandService.ExportDrawingRequest;
import materia.project.commands.DrawingCommandService.ExportDrawingResult;
import materia.project.commands.DrawingCommandService.ValidateDrawingRequest;
import materia.project.drawing.AssemblyDrawingMerge;
import materia.project.drawing.AssemblyDrawingMerge.AssemblyOccurrenceAnchor;
import materia.project.drawing.AssemblyExplodePlanner.AssemblyExplodeOptions;
import materia.project.drawing.AssemblyExplodePlanner.ExplosionTrailSegment;
import materia.project.drawing.DrawingProjection;
import materia.project.drawing.DrawingProjection.DrawingAnalyticalCircle;
import materia.project.drawing.DrawingProjection.ProjectedDrawingView;
import materia.project.drawing.DrawingSvgExporter;
import materia.project.drawing.DrawingSvgExporter.DrawingBomRow;
import materia.project.drawing.HoleCalloutExtractor.DrawingFeatureMetadata;
import materia.project.drawing.MechanicalDrawingDocument;
import materia.project.drawing.MechanicalDrawingDocument.MechanicalDrawingState;
import std.fs.Files;
import std.fs.Path;

/** Prepared single-part geometry payload for generic `DrawingCommandHandler`. */
typedef DrawingPartInput = {
  final id:String;
  final title:String;
  final material:String;
  final metresPerUnit:Float;
  final boundsCenter:Array<Float>;
  final artifact:SceneArtifactPart;
  final ?analyticalCircles:Array<DrawingAnalyticalCircle>;
  final ?features:DrawingFeatureMetadata;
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
 * Keeps `materia-project` free of `materia-cad` dependencies while letting MCP, CLI, and app reuse one command handler.
 */
interface DrawingSourceProvider {
  public function resolvePart():Null<DrawingPartInput>;
  public function resolveAssembly():Null<DrawingAssemblyInput>;
}

/** Generic Materia command handler for `cad.validate_drawing` and `cad.export_drawing`. */
class DrawingCommandHandler implements DrawingCommandService {

  public function new(final provider:DrawingSourceProvider) {}

  public function validateDrawing(request:ValidateDrawingRequest):Result<DrawingValidationResult, CommandError> {
    final choice = try HxonInput.choose(request.path, request.source)
      .mapErr(error -> CommandError("invalid_input", HxonInput.describeError(error)));
    final parsed = switch choice {
      case FromPath(path): MechanicalDrawingDocument.parseFile(path);
      case FromSource(source): MechanicalDrawingDocument.parseHxon(source);
    };
    return switch parsed {
      case Ok(state):
        final views = MechanicalDrawingDocument.enabledViews(state);
        final annotations = MechanicalDrawingDocument.annotationCount(state);
        var sourceErr:Null<String> = null;
        if (state.source != "") {
          if (choice is FromPath(drawingPath)) {
            final target = Path.of(state.source);
            final resolved = if (target.isAbsolute()) {
              state.source;
            } else {
              final parent = Path.of(drawingPath).parent();
              parent == null ? state.source : parent.join(state.source).toString();
            };
            if (!Files.metadata(resolved).isOk()) {
              sourceErr = 'Referenced drawing source not found: "$resolved"';
            }
          }
        }
        Ok(DrawingValidationResult(sourceErr == null, state.sheetNumber, state.format,
          state.source == "" ? null : state.source,
          views,
          annotations,
          sourceErr));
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
        showCenterlines: request.showCenterlines,
        showCallouts: request.showCallouts,
        showBom: request.showBom,
        showBalloons: request.autoBalloons,
        drawnBy: "Materia",
        checkedBy: "",
        revisionCode: "A",
        viewportOffsets: [],
        balloons: [],
        gdtFrames: [],
        surfaceFinishes: [],
        datums: [],
        dimensions: [],
        assocDimensions: [],
        diameterDims: [],
        sectionViews: [],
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
    var analyticalCircles:Null<Array<DrawingAnalyticalCircle>> = null;
    var features:Null<DrawingFeatureMetadata> = null;

    final partInput = reqSource == "assembly" ? null : provider.resolvePart();
    var occurrenceAnchors:Array<AssemblyOccurrenceAnchor> = [];
    var explosionTrails:Array<ExplosionTrailSegment> = [];
    if (partInput != null) {
      sourceKind = "part";
      artifact = partInput.artifact;
      metresPerUnit = partInput.metresPerUnit;
      boundsCenter = partInput.boundsCenter;
      title = partInput.title;
      bomRows = [DrawingBomRow("1", partInput.id, partInput.title, "1", partInput.material)];
      analyticalCircles = partInput.analyticalCircles;
      features = partInput.features;
    } else if (reqSource != "part") {
      final asm = provider.resolveAssembly();
      if (asm != null && asm.items.length > 0) {
        sourceKind = "assembly";
        metresPerUnit = asm.metresPerUnit;
        title = asm.title;
        final baseExplode = MechanicalDrawingDocument.explodeOptions(sheetState, null,
          metresPerUnit > 0 ? 0.001 / metresPerUnit : 1.0);
        final explodeOpts = request.explodeFactor > 1e-6
          ? AssemblyExplodeOptions(baseExplode.mode, effectiveExplode, baseExplode.steps, baseExplode.mates,
          baseExplode.unitsPerMm) : baseExplode;
        final merged = AssemblyDrawingMerge.mergeSceneParts(asm.title, asm.items, effectiveExplode, explodeOpts);
        artifact = merged.artifact;
        boundsCenter = merged.center;
        bomRows = merged.bomRows;
        occurrenceAnchors = merged.occurrenceAnchors;
        explosionTrails = merged.explosionTrails;
      }
    }

    if (artifact == null) {
      return Err(CommandError("no_geometry",
        'No evaluated $reqSource geometry is open to project into a 2D engineering drawing'));
    }

    final specs = MechanicalDrawingDocument.viewSpecs(sheetState, boundsCenter, metresPerUnit);
    final views:Array<ProjectedDrawingView> = [];
    for (spec in specs) {
      try {
        views.push(DrawingProjection.project(artifact, metresPerUnit, spec, analyticalCircles, features));
      } catch (failure:Exception) {
        return Err(CommandError("projection_failed", failure.message));
      }
    }
    if (occurrenceAnchors.length > 0) {
      AssemblyDrawingMerge.attachComponentAnchors(views, specs, metresPerUnit, occurrenceAnchors);
    }
    if (explosionTrails.length > 0) {
      AssemblyDrawingMerge.attachExplosionTrails(views, specs, metresPerUnit, explosionTrails);
    }

    final isExploded = sourceKind == "assembly" && (effectiveExplode > 0.01 || explosionTrails.length > 0);
    final suffix = isExploded ? " · Exploded Assembly Drawing" : " · Engineering Drawing";
    final composed = switch MechanicalDrawingDocument.composeSheetWithFallback(sheetState, views, boundsCenter, title,
      bomRows, suffix, "Headless drawing export") {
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
}
