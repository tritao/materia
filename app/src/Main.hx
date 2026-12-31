package app.desktop;

import app.EditorApp;

import app.session.EditorLauncher;
import app.session.EditorSession;
import materia.project.JsonText;

/**
  Small executable driver for the shared reference-editor shell.

  The reusable UIKit desktop host owns the window, rendering, input, and
  diagnostics lifecycle; this executable only configures the editor.
 */
class Main {
  public static inline final DEFAULT_WINDOW_WIDTH:Int = EditorApp.DEFAULT_WINDOW_WIDTH;
  public static inline final DEFAULT_WINDOW_HEIGHT:Int = EditorApp.DEFAULT_WINDOW_HEIGHT;
  @:processWide("the one editor a development host keeps across reloads, on the editor's thread")
  static var liveEditor:Null<EditorApp>;
  @:processWide("the one session the development host drives, all from its own thread")
  static var liveSession:Null<EditorSession>;

  public static function start(arguments:String):Void {
    if (liveSession != null) throw Exception("Materia development session is already active");
    BuiltinWorkbenches.install();
    final values = JsonText.parse(arguments, "the live arguments").asList();
    if (values == null) throw Exception("Live arguments must be a JSON array");
    final parsed:Array<String> = [];
    for (value in values) {
      final text = value.asText();
      if (text == null) throw Exception("Live arguments must be strings");
      parsed.push(text);
    }
    liveSession = open(parsed);
  }

  public static function tick():Int {
    final current = liveSession;
    if (current == null) return 0;
    if (current.tick()) return 1;
    return 0;
  }

  public static function saveState():String {
    final editor = liveEditor;
    return editor == null ? "" : editor.liveState();
  }

  public static function restoreState(value:String):Void {
    final editor = liveEditor;
    if (editor != null && value != "") editor.restoreLiveState(value);
  }

  public static function close():Int {
    final current = liveSession;
    liveSession = null;
    liveEditor = null;
    return current == null ? 0 : current.close();
  }

  public static function main():Int {
    BuiltinWorkbenches.install();
    return EditorLauncher.main();
  }

  /** Open the same editor as main(), while letting an embedding host pump it. */
  public static function open(args:Array<String>):EditorSession {
    BuiltinWorkbenches.install();
    return EditorLauncher.open(args, null, editor -> liveEditor = editor);
  }
}
