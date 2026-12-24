package app;

import materia.project.JsonText;


/** Short-call entry points for a development host that owns the loaded module. */
class DevEntry {
  @:processWide("the one session the development host drives, all from its own thread")
  static var session:Null<Main.EditorSession>;

  public static function main():Void {}

  public static function start(arguments:String):Void {
    if (session != null) throw "Materia development session is already active";
    var values = JsonText.parse(arguments, "the live arguments").asList();
    if (values == null) throw "Live arguments must be a JSON array";
    var parsed:Array<String> = [];
    for (value in values) {
      var text = value.asText();
      if (text == null) throw "Live arguments must be strings";
      parsed.push(text);
    }
    session = Main.open(parsed);
  }

  public static function tick():Int {
    var current = session;
    if (current == null) return 0;
    if (current.tick()) return 1;
    return 0;
  }

  public static function saveState():String return Main.liveState();

  public static function restoreState(value:String):Void Main.restoreLiveState(value);

  public static function close():Int {
    var current = session;
    session = null;
    Main.clearLiveEditor();
    return current == null ? 0 : current.close();
  }
}
