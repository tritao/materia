import CliDocumentHandler.CliJson;
import app.persistence.ExampleCatalogData;
import materia.cad.blueprint.commands.BlueprintAssemblyExport;
import materia.cad.blueprint.commands.ExtensionCatalog;
import materia.mcp.server.CliDocumentHandler.CliDocumentArgs;
import std.collections.ReadonlyArray;
import std.fs.Files;
import std.fs.Path;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonValue;

/** Canonical preview catalog entry pointing to a repository-relative document. */
typedef PreviewTarget = {
  final id:String;
  final source:String;
  @:optional final variantId:String;
}

private typedef ParsedPreviewArgs = {
  final outDir:String;
  final root:String;
  final only:Null<Array<String>>;
  final useSmoke:Bool;
  final width:Int;
  final height:Int;
  final backend:String;
}

/**
 * Batch headless preview generator (`materia-mcp previews`) sourcing the authoritative
 * `ExampleCatalogData` document/design entries (plus a fast 6-target `--smoke` subset covering
 * all 6 verticals) through one shared `McpSession` (and persistent ref-counted `HeadlessSceneRenderer`).
 */
class PreviewBatchGenerator {
  public static final DEFAULT_WIDTH:Int = 480;
  public static final DEFAULT_HEIGHT:Int = 270;

  /** Fast 6-target cross-vertical regression subset (part, assembly, project, cam job, building, site). */
  public static final smokeTargets:ReadonlyArray<PreviewTarget> = [
    {id: "mounting-plate", source: "cad/examples/mounting-plate.part.hxon"},
    {id: "xyz-stage", source: "machines/xyz-stage/xyz-stage.assembly.hxon"},
    {id: "cnc-router", source: "machines/cnc-router/materia.project.hxon"},
    {id: "mount-plate-job", source: "machines/cnc-router/jobs/mount-plate.job.hxon"},
    {id: "house", source: "aec/arch/examples/house.hxon"},
    {id: "estate-site", source: "aec/building/examples/plot-two-houses-warehouse.hxon"}
  ];

  /** Start-page preview targets derived directly from `ExampleCatalogData.entries`. */
  public static function exampleTargets():Array<PreviewTarget> {
    final out:Array<PreviewTarget> = [];
    for (entry in ExampleCatalogData.entries) {
      switch entry.kind {
        case DocumentProject(path) | DesignFile(path):
          final variant = entry.variantId;
          out.push(variant == null ? {id: entry.id, source: path}
            : {id: entry.id, source: path, variantId: variant});
        case Project(_) | Script(_) | WorkerRackToTable | WorkerGallery:
      }
    }
    return out;
  }

  public static function execute(args:Array<String>, ?catalog:ExtensionCatalog):Result<String, String> {
    final parsed = try parseArgs(args);
    final selected = try selectTargets(parsed.only, parsed.useSmoke);
    try BlueprintAssemblyExport.ensureDirectory(parsed.outDir);

    final session = McpSession(catalog:);
    defer session.dispose();

    final rendered:Array<JsonValue> = [];
    for (target in selected) {
      final sourcePath = resolveSourcePath(parsed.root, target.source);
      if (Files.metadata(sourcePath).isErr()) {
        return Err('Preview target "${target.id}" source file not found: "$sourcePath"');
      }
      final handler = MateriaCli.resolveHandler(sourcePath, null, session.catalog);
      if (handler == null) {
        return Err('No registered CLI handler for preview target "${target.id}" ("$sourcePath")');
      }
      final outputPath = Path.of(parsed.outDir).join(target.id + ".png").toString();
      final renderFlags:Map<String, String> = [
        "out" => outputPath,
        "width" => '${parsed.width}',
        "height" => '${parsed.height}',
        "views" => "iso",
        "perspective" => "true",
        "no-axes" => "true",
        "no-labels" => "true",
        "backend" => parsed.backend
      ];
      final variantId = target.variantId;
      if (variantId != null && variantId != "") {
        renderFlags.set("variant", variantId);
      }
      final rawJson = try handler.render(CliDocumentArgs(sourcePath, renderFlags, []), session)
        .mapErr(e -> 'Preview render failed for "${target.id}" ("$sourcePath"): $e');
      final info = extractRenderInfo(rawJson, outputPath, parsed.width, parsed.height);
      final fields:Array<JsonField> = [
        JsonField("id", Text(target.id)),
        JsonField("source", Text(target.source)),
        JsonField("outputPath", Text(outputPath)),
        JsonField("width", Integer(info.width)),
        JsonField("height", Integer(info.height)),
        JsonField("byteSize", Integer(info.byteSize))
      ];
      if (variantId != null && variantId != "") {
        fields.push(JsonField("variant", Text(variantId)));
      }
      rendered.push(CliJson.obj(fields));
    }

    return Ok(Json.print(CliJson.obj([
      JsonField("outDir", Text(parsed.outDir)),
      JsonField("count", Integer(rendered.length)),
      JsonField("rendered", List(rendered))
    ])));
  }

