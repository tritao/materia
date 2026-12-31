import CliDocumentHandler.CliJson;
import materia.arch.commands.ArchCommandService.ListRoomsRequest;
import materia.arch.commands.ArchCommandService.PlanInput;
import materia.arch.commands.ArchCommandService.ValidatePlanRequest;
import materia.building.BuildingState;
import materia.building.commands.AecCommandService.AecExportIfcRequest;
import materia.building.commands.AecCommandService.AecExportMillworkRequest;
import materia.building.commands.AecCommandService.AecExportPackageRequest;
import materia.building.commands.AecCommandService.AecExportSheetsRequest;
import materia.building.commands.AecCommandService.AecInspectIfcRequest;
import materia.building.commands.AecCommandService.AecInspectIfcResult;
import materia.building.commands.AecCommandService.AecRenderRequest;
import materia.building.commands.AecCommandService.AecRenderResult;
import materia.building.commands.AecCommandService.AecSiteCheckRequest;
import materia.building.commands.AecCommandService.AecSiteCheckResult;
import materia.mcp.server.CliDocumentHandler.CliDocumentArgs;
import materia.mcp.server.CliDocumentHandler.CliHandlerPriority;
import std.fs.Files;
import std.json.Json;
import std.json.JsonField;

function formatAecRenderResult(res:AecRenderResult):String {
  return CliJson.renderResult({
    kind: res.kind,
    path: res.output_path,
    format: "png",
    width: res.width,
    height: res.height,
    byteSize: res.byte_size,
    views: res.views,
    triangleCount: res.triangle_count,
    bodyCount: res.body_count,
    extras: [
      JsonField("targetId", Text(res.target_id)),
      JsonField("targetLabel", Text(res.target_label))
    ]
  });
}

/** Handles multi-building `.site.hxon` and `Site`-root `.hxon` masterplans. */
class SiteCliHandler implements CliDocumentHandler {
  public function new() {}

  public function id():String return "site";

  public function priority():Int return CliHandlerPriority.BUILTIN;

  public function matches(path:String):Bool {
    final lower = path.toLowerCase();
    if (lower.endsWith(".site.hxon")) return true;
    if (lower.endsWith(".hxon")) {
      if (Files.readText(path) is Ok(text)) return BuildingState.isSiteSource(text);
    }
    return false;
  }

  public function check(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final res = try session.aec.siteCheck(AecSiteCheckRequest(args.path, null, null)).mapErr(e -> e.toString());
    final out = args.flags.exists("human") ? formatSiteHuman(res) : siteJson(args.path, res);
    return res.ok ? Ok(out) : Err(out);
  }

  public function inspect(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final res = try session.aec.siteCheck(AecSiteCheckRequest(args.path, null, null)).mapErr(e -> e.toString());
    return Ok(args.flags.exists("human") ? formatSiteHuman(res) : siteJson(args.path, res));
  }

