import CliDocumentHandler.CliDocumentArgs;
import CliDocumentHandler.CliHandlerPriority;
import CliDocumentHandler.CliJson;
import archkit.commands.ArchCommandService.ListRoomsRequest;
import archkit.commands.ArchCommandService.PlanInput;
import archkit.commands.ArchCommandService.ValidatePlanRequest;
import buildingkit.BuildingState;
import buildingkit.commands.AecCommandService.AecExportIfcRequest;
import buildingkit.commands.AecCommandService.AecExportMillworkRequest;
import buildingkit.commands.AecCommandService.AecExportPackageRequest;
import buildingkit.commands.AecCommandService.AecExportSheetsRequest;
import buildingkit.commands.AecCommandService.AecSiteCheckRequest;
import buildingkit.commands.AecCommandService.AecSiteCheckResult;
import std.fs.Files;
import std.json.Json;
import std.json.JsonField;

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
      final aec = AecCommandHandler();
      final res = try aec.exportMillwork(AecExportMillworkRequest(args.path, null, null, dest))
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
