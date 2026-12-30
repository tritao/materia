import CliDocumentHandler.CliDocumentArgs;
import CliDocumentHandler.CliHandlerPriority;
import CliDocumentHandler.CliJson;
import materia.component.commands.BlueprintCommandHandler;
import materia.component.commands.BlueprintCommandService.BlueprintCheckRequest;
import materia.component.commands.BlueprintCommandService.BlueprintExportRequest;
import materia.component.commands.BlueprintCommandService.BlueprintInspectRequest;
import std.json.Json;
import std.json.JsonField;

/** Handles ADR-006 blueprint `.assembly.hxon` files. */
class BlueprintAssemblyCliHandler implements CliDocumentHandler {
  public function new() {}

  public function id():String return "blueprint-assembly";

  public function documentKind():String return "assembly";

  public function priority():Int return CliHandlerPriority.BUILTIN_SPECIFIC;

  public function matches(path:String):Bool
    return path.toLowerCase().endsWith(".assembly.hxon");

  public function check(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final paramList = args.params.length > 0 ? try BlueprintCommandHandler.parseCliParams(args.params) : null;
    var sweepSamples:Null<Int> = null;
    final rawSweep = args.flags.get("sweep-samples");
    if (rawSweep != null) {
      switch Int.parse(rawSweep) {
        case Ok(n) if (n >= 1): sweepSamples = n;
        default: return Err('Invalid --sweep-samples "$rawSweep" (expected positive integer)');
      }
    }
    var floorZ:Null<Float> = null;
    final rawFloor = args.flags.get("floor-z");
    if (rawFloor != null) {
      switch Float.parse(rawFloor) {
        case Ok(v) if (Math.isFinite(v)): floorZ = v;
        default: return Err('Invalid --floor-z "$rawFloor" (expected finite number in mm)');
      }
    }
    final res = try session.blueprint.check(BlueprintCheckRequest(args.path, null, null, paramList,
      sweepSamples, floorZ)).mapErr(e -> e.toString());
    final out = args.flags.exists("human")
      ? BlueprintCommandHandler.formatCheckHuman(res)
      : Json.encode(res);
    return res.valid ? Ok(out) : Err(out);
  }

  public function inspect(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final paramList = args.params.length > 0 ? try BlueprintCommandHandler.parseCliParams(args.params) : null;
    final res = try session.blueprint.inspect(BlueprintInspectRequest(args.path, null, null, paramList,
      ["summary", "poses", "mates", "mass", "bom", "clashes", "joints"]))
      .mapErr(e -> e.toString());
    final out = args.flags.exists("human") ? BlueprintCommandHandler.formatInspectHuman(res) : Json.encode(res);
    final summary = res.summary;
    return summary != null && summary.diagnostics.length == 0 && summary.unresolvedCount == 0 ? Ok(out) : Err(out);
  }

