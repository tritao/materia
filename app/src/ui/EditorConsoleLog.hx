package app.ui;

import haxeon.editor.TextDocument;
import std.Observable;

/** Console log buffer and transient status-bar failure state for `ReferenceEditorApp`. */
class EditorConsoleLog implements Observable {
  static inline final MAX_LOG_LINES:Int = 1000;

  public final logLines:Array<String> = [];
  // The console view edits nothing: it is a read-only text area over this document, so its text is
  // selectable and copyable. logLengths holds each entry's code-point length for trimming old lines.
  public final document:TextDocument = TextDocument("");
  @:unobservable final logLengths:Array<Int> = [];
  /** The last edit or command that failed, shown in the status bar until one succeeds or the selection moves on. */
  public var lastFailure:Null<String> = null;
  @:unobservable var lastFailureSelection:String = "";

  public function new() {}

  public function log(message:String):Void {
    logLines.push(message);
    final before = document.codepointCount;
    document.replace(before, before, "> " + message + "\n");
    logLengths.push(document.codepointCount - before);
    while (logLines.length > MAX_LOG_LINES) {
      logLines.shift();
      final dropped = logLengths.shift();
      if (dropped != null) document.replace(0, dropped, "");
    }
  }

  public function reportFailure(message:String, selectionKey:String):Void {
    log(message);
    lastFailure = message;
    lastFailureSelection = selectionKey;
  }

  public function clearFailure():Void lastFailure = null;

  public function clearFailureIfSelectionChanged(selectionKey:String):Void {
    if (lastFailure != null && selectionKey != lastFailureSelection) lastFailure = null;
  }

  public function ensureLogged(message:String):Void {
    if (logLines.length == 0 || logLines[logLines.length - 1] != message) log(message);
  }
}
