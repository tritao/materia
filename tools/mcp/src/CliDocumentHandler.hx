import materia.cam.commands.CamJobSceneRender;
import materia.cad.blueprint.commands.BlueprintAssemblyExport;
import materia.component.extensions.DocumentKindContribution;
import materia.component.extensions.ExtensionCapability;
import materia.image.ShadedMeshRenderer;
import materia.image.ShadedMeshRenderer.ShadedRenderOptions;
import materia.jobs.CamPostProcessor;
import materia.project.commands.DrawingCommandService.ExportDrawingRequest;
import std.bytes.Bytes;
import std.document.Document;
import std.fs.Files;
import std.fs.Path;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Standard fields for a headless CLI `render` JSON response across all document handlers. */
typedef CliRenderResultSpec = {
  final kind:String;
  final path:String;
  final format:String;
  final width:Int;
  final height:Int;
  final byteSize:Int;
  final views:Array<String>;
  final ?triangleCount:Null<Int>;
  final ?bodyCount:Null<Int>;
  final ?extras:Null<Array<JsonField>>;
}

/** Parsed CLI arguments passed to a `CliDocumentHandler`. */
struct CliDocumentArgs {
  public final path:String;
  public final flags:Map<String, String>;
  public final params:Array<String>;
}

/** Dispatch priority tiers for `CliDocumentHandler` (higher runs first). */
class CliHandlerPriority {
  public static inline final CUSTOM:Int = 300;
  public static inline final EXTENSION:Int = 200;
  public static inline final BUILTIN_SPECIFIC:Int = 110;
  public static inline final BUILTIN:Int = 100;
  public static inline final FALLBACK:Int = 0;
}

/**
 * Pluggable headless CLI document handler (`check`, `inspect`, `render`, `export`) for one
 * Materia file format. New document types or plugins register a handler without modifying `MateriaCli`.
 */
interface CliDocumentHandler {
  function id():String;
  /** Canonical open document kind ID (e.g. `"part"`, `"assembly"`, `"site"`, `"building"`, `"machining-job"`). */
  function documentKind():String return id();
  /** Dispatch priority (higher checked first). Defaults to `CliHandlerPriority.EXTENSION`. */
  function priority():Int return CliHandlerPriority.EXTENSION;
  function matches(path:String):Bool;
  /** Underlying `DocumentKindContribution` when adapted from `ExtensionCatalog`, else null. */
  function contribution():Null<DocumentKindContribution> return null;
  function check(args:CliDocumentArgs, _session:McpSession):Result<String, String>
    return Err('Unsupported file type for check: "${args.path}"');
  function inspect(args:CliDocumentArgs, _session:McpSession):Result<String, String>
    return Err('Unsupported file type for inspect: "${args.path}"');
  function render(args:CliDocumentArgs, _session:McpSession):Result<String, String>
    return Err('render requires a .part.hxon, .assembly.hxon, .project.hxon, .job.hxon, .mtrg, .site.hxon, or building .hxon path (got "${args.path}")');
  function exportDocument(args:CliDocumentArgs, _session:McpSession):Result<String, String>
    return Err('Unsupported file type for export: "${args.path}"');
}

/** Capability carrying `CliDocumentHandler`s contributed by a `MateriaExtension` into `ExtensionCatalog`. */
class CliHandlerCapability implements ExtensionCapability {

  public function new(public final handlers:Array<CliDocumentHandler>) {}
}

/**
 * Generic CLI adapter wrapping any `DocumentKindContribution` registered on `ExtensionCatalog`
 * so open document kinds (`.job.hxon`, `.policy.hxon`, etc.) gain `check` and `inspect`
 * automatically without writing a parallel `CliDocumentHandler` per format.
 */
class DocumentKindCliAdapter implements CliDocumentHandler {

  public function new(final docContribution:DocumentKindContribution) {}

  public function id():String return "document-kind:" + docContribution.kind();

  public function documentKind():String return docContribution.kind();

  public function priority():Int return CliHandlerPriority.EXTENSION;

  public function contribution():Null<DocumentKindContribution> return docContribution;

