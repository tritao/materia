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
 * Domain-free registry dispatching `.hxon` design files to registered `HxonDocumentOpener`s in
 * priority order: custom openers -> extension document-kind openers -> default openers.
 */
class HxonDocumentOpenerRegistry {
  @:processWide("default HXON document openers registered at startup on the editor's thread")
  static var defaultOpeners:Array<HxonDocumentOpener> = [];
  @:processWide("registered custom HXON document openers, configured at startup or in tests")
  static final customOpeners:Array<HxonDocumentOpener> = [];
  @:processWide("extension catalog opener provider registered at startup on the editor's thread")
  static var extensionOpenersProvider:Null<() -> Array<HxonDocumentOpener>> = null;

  /** Register a default opener (idempotent by `id()`). */
  public static function registerDefault(opener:HxonDocumentOpener):Void {
    final key = opener.id();
    if (key == "") throw Exception("HXON document opener id must be non-empty");
    if (defaultOpeners.exists(existing -> existing.id() == key)) return;
    defaultOpeners = defaultOpeners.concat([opener]);
  }

  /** Unregister a default opener by id; returns true if removed. */
  public static function unregisterDefault(id:String):Bool {
    if (!defaultOpeners.exists(existing -> existing.id() == id)) return false;
    defaultOpeners = [for (existing in defaultOpeners) if (existing.id() != id) existing];
    return true;
  }

  /** Install the provider contributing extension-catalog document-kind openers. */
  public static function setExtensionOpenersProvider(escaping provider:Null<() -> Array<HxonDocumentOpener>>):Void
    extensionOpenersProvider = provider;

  /** Register an additional opener checked ahead of extension and default openers. */
  public static function register(opener:HxonDocumentOpener):Void customOpeners.push(opener);

  /** Clear dynamically registered custom openers (primarily for tests). */
  public static function resetCustom():Void customOpeners.truncate(0);

  /** Parse an HXON source and validate that it has exactly one root block. */
  public static function parseRoot(source:String):Result<{document:Document, rootKind:String}, String> {
    final parsed = switch Document.parse(source) {
      case Ok(document): document;
      case Err(problem): return Err('Could not read the design: ${problem.describe(source)}');
    };
    if (parsed.roots.length != 1) return Err("Expected one HXON document root");
    return Ok({document: parsed, rootKind: parsed.roots[0].kind});
  }

  /**
   * Unified priority-ordered list of HXON document openers:
   * custom openers -> extension document-kind openers -> default openers.
   */
  public static function openers():Array<HxonDocumentOpener> {
    final out:Array<HxonDocumentOpener> = [];
    final seen = Map<String, Bool>();
    function add(opener:HxonDocumentOpener):Void {
      final key = opener.id();
      if (seen.exists(key)) return;
      seen.set(key, true);
      out.push(opener);
    }
    for (opener in customOpeners) add(opener);
    final provider = extensionOpenersProvider;
    if (provider != null) {
      for (opener in provider()) add(opener);
    }
    for (opener in defaultOpeners) add(opener);
    return out;
  }

  /** Open `context` using the first matching opener from the unified registry. */
  public static function open(context:HxonOpenContext):Void {
    for (opener in openers()) {
      if (opener.matches(context)) {
        opener.open(context);
        return;
      }
    }
    throw Exception("Unsupported design document " + context.rootKind);
  }
}
