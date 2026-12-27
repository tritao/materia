import componentkit.commands.ExtensionCatalog.ExtensionCapability;
import projectkit.commands.DrawingCommandService.ExportDrawingRequest;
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

/** Capability carrying `CliDocumentHandler`s contributed by a `MateriaExtension` into `ExtensionCatalog`. */
class CliHandlerCapability implements ExtensionCapability {
  public final handlers:Array<CliDocumentHandler>;

  public function new(handlers:Array<CliDocumentHandler>) {
    this.handlers = handlers;
  }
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
