import MateriaMcpMain.openProject;
import archkit.commands.ArchCommandService.ListRoomsRequest;
import archkit.commands.ArchCommandService.PlanInput;
import archkit.commands.ArchCommandService.ValidatePlanRequest;
import cadkit.commands.CadCommandService.CadFastPreviewRequest;
import cadkit.commands.CadCommandService.CadHxonInput;
import cadkit.commands.CadCommandService.CadMassRequest;
import cadkit.commands.CadCommandService.CadShapeRequest;
import cadkit.commands.CadCommandService.CadTopologyRequest;
import cadkit.commands.CadCommandService.ExportStepRequest;
import cadkit.commands.CadCommandService.ExportStlRequest;
import cadkit.commands.CadCommandService.RenderViewsRequest;
import cadkit.sheetmetal.SheetCommandService.ExportSheetFlatRequest;
import componentkit.commands.BlueprintCommandHandler;
import componentkit.commands.BlueprintCommandService.BlueprintCheckRequest;
import componentkit.commands.BlueprintCommandService.BlueprintExportRequest;
import componentkit.commands.BlueprintCommandService.BlueprintInspectRequest;
import deliverykit.AecDeliveryState;
import deliverykit.commands.AecCommandHandler;
import deliverykit.commands.AecCommandService.AecExportPackageRequest;
import deliverykit.commands.AecCommandService.AecExportSheetsRequest;
import deliverykit.commands.AecCommandService.AecSiteCheckRequest;
import deliverykit.commands.AecCommandService.AecSiteCheckResult;
import projectkit.commands.DrawingCommandService.ExportDrawingRequest;
import projectkit.commands.DrawingCommandService.ValidateDrawingRequest;
import projectkit.commands.ProjectCommandService.AssemblySourceRequest;
import projectkit.commands.ProjectCommandService.ListOccurrencesRequest;
import projectkit.drawing.MechanicalDrawingDocument;
import std.fs.Files;
import std.fs.Path;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Parsed CLI arguments passed to a `CliDocumentHandler`. */
struct CliDocumentArgs {
  public final path:String;
  public final flags:Map<String, String>;
  public final params:Array<String>;
}

/**
 * Pluggable headless CLI document handler (`check`, `inspect`, `render`, `export`) for one
 * Materia file format. New document types or plugins register a handler without modifying `MateriaCli`.
 */
interface CliDocumentHandler {
  function id():String;
  function matches(path:String):Bool;
  function check(args:CliDocumentArgs, _session:McpSession):Result<String, String>
    return Err('Unsupported file type for check: "${args.path}"');
  function inspect(args:CliDocumentArgs, _session:McpSession):Result<String, String>
    return Err('Unsupported file type for inspect: "${args.path}"');
  function render(args:CliDocumentArgs, _session:McpSession):Result<String, String>
    return Err('render requires a .part.hxon path (got "${args.path}")');
  function exportDocument(args:CliDocumentArgs, _session:McpSession):Result<String, String>
    return Err('Unsupported file type for export: "${args.path}"');
}

class CliJson {
  public static function obj(fields:Array<JsonField>):JsonValue
    return JsonValue.Object(JsonObject.of(fields));

  public static function resolveRelativePath(baseFile:String, target:String):String {
    final p = Path.of(target);
    if (p.isAbsolute()) return target;
    final parent = Path.of(baseFile).parent();
    return parent == null ? target : parent.join(target).toString();
  }

  public static function exportMechanicalDrawing(session:McpSession, sourceKind:String, outPath:String,
      flags:Map<String, String>):Result<String, String> {
    final format = flags.get("format") ?? "A3";
    final includeSection = flags.exists("section");
    final sectionAxis = Int.parse(flags.get("section-axis") ?? "1").unwrapOr(1);
    final explodeFactor = switch Float.parse(flags.get("explode") ?? "0") {
      case Ok(v) if (Math.isFinite(v) && v >= 0.0 && v <= 1.0): v;
      default: 0.0;
    };
    final res = try session.drawing.exportDrawing(ExportDrawingRequest(outPath, sourceKind, format, false,
      includeSection, sectionAxis, true, true, true, explodeFactor, 0.0, null, null)).mapErr(e -> e.toString());
    return Ok(Json.print(obj([
      JsonField("path", Text(res.path)),
      JsonField("sourceKind", Text(res.sourceKind)),
      JsonField("format", Text(res.format)),
      JsonField("viewCount", Integer(res.viewCount))
    ])));
  }
}