  public function matches(path:String):Bool {
    if (!docContribution.matchesPath(path)) return false;
    return switch Files.readText(path) {
      case Ok(source):
        switch Document.parse(source) {
          case Ok(doc) if (doc.roots.length == 1): docContribution.matchesRoot(doc.roots[0].kind);
          default: true;
        }
      case Err(_): true;
    };
  }

  public function check(args:CliDocumentArgs, _session:McpSession):Result<String, String> {
    final source = try Files.readText(args.path).mapErr(e -> 'Cannot read "${args.path}": ${e.describe()}');
    final res = try docContribution.check(args.path, source);
    final json = Json.print(CliJson.obj([
      JsonField("kind", Text(res.kind)),
      JsonField("path", Text(args.path)),
      JsonField("valid", Bool(res.valid)),
      JsonField("summary", res.summary ?? Null),
      JsonField("errors", List([for (err in res.errors) Text(err)]))
    ]));
    return res.valid ? Ok(json) : Err(json);
  }

  public function inspect(args:CliDocumentArgs, _session:McpSession):Result<String, String> {
    final source = try Files.readText(args.path).mapErr(e -> 'Cannot read "${args.path}": ${e.describe()}');
    final value = try docContribution.inspect(args.path, source);
    return Ok(Json.print(value));
  }

  public function render(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    if (docContribution.kind() != "machining-job") {
      return Err('Document kind "${docContribution.kind()}" does not support headless PNG rendering');
    }
    final outPath = args.flags.get("out") ?? args.flags.get("output");
    if (outPath == null || outPath == "") return Err("render requires --out <preview.png>");
    final opts = try CliJson.parseShadedRenderOptions(args.flags);
    final source = try Files.readText(args.path).mapErr(e -> 'Cannot read "${args.path}": ${e.describe()}');
    final includeRapids = args.flags.exists("rapids");
    final cutStock = args.flags.exists("cut-stock");
    var resolutionMm = 1.0;
    final rawRes = args.flags.get("resolution");
    if (rawRes != null && rawRes.trim() != "") {
      switch Float.parse(rawRes) {
        case Ok(v) if (Math.isFinite(v) && v > 0.0): resolutionMm = v;
        default: return Err('Invalid --resolution "$rawRes" (expected positive number in mm)');
      }
    }
    final built = try CamJobSceneRender.buildItems(args.path, source, session.catalog.partExtensions(),
      includeRapids, cutStock, resolutionMm);
    final rendered = try ShadedMeshRenderer.renderWithBackend(built.items, opts, session.renderBackend);
    try CliJson.writeBytesFile(outPath, rendered.png);
    return Ok(CliJson.renderResult({
      kind: "machining-job",
      path: outPath,
      format: "png",
      width: rendered.width,
      height: rendered.height,
      byteSize: rendered.png.length,
      views: rendered.views,
      triangleCount: rendered.triangleCount,
      bodyCount: rendered.bodyCount,
      extras: [
        JsonField("label", Text(built.label)),
        JsonField("operationCount", Integer(built.operationCount)),
        JsonField("moveCount", Integer(built.moveCount)),
        JsonField("cutStock", Bool(built.cutStock))
      ]
    }));
  }

  public function exportDocument(args:CliDocumentArgs, _session:McpSession):Result<String, String> {
    final source = try Files.readText(args.path).mapErr(e -> 'Cannot read "${args.path}": ${e.describe()}');
    final checked = try docContribution.check(args.path, source);
    if (!checked.valid) {
      final detail = checked.errors.length > 0 ? checked.errors.join("; ") : "Document validation failed";
      return Err('Refusing CAM export for "${args.path}": $detail');
    }
    final payload = try docContribution.buildAttachmentPayload(args.path, source, null);
    if (payload == null || CamPostProcessor.defaultFormat(payload) == null) {
      return Err('Document kind "${docContribution.kind()}" does not support CAM post-processor export');
    }
    final posted = try CamPostProcessor.post(payload, args.flags.get("format"));
    final outPath = args.flags.get("out") ?? args.flags.get("output");
    if (outPath != null && outPath.trim() != "") {
      try CliJson.writeTextFile(outPath, posted.programText);
    }
    return Ok(Json.print(CliJson.obj([
      JsonField("kind", Text(posted.kind)),
      JsonField("format", Text(posted.format)),
      JsonField("extension", Text(posted.extension)),
      JsonField("path", Text(args.path)),
      JsonField("output_path", outPath == null || outPath.trim() == "" ? Null : Text(outPath)),
      JsonField("line_count", Integer(posted.lineCount)),
      JsonField("estimated_cycle_time_s", Number(posted.estimatedCycleTimeSec)),
      JsonField("preview_head", Text(CamPostProcessor.previewHead(posted.programText))),
      JsonField("valid", Bool(true))
    ])));
  }
}

