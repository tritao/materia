import CliDocumentHandler.CliJson;
import MateriaMcpMain.openProject;
import materia.cad.blueprint.commands.BlueprintAssemblyExport;
import materia.cad.commands.CadCommandService.CadExportRequest;
import materia.cad.commands.CadCommandService.CadHxonInput;
import materia.cad.commands.CadCommandTypes.InspectRequest;
import materia.jobs.CamPostProcessor;
import materia.mcp.server.CliDocumentHandler.CliDocumentArgs;
import materia.mcp.server.CliDocumentHandler.CliHandlerPriority;
import materia.project.commands.DrawingCommandService.ExportDrawingRequest;
import materia.project.commands.DrawingCommandService.ValidateDrawingRequest;
import materia.project.drawing.MechanicalDrawingDocument;
import std.fs.Files;
import std.fs.Path;
import std.json.Json;
import std.json.JsonField;

/** Handles `.part.hxon` parametric CAD & sheet-metal parts. */
class PartCliHandler implements CliDocumentHandler {
  public function new() {}

  public function id():String return "part";

  public function priority():Int return CliHandlerPriority.BUILTIN;

  public function matches(path:String):Bool return path.toLowerCase().endsWith(".part.hxon");

  public function check(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final res = try session.cad.validateHxon(CadHxonInput(args.path, null)).mapErr(e -> e.toString());
    final json = Json.print(CliJson.obj([
      JsonField("kind", Text("part")),
      JsonField("path", Text(args.path)),
      JsonField("valid", Bool(res.valid)),
      JsonField("label", res.summary == null ? Null : Text(res.summary.partLabel)),
      JsonField("features", Integer(res.summary == null ? 0 : res.summary.timeline.length)),
      JsonField("error", res.error == null ? Null : Text(res.error))
    ]));
    return res.valid ? Ok(json) : Err(json);
  }

  public function inspect(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    _ = try session.cad.openHxon(CadHxonInput(args.path, null)).mapErr(e -> e.toString());
    final include = ["summary", "bounds", "sheet_flat"];
    if (args.flags.exists("mass")) include.push("mass");
    if (args.flags.exists("topology")) include.push("topology");
    if (args.flags.exists("fast-preview")) include.push("fast_preview");
    final density = switch Float.parse(args.flags.get("density") ?? "7850") {
      case Ok(v) if (Math.isFinite(v) && v > 0): v;
      default: 7850.0;
    };
    // Measure the part's result, also when it has several bodies.
    final document = session.cad.document;
    final report = try session.cad.inspect(InspectRequest(feature: document?.outputFeatureOrNull()?.id,
      include:, density:, limit: 64)).mapErr(e -> e.toString());
    final summary = report.summary;
    final bounds = report.boundsMm;
    if (summary == null || bounds == null || document == null) return Err('Cannot inspect "${args.path}"');
    final extensions:Array<String> = summary.extensions;
    final unitMm = document.metresPerUnit * 1000.0;
    final sheetInfo = report.sheetFlat;
    final fields:Array<JsonField> = [
      JsonField("kind", Text("part")),
      JsonField("path", Text(args.path)),
      JsonField("label", Text(summary.partLabel)),
      JsonField("lengthUnit", Text(summary.lengthUnit)),
      JsonField("features", Integer(summary.timeline.length)),
      JsonField("params", Integer(summary.params.length)),
      JsonField("isSheetMetal", Bool(sheetInfo != null && sheetInfo.isSheetMetal)),
      JsonField("extensions", List([for (extId in extensions) Text(extId)])),
      JsonField("size", CliJson.obj([
        JsonField("x", Number(bounds.size.x / unitMm)),
        JsonField("y", Number(bounds.size.y / unitMm)),
        JsonField("z", Number(bounds.size.z / unitMm))
      ]))
    ];
    final mass = report.mass;
    if (mass != null) {
      fields.push(JsonField("mass", CliJson.obj([
        JsonField("massKg", Number(mass.massKg ?? 0.0)),
        JsonField("volumeM3", Number(mass.volumeMm3 * 1e-9)),
        JsonField("surfaceAreaM2", Number(mass.surfaceAreaM2 ?? 0.0))
      ])));
    }
    final topology = report.topology;
    if (topology != null) {
      fields.push(JsonField("topology", CliJson.obj([
        JsonField("solids", Integer(topology.solidCount)),
        JsonField("faces", Integer(topology.faceCount)),
        JsonField("edges", Integer(topology.edgeCount)),
        JsonField("vertices", Integer(topology.vertexCount)),
        JsonField("watertight", Bool(topology.watertight))
      ])));
    }
    final preview = report.fastPreview;
    if (preview != null) {
      fields.push(JsonField("fastPreview", CliJson.obj([
        JsonField("lowered", Bool(preview.lowered)),
        JsonField("watertight", Bool(preview.watertight)),
        JsonField("triangles", Integer(preview.triangleCount)),
        JsonField("relativeVolumeError", Number(preview.relativeVolumeError))
      ])));
    }
    return Ok(Json.print(CliJson.obj(fields)));
  }