/** Handles `.part.hxon` parametric CAD & sheet-metal parts. */
class PartCliHandler implements CliDocumentHandler {
  public function new() {}

  public function id():String return "part";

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
    final summary = try session.cad.openHxon(CadHxonInput(args.path, null)).mapErr(e -> e.toString());
    final bounds = try session.cad.measureBounds(CadShapeRequest(null)).mapErr(e -> e.toString());
    final sheetInfo = switch session.sheet.inspectSheetFlat() {
      case Ok(info): info;
      case Err(_): null;
    };
    final fields:Array<JsonField> = [
      JsonField("kind", Text("part")),
      JsonField("path", Text(args.path)),
      JsonField("label", Text(summary.partLabel)),
      JsonField("lengthUnit", Text(summary.lengthUnit)),
      JsonField("features", Integer(summary.timeline.length)),
      JsonField("params", Integer(summary.params.length)),
      JsonField("isSheetMetal", Bool(sheetInfo != null && sheetInfo.isSheetMetal)),
      JsonField("extensions", List([for (extId in summary.extensions) Text(extId)])),
      JsonField("size", CliJson.obj([
        JsonField("x", Number(bounds.size.x)),
        JsonField("y", Number(bounds.size.y)),
        JsonField("z", Number(bounds.size.z))
      ]))
    ];
    if (args.flags.exists("mass")) {
      final density = switch Float.parse(args.flags.get("density") ?? "7850") {
        case Ok(v) if (Math.isFinite(v) && v > 0): v;
        default: 7850.0;
      };
      final m = try session.cad.measureMass(CadMassRequest(density, null)).mapErr(e -> e.toString());
      fields.push(JsonField("mass", CliJson.obj([
        JsonField("massKg", Number(m.massKg)),
        JsonField("volumeM3", Number(m.volumeM3)),
        JsonField("surfaceAreaM2", Number(m.surfaceAreaM2))
      ])));
    }
    if (args.flags.exists("topology")) {
      final topo = try session.cad.inspectTopology(CadTopologyRequest(null, 64, 128)).mapErr(e -> e.toString());
      fields.push(JsonField("topology", CliJson.obj([
        JsonField("solids", Integer(topo.solidCount)),
        JsonField("faces", Integer(topo.faceCount)),
        JsonField("edges", Integer(topo.edgeCount)),
        JsonField("vertices", Integer(topo.vertexCount)),
        JsonField("watertight", Bool(topo.watertight))
      ])));
    }
    if (args.flags.exists("fast-preview")) {
      final fp = try session.cad.checkFastPreview(CadFastPreviewRequest(64)).mapErr(e -> e.toString());
      fields.push(JsonField("fastPreview", CliJson.obj([
        JsonField("lowered", Bool(fp.lowered)),
        JsonField("watertight", Bool(fp.watertight)),
        JsonField("triangles", Integer(fp.triangleCount)),
        JsonField("relativeVolumeError", Number(fp.relativeVolumeError))
      ])));
    }
    return Ok(Json.print(CliJson.obj(fields)));
  }

  public function render(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final outPath = args.flags.get("out");
    if (outPath == null || outPath == "") return Err("render requires --out <preview.svg>");
    final width = Int.parse(args.flags.get("width") ?? "800").unwrapOr(800);
    final height = Int.parse(args.flags.get("height") ?? "600").unwrapOr(600);
    _ = try session.cad.openHxon(CadHxonInput(args.path, null)).mapErr(e -> e.toString());
    final rendered = try session.cad.renderViewsSvg(RenderViewsRequest(width, height)).mapErr(e -> e.toString());
    try Files.writeAtomicText(outPath, rendered.svg).mapErr(e -> 'Cannot write "$outPath": $e');
    return Ok(Json.print(CliJson.obj([
      JsonField("path", Text(outPath)),
      JsonField("width", Integer(rendered.width)),
      JsonField("height", Integer(rendered.height)),
      JsonField("edgeCount", Integer(rendered.edgeCount))
    ])));
  }

  public function exportDocument(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final outPath = args.flags.get("out");
    if (outPath == null || outPath == "") return Err("export requires --out <destination>");
    final overwrite = args.flags.exists("overwrite");
    final lowerOut = outPath.toLowerCase();
    _ = try session.cad.openHxon(CadHxonInput(args.path, null)).mapErr(e -> e.toString());
    if (lowerOut.endsWith(".step") || lowerOut.endsWith(".stp")) {
      final exp = try session.cad.exportStep(ExportStepRequest(outPath, overwrite)).mapErr(e -> e.toString());
      return Ok(Json.print(CliJson.obj([JsonField("path", Text(exp.path))])));
    }
    if (lowerOut.endsWith(".stl")) {
      final exp = try session.cad.exportStl(ExportStlRequest(outPath, 0.08, overwrite)).mapErr(e -> e.toString());
      return Ok(Json.print(CliJson.obj([JsonField("path", Text(exp.path))])));
    }
    if (args.flags.exists("sheet-flat")) {
      final exp = try session.sheet.exportSheetFlat(ExportSheetFlatRequest(outPath,
        overwrite)).mapErr(e -> e.toString());
      return Ok(Json.print(CliJson.obj([JsonField("path", Text(exp.path))])));
    }
    return CliJson.exportMechanicalDrawing(session, "part", outPath, args.flags);
  }
}