  static function resolveSourcePath(root:String, relative:String):String {
    if (root == "" || root == ".") return relative;
    return Path.of(root).join(relative).toString();
  }

  /** Resolve targets from `ExampleCatalogData` (default), `smokeTargets` (`--smoke`), or `--only`. */
  public static function selectTargets(only:Null<Array<String>>,
      useSmoke:Bool = false):Result<Array<PreviewTarget>, String> {
    final catalogEntries = exampleTargets();
    if (only == null) return Ok(useSmoke ? smokeTargets.copy() : catalogEntries);
    final byId = Map<String, PreviewTarget>();
    for (t in smokeTargets) byId.set(t.id, t);
    for (t in catalogEntries) byId.set(t.id, t);
    final selected:Array<PreviewTarget> = [];
    final seen = Map<String, Bool>();
    for (id in only) {
      final target = byId.get(id);
      if (target == null) {
        final available = [for (k in byId.keys()) k].join(", ");
        return Err('Unknown preview target "$id" in --only (available: $available)');
      }
      if (!seen.exists(id)) {
        seen.set(id, true);
        selected.push(target);
      }
    }
    if (selected.length == 0) {
      return Err("--only did not select any preview targets");
    }
    return Ok(selected);
  }

  static function extractRenderInfo(rawJson:String, outputPath:String, fallbackWidth:Int,
      fallbackHeight:Int):{
        width:Int,
        height:Int,
        byteSize:Int
      } {
    var width = fallbackWidth;
    var height = fallbackHeight;
    var byteSize = -1;
    if (Json.parse(rawJson) is Ok(Object(obj))) {
      final w = obj.field("width")?.asInteger()?.toInt();
      final h = obj.field("height")?.asInteger()?.toInt();
      final b = obj.field("byteSize")?.asInteger()?.toInt();
      if (w != null && w > 0) width = w;
      if (h != null && h > 0) height = h;
      if (b != null && b >= 0) byteSize = b;
    }
    if (byteSize < 0) {
      switch Files.read(outputPath) {
        case Ok(bytes): byteSize = bytes.length;
        case Err(_): byteSize = 0;
      }
    }
    return {width: width, height: height, byteSize: byteSize};
  }

  static function parseArgs(args:Array<String>):Result<ParsedPreviewArgs, String> {
    var outDir:Null<String> = null;
    var root = ".";
    var onlyRaw:Null<String> = null;
    var useSmoke = false;
    var width = DEFAULT_WIDTH;
    var height = DEFAULT_HEIGHT;
    var backend = "auto";

    var i = 0;
    while (i < args.length) {
      final arg = args[i];
      if (!arg.startsWith("--")) {
        return Err('Unexpected positional argument "$arg" for previews');
      }
      final keyAndVal = arg.removePrefix("--");
      final eq = keyAndVal.splitOnce("=");
      final key = eq != null ? eq.before : keyAndVal;
      if (key == "smoke") {
        if (eq == null) {
          useSmoke = true;
        } else {
          final norm = eq.after.trim().toLowerCase();
          useSmoke = norm != "false" && norm != "0";
        }
        i++;
        continue;
      }
      if (key == "catalog") {
        if (eq == null) {
          useSmoke = false;
        } else {
          final norm = eq.after.trim().toLowerCase();
          if (norm != "false" && norm != "0") useSmoke = false;
        }
        i++;
        continue;
      }
      var value:Null<String> = eq?.after;
      if (value == null) {
        if (i + 1 >= args.length) {
          return Err('Missing value for --$key');
        }
        value = args[i + 1];
        i++;
      }
      switch key {
        case "out-dir": outDir = value;
        case "root": root = value;
        case "only": onlyRaw = value;
        case "width":
          switch Int.parse(value) {
            case Ok(n) if (n >= 160 && n <= 4096): width = n;
            default: return Err('Invalid --width "$value" (expected integer 160..4096)');
          }
        case "height":
          switch Int.parse(value) {
            case Ok(n) if (n >= 120 && n <= 4096): height = n;
            default: return Err('Invalid --height "$value" (expected integer 120..4096)');
          }
        case "backend":
          final norm = value.trim().toLowerCase();
          if (norm != "auto" && norm != "gpu" && norm != "cpu") {
            return Err('Invalid --backend "$value" (expected "auto", "gpu", or "cpu")');
          }
          backend = norm;
        default:
          return Err('Unknown flag --$key for previews');
      }
      i++;
    }

    if (outDir == null || outDir.trim() == "") {
      return Err("previews requires --out-dir <dir>");
    }

    var only:Null<Array<String>> = null;
    if (onlyRaw != null) {
      final parts:Array<String> = [];
      for (tok in onlyRaw.split(",")) {
        final trimmed = tok.trim();
        if (trimmed != "") parts.push(trimmed);
      }
      only = parts;
    }

    return Ok({
      outDir: outDir,
      root: root,
      only: only,
      useSmoke: useSmoke,
      width: width,
      height: height,
      backend: backend
    });
  }
}