  public function render(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final outPath = args.flags.get("out") ?? args.flags.get("output");
    if (outPath == null || outPath == "") return Err("render requires --out <preview.png>");
    final opts = try CliJson.parseShadedRenderOptions(args.flags);
    final includeFraming:Null<Bool> = if (args.flags.exists("framing")) true else if (args.flags.exists("no-framing"))
      false else null;
    final includeServices:Null<Bool> = if (args.flags.exists("services")) true
      else if (args.flags.exists("no-services")) false else null;
    final res = try session.aec.render(AecRenderRequest(outPath, args.path, null, null, opts.width, opts.height,
      opts.views, opts.azimuthDeg, opts.elevationDeg, opts.sectionAxis, opts.sectionOffsetMm, opts.showEdges,
      opts.showAxes, opts.showLabels, opts.perspective, opts.showGrid, opts.background, opts.backend,
      includeFraming, includeServices)).mapErr(e -> e.toString());
    return Ok(formatAecRenderResult(res));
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

/** Handles pure-data IFC4 STEP (`.ifc`) documents via `aec.inspect_ifc`. */
class IfcCliHandler implements CliDocumentHandler {
  public function new() {}

  public function id():String return "ifc";

  public function priority():Int return CliHandlerPriority.BUILTIN;

  public function matches(path:String):Bool return path.toLowerCase().endsWith(".ifc");

  public function check(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final strict = args.flags.exists("strict-warnings") && args.flags.get("strict-warnings") != "false";
    final res = try session.aec.inspectIfc(AecInspectIfcRequest(args.path, null, strict))
      .mapErr(e -> e.toString());
    final out = args.flags.exists("human") ? formatIfcHuman(args.path, res) : ifcJson(args.path, res);
    return res.ok ? Ok(out) : Err(out);
  }

  public function inspect(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final strict = args.flags.exists("strict-warnings") && args.flags.get("strict-warnings") != "false";
    final res = try session.aec.inspectIfc(AecInspectIfcRequest(args.path, null, strict))
      .mapErr(e -> e.toString());
    return Ok(args.flags.exists("human") ? formatIfcHuman(args.path, res) : ifcJson(args.path, res));
  }

  public static function ifcJson(path:String, res:AecInspectIfcResult):String {
    return Json.print(CliJson.obj([
      JsonField("kind", Text("ifc")),
      JsonField("path", Text(path)),
      JsonField("valid", Bool(res.ok)),
      JsonField("ok", Bool(res.ok)),
      JsonField("schema", Text(res.schema)),
      JsonField("file_name", Text(res.file_name)),
      JsonField("author", Text(res.author)),
      JsonField("organization", Text(res.organization)),
      JsonField("originating_system", Text(res.originating_system)),
      JsonField("entity_count", Integer(res.entity_count)),
      JsonField("project_name", res.project_name == null ? Null : Text(res.project_name)),
      JsonField("site_count", Integer(res.site_count)),
      JsonField("building_count", Integer(res.building_count)),
      JsonField("storey_count", Integer(res.storey_count)),
      JsonField("storey_names", List([for (s in res.storey_names) Text(s)])),
      JsonField("element_count", Integer(res.element_count)),
      JsonField("element_counts", List([for (c in res.element_counts) CliJson.obj([
        JsonField("entity_type", Text(c.entity_type)),
        JsonField("count", Integer(c.count))
      ])])),
      JsonField("property_set_count", Integer(res.property_set_count)),
      JsonField("quantity_set_count", Integer(res.quantity_set_count)),
      JsonField("error_count", Integer(res.error_count)),
      JsonField("warning_count", Integer(res.warning_count)),
      JsonField("diagnostics", List([for (d in res.diagnostics) CliJson.obj([
        JsonField("severity", Text(d.severity)),
        JsonField("kind", Text(d.kind)),
        JsonField("entity_id", d.entity_id == null ? Null : Integer(d.entity_id)),
        JsonField("message", Text(d.message))
      ])]))
    ]));
  }

  public static function formatIfcHuman(path:String, res:AecInspectIfcResult):String {
    final status = res.ok ? "PASS" : "FAIL";
    final schemaLabel = res.schema != "" ? res.schema : "unknown schema";
    final lines = [
      '$status $path · $schemaLabel · ${res.entity_count} entit${res.entity_count == 1 ? "y" : "ies"} · '
        + '${res.storey_count} storey${res.storey_count == 1 ? "" : "s"} · '
        + '${res.element_count} element${res.element_count == 1 ? "" : "s"}',
      '  spatial: project=${res.project_name ?? "n/a"} · sites=${res.site_count} · buildings=${res.building_count} '
        + '· storeys=${res.storey_count}'
        + (res.storey_names.length > 0 ? ' (${res.storey_names.join(", ")})' : ""),
      '  header: file=${res.file_name != "" ? res.file_name : "n/a"} · '
        + 'author=${res.author != "" ? res.author : "n/a"} · '
        + 'org=${res.organization != "" ? res.organization : "n/a"} · '
        + 'system=${res.originating_system != "" ? res.originating_system : "n/a"}'
    ];
    if (res.element_counts.length > 0) {
      final pairs = [for (c in res.element_counts) '${c.entity_type}: ${c.count}'];
      lines.push('  elements: ${pairs.join(", ")}');
    }
    lines.push('  metadata: ${res.property_set_count} property set(s) · ${res.quantity_set_count} quantity set(s) '
      + '· ${res.error_count} error(s) · ${res.warning_count} warning(s)');
    if (res.diagnostics.length > 0) {
      lines.push('  diagnostics (${res.diagnostics.length}):');
      for (d in res.diagnostics) {
        final ref = d.entity_id == null ? "" : ' #${d.entity_id}';
        lines.push('    * ${d.severity} [${d.kind}]$ref: ${d.message}');
      }
    }
    return lines.join("\n");
  }
}

/** Handles architectural building `.hxon` plans. */
class BuildingCliHandler implements CliDocumentHandler {
  public function new() {}

  public function id():String return "building";

  public function priority():Int return CliHandlerPriority.FALLBACK;

  public function matches(path:String):Bool return path.toLowerCase().endsWith(".hxon");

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

  public function render(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final outPath = args.flags.get("out") ?? args.flags.get("output");
    if (outPath == null || outPath == "") return Err("render requires --out <preview.png>");
    final opts = try CliJson.parseShadedRenderOptions(args.flags);
    final includeFraming:Null<Bool> = args.flags.exists("no-framing") ? false : null;
    final includeServices:Null<Bool> = args.flags.exists("no-services") ? false : null;
    final res = try session.aec.render(AecRenderRequest(outPath, args.path, null, null, opts.width, opts.height,
      opts.views, opts.azimuthDeg, opts.elevationDeg, opts.sectionAxis, opts.sectionOffsetMm, opts.showEdges,
      opts.showAxes, opts.showLabels, opts.perspective, opts.showGrid, opts.background, opts.backend,
      includeFraming, includeServices)).mapErr(e -> e.toString());
    return Ok(formatAecRenderResult(res));
  }

  public function exportDocument(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final outPath = args.flags.get("out");
    final rawFormat = (args.flags.get("format") ?? "").trim().toLowerCase();
    final packageFlag = args.flags.get("package");
    final isPackage = packageFlag != null || rawFormat == "package";
    if (isPackage) {
      final dest = (packageFlag != null && packageFlag != "true") ? packageFlag : outPath;
      if (dest == null || dest == "") {
        return Err("export --package requires an output directory (pass --package <dir> or --out <dir>)");
      }
      final catalogPath = args.flags.get("catalog");
      final rawFormats = args.flags.get("formats");
      final formats = rawFormats == null ? null
        : [for (entry in rawFormats.split(",")) if (entry.trim() != "") entry.trim()];
      final res = try session.aec.exportPackage(AecExportPackageRequest(args.path, null, null, dest, catalogPath,
        formats)).mapErr(e -> e.toString());
      return Ok(Json.encode(res));
    }
    final millworkFlag = args.flags.get("millwork");
    final isMillwork = millworkFlag != null || rawFormat == "millwork";
    if (isMillwork) {
      final dest = (millworkFlag != null && millworkFlag != "true") ? millworkFlag : outPath;
      if (dest == null || dest == "") {
        return Err("export --millwork requires an output directory (pass --millwork <dir> or --out <dir>)");
      }
      final res = try session.aec.exportMillwork(AecExportMillworkRequest(args.path, null, null, dest))
        .mapErr(e -> e.toString());
      return Ok(Json.encode(res));
    }
    final isIfc = rawFormat == "ifc" || (outPath != null && outPath.toLowerCase().endsWith(".ifc"));
    if (isIfc) {
      if (outPath == null || outPath == "") {
        return Err("export --format ifc requires --out <destination.ifc>");
      }
      final res = try session.aec.exportIfc(AecExportIfcRequest(args.path, null, null, outPath))
        .mapErr(e -> e.toString());
      return Ok(Json.print(CliJson.obj([
        JsonField("path", Text(res.output_path ?? outPath)),
        JsonField("format", Text("ifc")),
        JsonField("building_id", Text(res.building_id)),
        JsonField("building_label", Text(res.building_label)),
        JsonField("byte_length", Integer(res.byte_length)),
        JsonField("storey_count", Integer(res.storey_count)),
        JsonField("wall_count", Integer(res.wall_count)),
        JsonField("opening_count", Integer(res.opening_count))
      ])));
    }
    if (outPath == null || outPath == "") return Err("export requires --out <destination>");
    final lowerOut = outPath.toLowerCase();
    final sheetId = args.flags.get("sheet");
    final fmt = if (lowerOut.endsWith(".pdf")) "pdf" else if (lowerOut.endsWith(".svg")) "svg"
      else if (lowerOut.endsWith(".dxf")) "dxf" else (rawFormat != "" ? rawFormat : "pdf");
    final isFile = lowerOut.endsWith(".pdf") || lowerOut.endsWith(".svg") || lowerOut.endsWith(".dxf");
    final res = try session.aec.exportSheets(AecExportSheetsRequest(args.path, null, null, isFile ? outPath : null,
      isFile ? null : outPath, fmt, sheetId)).mapErr(e -> e.toString());
    return Ok(Json.print(CliJson.obj([
      JsonField("path", Text(outPath)),
      JsonField("format", Text(res.format)),
      JsonField("sheets", Integer(res.sheet_count))
    ])));
  }
}