/** Handles ADR-006 blueprint `.assembly.hxon` files. */
class BlueprintAssemblyCliHandler implements CliDocumentHandler {
  public function new() {}

  public function id():String return "blueprint-assembly";

  public function matches(path:String):Bool
    return path.toLowerCase().endsWith(".assembly.hxon") && BlueprintCommandHandler.isBlueprintAssemblyFile(path);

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
    final res = try session.blueprint.check(new BlueprintCheckRequest(args.path, null, null, paramList,
      sweepSamples, floorZ)).mapErr(e -> e.toString());
    final out = args.flags.exists("human")
      ? BlueprintCommandHandler.formatCheckHuman(res)
      : Json.encode(res);
    return res.valid ? Ok(out) : Err(out);
  }

  public function inspect(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final paramList = args.params.length > 0 ? try BlueprintCommandHandler.parseCliParams(args.params) : null;
    final res = try session.blueprint.inspect(new BlueprintInspectRequest(args.path, null, null, paramList))
      .mapErr(e -> e.toString());
    return Ok(args.flags.exists("human") ? BlueprintCommandHandler.formatInspectHuman(res) : Json.encode(res));
  }

  public function exportDocument(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final outPath = args.flags.get("out");
    final fmt = try BlueprintCommandHandler.resolveExportFormat(args.flags.get("format"), outPath);
    final paramList = args.params.length > 0 ? try BlueprintCommandHandler.parseCliParams(args.params) : null;
    var deflection:Null<Float> = null;
    final rawDefl = args.flags.get("deflection");
    if (rawDefl != null) {
      switch Float.parse(rawDefl) {
        case Ok(v) if (Math.isFinite(v) && v > 0.0): deflection = v;
        default: return Err('Invalid --deflection "$rawDefl" (expected positive number in mm)');
      }
    }
    final res = try session.blueprint.export(new BlueprintExportRequest(args.path, null, null, fmt,
      fmt == "bundle" ? null : outPath, fmt == "bundle" ? outPath : null, paramList, deflection, true))
      .mapErr(e -> e.toString());
    return Ok(Json.encode(res));
  }
}

