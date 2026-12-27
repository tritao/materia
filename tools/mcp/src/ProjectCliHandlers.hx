import CliDocumentHandler.CliDocumentArgs;
import CliDocumentHandler.CliJson;
import MateriaMcpMain.openProject;
import componentkit.commands.BlueprintCommandHandler;
import componentkit.commands.BlueprintCommandService.BlueprintCheckRequest;
import componentkit.commands.BlueprintCommandService.BlueprintExportRequest;
import componentkit.commands.BlueprintCommandService.BlueprintInspectRequest;
import projectkit.commands.ProjectCommandService.AssemblySourceRequest;
import projectkit.commands.ProjectCommandService.ListOccurrencesRequest;
import std.json.Json;
import std.json.JsonField;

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