  public function render(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final outPath = args.flags.get("out") ?? args.flags.get("output");
    if (outPath == null || outPath == "") return Err("render requires --out <preview.png>");
    final opts = try CliJson.parseShadedRenderOptions(args.flags);
    final paramList = args.params.length > 0 ? try BlueprintCommandHandler.parseCliParams(args.params) : null;
    final rawSweepFrames = args.flags.get("sweep-frames");
    if (rawSweepFrames != null && rawSweepFrames.trim() != "") {
      final sweepFrames = switch Int.parse(rawSweepFrames) {
        case Ok(n) if (n >= 2 && n <= 8): n;
        default: return Err('Invalid --sweep-frames "$rawSweepFrames" (expected integer 2..8)');
      };
      final filmstrip = try session.blueprint.renderSweepFilmstrip(args.path, outPath, sweepFrames, {
        width: opts.width,
        height: opts.height,
        views: opts.views,
        azimuthDeg: opts.azimuthDeg,
        elevationDeg: opts.elevationDeg,
        showEdges: opts.showEdges,
        showAxes: opts.showAxes,
        background: opts.background,
        backend: opts.backend,
        perspective: opts.perspective,
        showGrid: opts.showGrid
      }, paramList, args.flags.get("variant")).mapErr(e -> e.toString());
      return Ok(CliJson.renderResult({
        kind: "assembly",
        path: filmstrip.outputPath,
        format: "png",
        width: filmstrip.width,
        height: filmstrip.height,
        byteSize: filmstrip.byteSize,
        views: filmstrip.views,
        triangleCount: filmstrip.triangleCount,
        bodyCount: filmstrip.bodyCount,
        extras: [
          JsonField("assembly", Text(filmstrip.assembly)),
          JsonField("occurrenceCount", Integer(filmstrip.occurrenceCount)),
          JsonField("sweepFrames", Integer(filmstrip.frameCount)),
          JsonField("jointCount", Integer(filmstrip.jointCount)),
          JsonField("clashCount", Integer(filmstrip.clashCount))
        ]
      }));
    }
    final expOpts = try CliJson.parseExplodeOptions(args.flags);
    final res = try session.blueprint.export(BlueprintExportRequest("render_png", outPath, args.path,
      variant: args.flags.get("variant"), params: paramList, width: opts.width, height: opts.height,
      views: opts.views, azimuthDeg: opts.azimuthDeg, elevationDeg: opts.elevationDeg,
      sectionAxis: opts.sectionAxis, sectionOffsetMm: opts.sectionOffsetMm, showEdges: opts.showEdges,
      showAxes: opts.showAxes, showLabels: opts.showLabels, background: opts.background,
      backend: opts.backend, perspective: opts.perspective, showGrid: opts.showGrid,
      explode: expOpts.explode, explodeMode: expOpts.explodeMode))
      .mapErr(e -> e.toString());
    final viewList = if (opts.azimuthDeg != null || opts.elevationDeg != null) {
      ['AZ ${Math.round(opts.azimuthDeg ?? -45.0)} EL ${Math.round(opts.elevationDeg ?? 35.264)}'];
    } else {
      [for (v in (opts.views ?? ["front", "top", "right", "iso"])) v.toUpperCase()];
    };
    return Ok(CliJson.renderResult({
      kind: "assembly",
      path: res.outputPath,
      format: "png",
      width: opts.width ?? 960,
      height: opts.height ?? 720,
      byteSize: res.byteSize,
      views: viewList,
      triangleCount: res.triangleCount,
      bodyCount: res.bodyCount,
      extras: [
        JsonField("assembly", Text(res.assembly)),
        JsonField("occurrenceCount", Integer(res.occurrenceCount))
      ]
    }));
  }

  public function exportDocument(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final outPath = args.flags.get("out") ?? args.flags.get("output");
    final fmt = try BlueprintCommandHandler.resolveExportFormat(args.flags.get("format"), outPath);
    final paramList = args.params.length > 0 ? try BlueprintCommandHandler.parseCliParams(args.params) : null;
    final opts = fmt == "render_png" ? try CliJson.parseShadedRenderOptions(args.flags) : null;
    final expOpts = try CliJson.parseExplodeOptions(args.flags);
    var deflection:Null<Float> = null;
    final rawDefl = args.flags.get("deflection");
    if (rawDefl != null) {
      switch Float.parse(rawDefl) {
        case Ok(v) if (Math.isFinite(v) && v > 0.0): deflection = v;
        default: return Err('Invalid --deflection "$rawDefl" (expected positive number in mm)');
      }
    }
    final destination = outPath ?? try session.blueprint.defaultExportPath(args.path, fmt, paramList)
      .mapErr(e -> e.toString());
    final res = try session.blueprint.export(BlueprintExportRequest(fmt, destination, args.path,
      variant: args.flags.get("variant"), params: paramList, linearDeflection: deflection,
      width: opts?.width, height: opts?.height, views: opts?.views, azimuthDeg: opts?.azimuthDeg,
      elevationDeg: opts?.elevationDeg, sectionAxis: opts?.sectionAxis,
      sectionOffsetMm: opts?.sectionOffsetMm, showEdges: opts?.showEdges, showAxes: opts?.showAxes,
      showLabels: opts?.showLabels, background: opts?.background, backend: opts?.backend,
      perspective: opts?.perspective, showGrid: opts?.showGrid, explode: expOpts.explode,
      explodeMode: expOpts.explodeMode))
      .mapErr(e -> e.toString());
    return Ok(Json.encode(res));
  }
}
