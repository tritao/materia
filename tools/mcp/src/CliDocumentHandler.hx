import componentkit.commands.BlueprintAssemblyExport;
import componentkit.commands.CamPostProcessor;
import componentkit.commands.DocumentKindContribution;
import componentkit.commands.ExtensionCatalog.ExtensionCapability;
import projectkit.commands.DrawingCommandService.ExportDrawingRequest;
import std.document.Document;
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
    return Err('render requires a .part.hxon path (got "${args.path}")');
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

  public static function writeTextFile(outPath:String, content:String):Result<Void, String> {
    final parent = Path.of(outPath).parent();
    if (parent != null && parent.toString() != "") {
      try BlueprintAssemblyExport.ensureDirectory(parent.toString());
    }
    return Files.writeAtomicText(outPath, content).mapErr(e -> 'Cannot write "$outPath": ${e.describe()}');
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