class CliJson {
  public static function obj(fields:Array<JsonField>):JsonValue
    return JsonValue.Object(JsonObject.of(fields));

  /** Format a standardized camelCase CLI `render` JSON payload across all document handlers. */
  public static function renderResult(spec:CliRenderResultSpec):String {
    final fields:Array<JsonField> = [
      JsonField("kind", Text(spec.kind)),
      JsonField("path", Text(spec.path)),
      JsonField("format", Text(spec.format)),
      JsonField("width", Integer(spec.width)),
      JsonField("height", Integer(spec.height)),
      JsonField("byteSize", Integer(spec.byteSize)),
      JsonField("views", List([for (v in spec.views) Text(v)]))
    ];
    if (spec.triangleCount != null) fields.push(JsonField("triangleCount", Integer(spec.triangleCount)));
    if (spec.bodyCount != null) fields.push(JsonField("bodyCount", Integer(spec.bodyCount)));
    if (spec.extras != null) {
      for (extra in spec.extras) fields.push(extra);
    }
    return Json.print(obj(fields));
  }

  public static function writeTextFile(outPath:String, content:String):Result<Void, String> {
    final parent = Path.of(outPath).parent();
    if (parent != null && parent.toString() != "") {
      try BlueprintAssemblyExport.ensureDirectory(parent.toString());
    }
    return Files.writeAtomicText(outPath, content).mapErr(e -> 'Cannot write "$outPath": ${e.describe()}');
  }

  public static function writeBytesFile(outPath:String, bytes:Bytes):Result<Void, String> {
    final parent = Path.of(outPath).parent();
    if (parent != null && parent.toString() != "") {
      try BlueprintAssemblyExport.ensureDirectory(parent.toString());
    }
    return Files.writeAtomic(outPath, bytes).mapErr(e -> 'Cannot write "$outPath": ${e.describe()}');
  }

