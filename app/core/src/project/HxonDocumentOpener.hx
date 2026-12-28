package app.core.project;

import std.document.Document;

/**
 * Domain-free view of an owning design project passed to `HxonDocumentOpener`s when opening a
 * linked `.hxon` document.
 */
interface HxonProjectOwner {
  public function projectPath():String;
  public function rootLocation():Null<String>;
  public function openRoot(session:DocumentSessionSurface):Void;
}

/** Parsed HXON design document context passed to pluggable `HxonDocumentOpener`s. */
struct HxonOpenContext {
  public final session:DocumentSessionSurface;
  public final absolute:Null<String>;
  public final source:String;
  public final document:Document;
  public final rootKind:String;
  public final parts:Null<Map<String, String>>;
  public final owner:Null<HxonProjectOwner>;
  public final importBase:Null<String>;
}

/**
 * Pluggable opener for `.hxon` design documents (`Building`, `Site`, ADR-006 blueprint assemblies,
 * mechanical recipe assemblies, extension document kinds, and custom plugins).
 */
interface HxonDocumentOpener {
  public function id():String;
  public function matches(context:HxonOpenContext):Bool;
  public function open(context:HxonOpenContext):Void;
}

/**
 * Stateless parsing helpers for `.hxon` design files dispatched via `EditorPluginBundle`.
 */
class HxonDocumentOpenerRegistry {
  /** Parse an HXON source and validate that it has exactly one root block. */
  public static function parseRoot(source:String):Result<{document:Document, rootKind:String}, String> {
    final parsed = switch Document.parse(source) {
      case Ok(document): document;
      case Err(problem): return Err('Could not read the design: ${problem.describe(source)}');
    };
    if (parsed.roots.length != 1) return Err("Expected one HXON document root");
    return Ok({document: parsed, rootKind: parsed.roots[0].kind});
  }
}
