package app.core.project;

import std.bytes.Bytes;

/** A file that the user gave to the browser page. */
struct BrowserOpenedFile {
  /** Its name, after its folders when a folder was opened. */
  public final path:String;
  public final content:Bytes;
}

/**
 * Browser storage bridge for `SceneFileDialogs`. Implemented by the host application (`app.project.BrowserFiles`)
 * so `app-core` stays free of browser-host FFI and application-layer dependencies.
 */
interface BrowserFileStorage {
  public function pathFor(name:Null<String>):String;
  public function link(path:String, uri:String):Void;
  public function storeAll(files:Array<BrowserOpenedFile>):Array<String>;
}