/** Handles legacy `.assembly.hxon` files. */
class LegacyAssemblyCliHandler implements CliDocumentHandler {
  public function new() {}

  public function id():String return "legacy-assembly";

  public function matches(path:String):Bool return path.toLowerCase().endsWith(".assembly.hxon");

  public function check(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final res = session.project.validateAssemblyHxon(AssemblySourceRequest(null, args.path));
    final json = Json.print(CliJson.obj([
      JsonField("kind", Text("assembly")),
      JsonField("path", Text(args.path)),
      JsonField("valid", Bool(res.valid)),
      JsonField("occurrences", Integer(res.summary == null ? 0 : res.summary.occurrences)),
      JsonField("error", res.problem == null ? Null : Text(res.problem))
    ]));
    return res.valid ? Ok(json) : Err(json);
  }

  public function inspect(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final summary = try session.project.compileAssemblyHxon(AssemblySourceRequest(null, args.path))
      .mapErr(e -> e.toString());
    final occs = try session.project.listOccurrences(ListOccurrencesRequest()).mapErr(e -> e.toString());
    return Ok(Json.print(CliJson.obj([
      JsonField("kind", Text("assembly")),
      JsonField("path", Text(args.path)),
      JsonField("assembly", Text(summary.assembly)),
      JsonField("lengthUnit", Text(summary.lengthUnit)),
      JsonField("occurrences", Integer(occs.total)),
      JsonField("components", Integer(summary.components)),
      JsonField("mates", Integer(summary.mates)),
      JsonField("joints", Integer(summary.joints))
    ])));
  }

  public function exportDocument(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final outPath = args.flags.get("out");
    if (outPath == null || outPath == "") return Err("export requires --out <destination>");
    return CliJson.exportMechanicalDrawing(session, "part", outPath, args.flags);
  }
}

/** Handles `.drawing.hxon` mechanical drawing sheets. */
class DrawingCliHandler implements CliDocumentHandler {
  public function new() {}

  public function id():String return "drawing";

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
      ?? (state.source != "" ? CliJson.resolveRelativePath(args.path, state.source) : null);
    if (rawSource == null || rawSource == "") {
      return Err('export "${args.path}" needs a geometry source: add `source = "..."` in the .drawing.hxon or pass --source <part.part.hxon|scene.mtrg>');
    }
    final lowerSrc = rawSource.toLowerCase();
    final isScene = lowerSrc.endsWith(".mtrg");
    final isPart = lowerSrc.endsWith(".part.hxon");
    final openedProj = isScene ? try openProject(rawSource) : null;
    final drawSession = new McpSession(openedProj?.document);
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

/** Handles `.mtrg` scene artifacts. */
class SceneCliHandler implements CliDocumentHandler {
  public function new() {}

  public function id():String return "scene";

  public function matches(path:String):Bool return path.toLowerCase().endsWith(".mtrg");

  public function exportDocument(args:CliDocumentArgs, _session:McpSession):Result<String, String> {
    final outPath = args.flags.get("out");
    if (outPath == null || outPath == "") return Err("export requires --out <destination>");
    final openedProj = try openProject(args.path);
    final sceneSession = new McpSession(openedProj?.document);
    defer sceneSession.dispose();
    return CliJson.exportMechanicalDrawing(sceneSession, "assembly", outPath, args.flags);
  }
}

/** Handles multi-building `.site.hxon` and `Site`-root `.hxon` masterplans. */
class SiteCliHandler implements CliDocumentHandler {
  public function new() {}

  public function id():String return "site";

  public function matches(path:String):Bool {
    final lower = path.toLowerCase();
    if (lower.endsWith(".site.hxon")) return true;
    if (lower.endsWith(".hxon") && !lower.endsWith(".part.hxon") && !lower.endsWith(".assembly.hxon")
      && !lower.endsWith(".drawing.hxon")) {
      if (Files.readText(path) is Ok(text)) return AecDeliveryState.isSiteSource(text);
    }
    return false;
  }

