package materia.mcp.server;

import materia.component.extensions.DocumentKindContribution;
import std.document.Document;
import std.fs.Files;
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
 * Pluggable headless CLI document handler (`check`, `inspect`, `render`, `export`) for one file format, run against a
 * `Session` the composition root opens.
 */
interface CliDocumentHandler<Session> {
  function id():String;
  /** Canonical open document kind ID (e.g. `"part"`, `"assembly"`, `"site"`, `"building"`, `"machining-job"`). */
  function documentKind():String return id();
  /** Dispatch priority (higher checked first). Defaults to `CliHandlerPriority.EXTENSION`. */
  function priority():Int return CliHandlerPriority.EXTENSION;
  function matches(path:String):Bool;
  /** Underlying `DocumentKindContribution` when adapted from one, else null. */
  function contribution():Null<DocumentKindContribution> return null;
  function check(args:CliDocumentArgs, _session:Session):Result<String, String>
    return Err('Unsupported file type for check: "${args.path}"');
  function inspect(args:CliDocumentArgs, _session:Session):Result<String, String>
    return Err('Unsupported file type for inspect: "${args.path}"');
  function render(args:CliDocumentArgs, _session:Session):Result<String, String>
    return Err('Unsupported file type for render: "${args.path}"');
  function exportDocument(args:CliDocumentArgs, _session:Session):Result<String, String>
    return Err('Unsupported file type for export: "${args.path}"');
}

/**
 * Generic CLI adapter wrapping any `DocumentKindContribution`, so open document kinds (`.policy.hxon`, etc.) gain `check`
 * and `inspect` without a handler per format. A composition root extends it to render or export the kinds it knows.
 */
class DocumentKindCliHandler<Session> implements CliDocumentHandler<Session> {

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

  public function check(args:CliDocumentArgs, _session:Session):Result<String, String> {
    final source = try Files.readText(args.path).mapErr(e -> 'Cannot read "${args.path}": ${e.describe()}');
    final res = try docContribution.check(args.path, source);
    final json = Json.print(JsonValue.Object(JsonObject.of([
      JsonField("kind", Text(res.kind)),
      JsonField("path", Text(args.path)),
      JsonField("valid", Bool(res.valid)),
      JsonField("summary", res.summary ?? Null),
      JsonField("errors", List([for (err in res.errors) Text(err)]))
    ])));
    return res.valid ? Ok(json) : Err(json);
  }

  public function inspect(args:CliDocumentArgs, _session:Session):Result<String, String> {
    final source = try Files.readText(args.path).mapErr(e -> 'Cannot read "${args.path}": ${e.describe()}');
    final value = try docContribution.inspect(args.path, source);
    return Ok(Json.print(value));
  }
}