  public function render(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final outPath = args.flags.get("out") ?? args.flags.get("output");
    if (outPath == null || outPath == "") return Err("render requires --out <preview.png|preview.svg>");
    final fmt = (args.flags.get("format") ?? "").trim().toLowerCase();
    final isPng = fmt == "png" || fmt == "png_views" || fmt == "png-views"
      || (fmt == "" && outPath.toLowerCase().endsWith(".png"));
    _ = try session.cad.openHxon(CadHxonInput(args.path, null)).mapErr(e -> e.toString());
    if (isPng) {
      final opts = try CliJson.parseShadedRenderOptions(args.flags);
      final body = args.flags.get("body");
      final rendered = try session.cad.renderShadedPng(opts, body).mapErr(e -> e.toString());
      try CliJson.writeBytesFile(outPath, rendered.png);
      return Ok(CliJson.renderResult({
        kind: "part",
        path: outPath,
        format: "png",
        width: rendered.width,
        height: rendered.height,
        byteSize: rendered.png.length,
        views: rendered.views,
        triangleCount: rendered.triangleCount,
        bodyCount: rendered.bodyCount,
        extras: body != null ? [JsonField("body", Text(body))] : null
      }));
    }
    final width = Int.parse(args.flags.get("width") ?? "800").unwrapOr(800);
    final height = Int.parse(args.flags.get("height") ?? "600").unwrapOr(600);
    final rendered = try session.cad.renderOrthoViewsSvg(width, height).mapErr(e -> e.toString());
    try CliJson.writeTextFile(outPath, rendered.svg);
    return Ok(CliJson.renderResult({
      kind: "part",
      path: outPath,
      format: "svg",
      width: width,
      height: height,
      byteSize: rendered.svg.byteLength(),
      views: rendered.views,
      extras: [JsonField("edgeCount", Integer(rendered.edgeCount))]
    }));
  }

  public function exportDocument(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final outPath = args.flags.get("out") ?? args.flags.get("output");
    if (outPath == null || outPath == "") return Err("export requires --out <destination>");
    final overwrite = args.flags.exists("overwrite");
    final fmt = (args.flags.get("format") ?? "").trim().toLowerCase();
    final lowerOut = outPath.toLowerCase();
    if (fmt == "flat-dxf" || fmt == "flat-svg") {
      final isSvg = fmt == "flat-svg";
      if (!isSvg && lowerOut.endsWith(".svg")) {
        return Err('Format "flat-dxf" requires a .dxf output path (got "$outPath")');
      }
      if (isSvg && !lowerOut.endsWith(".svg")) {
        return Err('Format "flat-svg" requires a .svg output path (got "$outPath")');
      }
      final parent = Path.of(outPath).parent();
      if (parent != null && parent.toString() != "") {
        try BlueprintAssemblyExport.ensureDirectory(parent.toString());
      }
      final exp = try session.cad.export(CadExportRequest(isSvg ? "flat_svg" : "flat_dxf", outPath, path: args.path,
        overwrite: true)).mapErr(e -> e.toString());
      final text = try Files.readText(exp.outputPath)
        .mapErr(e -> 'Cannot read "${exp.outputPath}": ${e.describe()}');
      return Ok(Json.print(CliJson.obj([
        JsonField("kind", Text("sheet-flat")),
        JsonField("format", Text(fmt)),
        JsonField("extension", Text(isSvg ? "svg" : "dxf")),
        JsonField("path", Text(exp.outputPath)),
        JsonField("output_path", Text(exp.outputPath)),
        JsonField("line_count", Integer(text.split("\n").length)),
        JsonField("estimated_cycle_time_s", Number(0.0)),
        JsonField("preview_head", Text(CamPostProcessor.previewHead(text))),
        JsonField("valid", Bool(true))
      ])));
    }
    _ = try session.cad.openHxon(CadHxonInput(args.path, null)).mapErr(e -> e.toString());
    var solidFormat:Null<String> = null;
    if (lowerOut.endsWith(".step") || lowerOut.endsWith(".stp")) solidFormat = "step";
    if (lowerOut.endsWith(".stl")) solidFormat = "stl";
    if (solidFormat != null) {
      final exp = try session.cad.export(CadExportRequest(solidFormat, outPath,
        overwrite:)).mapErr(e -> e.toString());
      return Ok(Json.print(CliJson.obj([JsonField("path", Text(exp.outputPath))])));
    }
    if (lowerOut.endsWith(".png") || fmt == "png" || fmt == "png_views" || fmt == "png-views") {
      return render(args, session);
    }
    if (args.flags.exists("sheet-flat")) {
      final exp = try session.cad.export(CadExportRequest(lowerOut.endsWith(".svg") ? "flat_svg" : "flat_dxf", outPath,
        path: args.path, overwrite:)).mapErr(e -> e.toString());
      return Ok(Json.print(CliJson.obj([JsonField("path", Text(exp.outputPath))])));
    }
    return CliJson.exportMechanicalDrawing(session, "part", outPath, args.flags);
  }
}