  public function check(args:CliDocumentArgs, _session:McpSession):Result<String, String> {
    final aec = new AecCommandHandler();
    final res = try aec.siteCheck(new AecSiteCheckRequest(args.path, null, null)).mapErr(e -> e.toString());
    final out = args.flags.exists("human") ? formatSiteHuman(res) : siteJson(args.path, res);
    return res.ok ? Ok(out) : Err(out);
  }

  public function inspect(args:CliDocumentArgs, _session:McpSession):Result<String, String> {
    final aec = new AecCommandHandler();
    final res = try aec.siteCheck(new AecSiteCheckRequest(args.path, null, null)).mapErr(e -> e.toString());
    return Ok(args.flags.exists("human") ? formatSiteHuman(res) : siteJson(args.path, res));
  }

  static function siteJson(path:String, res:AecSiteCheckResult):String {
    return Json.print(CliJson.obj([
      JsonField("kind", Text("site")),
      JsonField("path", Text(path)),
      JsonField("valid", Bool(res.ok)),
      JsonField("ok", Bool(res.ok)),
      JsonField("site_id", Text(res.site_id)),
      JsonField("site_label", Text(res.site_label)),
      JsonField("building_count", Integer(res.buildings.length)),
      JsonField("buildings", List([for (b in res.buildings) CliJson.obj([
        JsonField("id", Text(b.id)),
        JsonField("label", Text(b.label)),
        JsonField("x", Number(b.x)),
        JsonField("y", Number(b.y)),
        JsonField("z", Number(b.z)),
        JsonField("yaw", Number(b.yaw)),
        JsonField("footprint_m2", Number(b.footprint_m2)),
        JsonField("floor_area_m2", Number(b.floor_area_m2))
      ])])),
      JsonField("problems", List([for (p in res.problems) Text(p)])),
      JsonField("plot_area_m2", res.plot_area_m2 == null ? Null : Number(res.plot_area_m2)),
      JsonField("buildable_area_m2", res.buildable_area_m2 == null ? Null : Number(res.buildable_area_m2)),
      JsonField("total_footprint_m2", Number(res.total_footprint_m2)),
      JsonField("total_floor_area_m2", Number(res.total_floor_area_m2)),
      JsonField("coverage_ratio", res.coverage_ratio == null ? Null : Number(res.coverage_ratio)),
      JsonField("coverage_percent", res.coverage_percent == null ? Null : Number(res.coverage_percent)),
      JsonField("floor_area_ratio", res.floor_area_ratio == null ? Null : Number(res.floor_area_ratio)),
      JsonField("budget_inc_vat", Number(res.budget_inc_vat)),
      JsonField("budget_hired_inc_vat", Number(res.budget_hired_inc_vat)),
      JsonField("earthworks", CliJson.obj([
        JsonField("present", Bool(res.earthworks.present)),
        JsonField("total_excavation_m3", Number(res.earthworks.total_excavation_m3)),
        JsonField("total_fill_m3", Number(res.earthworks.total_fill_m3)),
        JsonField("net_balance_m3", Number(res.earthworks.net_balance_m3)),
        JsonField("excavation_area_m2", Number(res.earthworks.excavation_area_m2))
      ]))
    ]));
  }

  static function formatSiteHuman(res:AecSiteCheckResult):String {
    final status = res.ok ? "PASS" : "FAIL";
    final lines = [
      '$status ${res.site_label} (#${res.site_id}) · ${res.buildings.length} building(s)',
      '  plot: ${res.plot_area_m2 == null ? "n/a" : '${res.plot_area_m2} m²'}'
        + ' · footprint: ${res.total_footprint_m2} m² · floor area: ${res.total_floor_area_m2} m²'
        + (res.coverage_percent == null ? "" : ' · coverage: ${res.coverage_percent.roundTo(2)}%'),
      '  budget (inc VAT): €${res.budget_inc_vat.roundTo(2)} self / €${res.budget_hired_inc_vat.roundTo(2)} hired'
    ];
    for (b in res.buildings) {
      lines.push('  - ${b.id} (${b.label}): x=${b.x} y=${b.y} z=${b.z} yaw=${b.yaw}° · ${b.floor_area_m2} m²');
    }
    if (res.problems.length > 0) {
      lines.push('  problems (${res.problems.length}):');
      for (p in res.problems) lines.push('    * $p');
    }
    return lines.join("\n");
  }
}

/** Handles architectural building `.hxon` plans. */
class BuildingCliHandler implements CliDocumentHandler {
  public function new() {}

