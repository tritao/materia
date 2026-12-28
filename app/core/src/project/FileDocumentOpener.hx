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