/** Handles `.drawing.hxon` mechanical drawing sheets. */
class DrawingCliHandler implements CliDocumentHandler {
  public function new() {}

  public function id():String return "drawing";

  public function priority():Int return CliHandlerPriority.BUILTIN;

  public function matches(path:String):Bool return path.toLowerCase().endsWith(".drawing.hxon");

  public function check(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final res = try session.drawing.validateDrawing(ValidateDrawingRequest(args.path, null)).mapErr(e -> e.toString());
    final json = Json.print(CliJson.obj([
      JsonField("kind", Text("drawing")),
      JsonField("path", Text(args.path)),
      JsonField("valid", Bool(res.valid)),
      JsonField("sheetNumber", res.sheetNumber == null ? Null : Text(res.sheetNumber)),
      JsonField("format", res.format == null ? Null : Text(res.format)),
      JsonField("source", res.source == null ? Null : Text(res.source)),
      JsonField("views", List([for (v in res.views) Text(v)])),
      JsonField("annotations", Integer(res.annotationCount)),
      JsonField("error", res.error == null ? Null : Text(res.error))
    ]));
    return res.valid ? Ok(json) : Err(json);
  }

  public function inspect(args:CliDocumentArgs, _session:McpSession):Result<String, String> {
    final state = try MechanicalDrawingDocument.parseFile(args.path);
    final views = MechanicalDrawingDocument.enabledViews(state);
    return Ok(Json.print(CliJson.obj([
      JsonField("kind", Text("drawing")),
      JsonField("path", Text(args.path)),
      JsonField("sheetNumber", Text(state.sheetNumber)),
      JsonField("source", state.source == "" ? Null : Text(state.source)),
      JsonField("explode", Number(state.explodeFactor)),
      JsonField("format", Text(state.format)),
      JsonField("portrait", Bool(state.portrait)),
      JsonField("scale", Number(state.scaleFactor)),
      JsonField("views", List([for (v in views) Text(v)])),
      JsonField("drawnBy", Text(state.drawnBy)),
      JsonField("checkedBy", Text(state.checkedBy)),
      JsonField("revision", Text(state.revisionCode)),
      JsonField("annotations", CliJson.obj([
        JsonField("viewportOffsets", Integer(state.viewportOffsets.length)),
        JsonField("balloons", Integer(state.balloons.length)),
        JsonField("gdtFrames", Integer(state.gdtFrames.length)),
        JsonField("dimensions", Integer(state.dimensions.length)),
        JsonField("assocDimensions", Integer(state.assocDimensions.length)),
        JsonField("diameterDims", Integer(state.diameterDims.length)),
        JsonField("detailViews", Integer(state.detailViews.length))
      ]))
    ])));
  }

  public function exportDocument(args:CliDocumentArgs, _session:McpSession):Result<String, String> {
    final outPath = args.flags.get("out");
    if (outPath == null || outPath == "") return Err("export requires --out <destination>");
    final state = try MechanicalDrawingDocument.parseFile(args.path);
    final rawSource = args.flags.get("source")
      ?? (if (state.source != "") CliJson.resolveRelativePath(args.path, state.source) else null);
    if (rawSource == null || rawSource == "") {
      return Err('export "${args.path}" needs a geometry source: add `source = "..."` in the .drawing.hxon or pass --source <part.part.hxon|scene.mtrg>');
    }
    final lowerSrc = rawSource.toLowerCase();
    final isScene = lowerSrc.endsWith(".mtrg");
    final isPart = lowerSrc.endsWith(".part.hxon");
    final openedProj = isScene ? try openProject(rawSource) : null;
    final drawSession = McpSession(openedProj?.document);
    defer drawSession.dispose();
    if (isPart) {
      _ = try drawSession.cad.openHxon(CadHxonInput(rawSource, null)).mapErr(e -> e.toString());
    } else if (!isScene) {
      return Err('Unsupported drawing geometry source "$rawSource" (expected .part.hxon or .mtrg)');
    }
    final explodeOverride = switch Float.parse(args.flags.get("explode") ?? "0") {
      case Ok(v) if (Math.isFinite(v) && v > 0.0 && v <= 1.0): v;
      default: 0.0;
    };
    final res = try drawSession.drawing.exportDrawing(ExportDrawingRequest(outPath,
      isScene ? "assembly" : "part", state.format, state.portrait, state.includeSection, state.sectionAxis,
      state.showHiddenLines, state.showDimensions, state.showBom, explodeOverride, state.scaleFactor,
      args.path, null)).mapErr(e -> e.toString());
    return Ok(Json.print(CliJson.obj([
      JsonField("path", Text(res.path)),
      JsonField("drawing", Text(args.path)),
      JsonField("sourceKind", Text(res.sourceKind)),
      JsonField("format", Text(res.format)),
      JsonField("viewCount", Integer(res.viewCount))
    ])));
  }
}