  public function id():String return "building";

  public function matches(path:String):Bool {
    final lower = path.toLowerCase();
    return lower.endsWith(".hxon") && !lower.endsWith(".part.hxon") && !lower.endsWith(".assembly.hxon")
      && !lower.endsWith(".drawing.hxon") && !lower.endsWith(".site.hxon");
  }

  public function check(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final res = try session.arch.validatePlan(ValidatePlanRequest(null, args.path));
    final json = Json.print(CliJson.obj([
      JsonField("kind", Text("building")),
      JsonField("path", Text(args.path)),
      JsonField("valid", Bool(res.valid)),
      JsonField("warnings", Integer(res.warnings.length)),
      JsonField("error", res.problem == null ? Null : Text(res.problem))
    ]));
    return res.valid ? Ok(json) : Err(json);
  }

  public function inspect(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final summary = try session.arch.applyHxon(PlanInput(null, args.path));
    final rooms = try session.arch.listRooms(ListRoomsRequest());
    return Ok(Json.print(CliJson.obj([
      JsonField("kind", Text("building")),
      JsonField("path", Text(args.path)),
      JsonField("label", Text(summary.label)),
      JsonField("usableAreaM2", Number(summary.usableAreaM2)),
      JsonField("levels", Integer(summary.levels.length)),
      JsonField("rooms", Integer(rooms.rooms.length))
    ])));
  }

  public function exportDocument(args:CliDocumentArgs, _session:McpSession):Result<String, String> {
    final outPath = args.flags.get("out");
    final packageFlag = args.flags.get("package");
    final isPackage = packageFlag != null || (args.flags.get("format") ?? "").toLowerCase() == "package";
    if (isPackage) {
      final dest = (packageFlag != null && packageFlag != "true") ? packageFlag : outPath;
      if (dest == null || dest == "") {
        return Err("export --package requires an output directory (pass --package <dir> or --out <dir>)");
      }
      final catalogPath = args.flags.get("catalog");
      final rawFormats = args.flags.get("formats");
      final formats = rawFormats == null ? null
        : [for (entry in rawFormats.split(",")) if (entry.trim() != "") entry.trim()];
      final aec = new AecCommandHandler();
      final res = try aec.exportPackage(new AecExportPackageRequest(args.path, null, null, dest, catalogPath,
        formats)).mapErr(e -> e.toString());
      return Ok(Json.encode(res));
    }
    if (outPath == null || outPath == "") return Err("export requires --out <destination>");
    final lowerOut = outPath.toLowerCase();
    final sheetId = args.flags.get("sheet");
    final fmt = lowerOut.endsWith(".pdf") ? "pdf" : (lowerOut.endsWith(".svg") ? "svg"
      : (lowerOut.endsWith(".dxf") ? "dxf" : (args.flags.get("format") ?? "pdf").toLowerCase()));
    final isFile = lowerOut.endsWith(".pdf") || lowerOut.endsWith(".svg") || lowerOut.endsWith(".dxf");
    final aec = new AecCommandHandler();
    final res = try aec.exportSheets(AecExportSheetsRequest(args.path, null, null, isFile ? outPath : null,
      isFile ? null : outPath, fmt, sheetId)).mapErr(e -> e.toString());
    return Ok(Json.print(CliJson.obj([
      JsonField("path", Text(outPath)),
      JsonField("format", Text(res.format)),
      JsonField("sheets", Integer(res.sheet_count))
    ])));
  }
}
