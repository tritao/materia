package app.core.project;

import std.bytes.Bytes;

/** Raw contents of a non-HXON document file passed to pluggable `FileDocumentOpener`s. */
struct FileOpenContext {
  public final session:DocumentSessionSurface;
  public final absolute:String;
  public final bytes:Bytes;

  /** The file's contents read as UTF-8 text. */
  public function text():String return bytes.toString();
}

/**
 * Pluggable opener for document files in formats other than `.hxon` and Materia scene JSON (for example
 * exchange formats owned by a domain kit). The sibling of `HxonDocumentOpener` for files matched by name.
 */
interface FileDocumentOpener {
  public function id():String;
  public function matches(path:String):Bool;
  public function open(context:FileOpenContext):Void;
}

/**
 * Domain-free registry dispatching document files to registered `FileDocumentOpener`s in priority
 * order: custom openers -> default openers.
 */
class FileDocumentOpenerRegistry {
  @:processWide("default file document openers registered at startup on the editor's thread")
  static var defaultOpeners:Array<FileDocumentOpener> = [];
  @:processWide("registered custom file document openers, configured at startup or in tests")
  static final customOpeners:Array<FileDocumentOpener> = [];

  /** Register a default opener (idempotent by `id()`). */
  public static function registerDefault(opener:FileDocumentOpener):Void {
    final key = opener.id();
    if (key == "") throw Exception("File document opener id must be non-empty");
    if (defaultOpeners.exists(existing -> existing.id() == key)) return;
    defaultOpeners = defaultOpeners.concat([opener]);
  }

  /** Unregister a default opener by id; returns true if removed. */
  public static function unregisterDefault(id:String):Bool {
    if (!defaultOpeners.exists(existing -> existing.id() == id)) return false;
    defaultOpeners = [for (existing in defaultOpeners) if (existing.id() != id) existing];
    return true;
  }

  /** Register an additional opener checked ahead of default openers. */
  public static function register(opener:FileDocumentOpener):Void customOpeners.push(opener);

  /** Clear dynamically registered custom openers (primarily for tests). */
  public static function resetCustom():Void customOpeners.truncate(0);

  /** Unified priority-ordered list of openers without repeated ids: custom openers -> default openers. */
  public static function openers():Array<FileDocumentOpener> {
    final out:Array<FileDocumentOpener> = [];
    for (opener in customOpeners.concat(defaultOpeners)) {
      final key = opener.id();
      if (!out.exists(existing -> existing.id() == key)) out.push(opener);
    }
    return out;
  }

  /** Whether a registered opener accepts the file name `path`. */
  public static function matches(path:String):Bool return openers().exists(opener -> opener.matches(path));

  /** Open `context` using the first matching opener. */
  public static function open(context:FileOpenContext):Void {
    final opener = openers().find(candidate -> candidate.matches(context.absolute));
    if (opener == null) throw Exception("Unsupported document file " + context.absolute);
    opener.open(context);
  }
}