  /** Parse shared CLI flags (`--width`, `--height`, `--views`, `--azimuth`, `--elevation`, `--section-axis`, `--section-offset`, `--no-edges`, `--no-axes`, `--no-labels`, `--background`, `--backend`, `--perspective`, `--grid`) into `ShadedRenderOptions`. */
  public static function parseShadedRenderOptions(flags:Map<String, String>):Result<ShadedRenderOptions, String> {
    var width:Null<Int> = null;
    final rawW = flags.get("width");
    if (rawW != null) {
      switch Int.parse(rawW) {
        case Ok(n) if (n >= 160 && n <= 4096): width = n;
        default: return Err('Invalid --width "$rawW" (expected integer 160..4096)');
      }
    }
    var height:Null<Int> = null;
    final rawH = flags.get("height");
    if (rawH != null) {
      switch Int.parse(rawH) {
        case Ok(n) if (n >= 120 && n <= 4096): height = n;
        default: return Err('Invalid --height "$rawH" (expected integer 120..4096)');
      }
    }
    var views:Null<Array<String>> = null;
    final rawViews = flags.get("views");
    if (rawViews != null && rawViews.trim() != "") {
      views = try ShadedMeshRenderer.parseViewList(rawViews);
    }
    var azimuthDeg:Null<Float> = null;
    final rawAz = flags.get("azimuth");
    if (rawAz != null) {
      switch Float.parse(rawAz) {
        case Ok(v) if (Math.isFinite(v)): azimuthDeg = v;
        default: return Err('Invalid --azimuth "$rawAz" (expected finite angle in degrees)');
      }
    }
    var elevationDeg:Null<Float> = null;
    final rawEl = flags.get("elevation");
    if (rawEl != null) {
      switch Float.parse(rawEl) {
        case Ok(v) if (Math.isFinite(v)): elevationDeg = v;
        default: return Err('Invalid --elevation "$rawEl" (expected finite angle in degrees)');
      }
    }
    var sectionAxis:Null<String> = null;
    final rawAxis = flags.get("section-axis");
    if (rawAxis != null && rawAxis.trim() != "") {
      final norm = rawAxis.trim().toLowerCase();
      switch norm {
        case "x", "y", "z", "-x", "-y", "-z": sectionAxis = norm;
        default: return Err('Invalid --section-axis "$rawAxis" (expected x, y, z, -x, -y, or -z)');
      }
    }
    var sectionOffsetMm:Null<Float> = null;
    final rawOffset = flags.get("section-offset");
    if (rawOffset != null) {
      switch Float.parse(rawOffset) {
        case Ok(v) if (Math.isFinite(v)): sectionOffsetMm = v;
        default: return Err('Invalid --section-offset "$rawOffset" (expected finite number in mm)');
      }
    }
    final showEdges:Null<Bool> = if (flags.exists("no-edges")) false else if (flags.exists("edges")) true else null;
    final showAxes:Null<Bool> = flags.exists("no-axes") ? false : null;
    final showLabels:Null<Bool> = flags.exists("no-labels") ? false : null;
    var background:Null<String> = null;
    final rawBg = flags.get("background");
    if (rawBg != null && rawBg.trim() != "") {
      final norm = rawBg.trim().toLowerCase();
      if (norm != "light" && norm != "dark") {
        return Err('Invalid --background "$rawBg" (expected "light" or "dark")');
      }
      background = norm;
    }
    var backend:Null<String> = null;
    final rawBackend = flags.get("backend");
    if (rawBackend != null && rawBackend.trim() != "") {
      final norm = rawBackend.trim().toLowerCase();
      if (norm != "auto" && norm != "gpu" && norm != "cpu") {
        return Err('Invalid --backend "$rawBackend" (expected "auto", "gpu", or "cpu")');
      }
      backend = norm;
    }
    final perspective:Null<Bool> = flags.exists("perspective") ? true : null;
    final showGrid:Null<Bool> = flags.exists("grid") ? true : null;
    return Ok({
      width: width,
      height: height,
      views: views,
      azimuthDeg: azimuthDeg,
      elevationDeg: elevationDeg,
      sectionAxis: sectionAxis,
      sectionOffsetMm: sectionOffsetMm,
      showEdges: showEdges,
      showAxes: showAxes,
      showLabels: showLabels,
      background: background,
      backend: backend,
      perspective: perspective,
      showGrid: showGrid
    });
  }

  /** Parse `--explode <0..1>` and `--explode-mode <radial|mate_axis>` CLI flags. */
  public static function parseExplodeOptions(flags:Map<String, String>):Result<{
    explode:Null<Float>,
    explodeMode:Null<String>
  }, String> {
    var explode:Null<Float> = null;
    final rawExplode = flags.get("explode");
    if (rawExplode != null && rawExplode.trim() != "") {
      switch Float.parse(rawExplode) {
        case Ok(v) if (Math.isFinite(v) && v >= 0.0 && v <= 1.0): explode = v;
        default: return Err('Invalid --explode "$rawExplode" (expected number between 0 and 1)');
      }
    }
    var explodeMode:Null<String> = null;
    final rawMode = flags.get("explode-mode");
    if (rawMode != null && rawMode.trim() != "") {
      final norm = rawMode.trim().toLowerCase();
      if (norm != "radial" && norm != "mate_axis") {
        return Err('Invalid --explode-mode "$rawMode" (expected "radial" or "mate_axis")');
      }
      explodeMode = norm;
    }
    return Ok({explode: explode, explodeMode: explodeMode});
  }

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
