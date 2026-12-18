package app;

import std.Observable;

import haxeon.ui.Path;

import haxe.io.Path as PreferencesPath;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.settings.SettingsStore;
import sys.FileSystem;
import sys.io.File;
import std.json.JsonValue;

/**
 * Per-user settings kept beside the workspace layout, plus the recent-files list.
 *
 * The values live in a SettingsStore (see AppSettings for the definitions), so the
 * settings dialog edits the same values. A preferences.json written by earlier builds
 * is imported once, when no settings file exists yet, and left in place for them.
 */
class AppPreferences implements Observable {
  public static inline var MAX_RECENT:Int = 10;
  /** Samples per pixel for the 3D viewport's edges on a GPU that supports it. */
  public static inline var DEFAULT_ANTIALIASING:Int = haxeon.editor.ViewportLook.SampleCount;
  static inline var RECENT_STATE:String = "recent";

  public final store:SettingsStore;
  public var showStartPage(default, null):Bool;
  /** Samples per pixel for the 3D viewport; one means anti-aliasing is off. */
  public var antialiasing(get, never):Int;
  public var recent:Array<String> = [];
  final recentAvailability:Map<String, RecentAvailability> = new Map();

  public function new(file:String, ?legacyFile:String) {
    var imported = !FileSystem.exists(file) && legacyFile != null && FileSystem.exists(legacyFile);
    store = new SettingsStore(AppSettings.registry(), file);
    if (imported) importLegacy(legacyFile);
    showStartPage = store.getBool(AppSettings.SHOW_START_PAGE);
    store.onChanged(AppSettings.SHOW_START_PAGE, function(_) {
      showStartPage = store.getBool(AppSettings.SHOW_START_PAGE);
    });
    readRecent(store.getState(RECENT_STATE), recent);
  }

  public static function besideWorkspace(workspacePath:String):AppPreferences {
    var directory = PreferencesPath.directory(workspacePath);
    return new AppPreferences(
      PreferencesPath.join([directory, "settings.json"]),
      PreferencesPath.join([directory, "preferences.json"])
    );
  }

  function get_antialiasing():Int return store.getInt(AppSettings.ANTIALIASING);

  public function setShowStartPage(value:Bool):Void store.set(AppSettings.SHOW_START_PAGE, PropertyValue.Bool(value));

  /** Counts outside one to sixteen are refused and leave the saved choice alone. */
  public function setAntialiasing(value:Int):Void store.set(AppSettings.ANTIALIASING, PropertyValue.Int(value));

  /** Moves the path to the front of the recent list, dropping duplicates and the oldest entries. */
  public function addRecent(path:String):Void {
    if (path == null || path.length == 0) return;
    var absolute = FileSystem.exists(path) ? FileSystem.fullPath(path) : path;
    var next = recent.copy();
    next.remove(absolute);
    next.unshift(absolute);
    while (next.length > MAX_RECENT) next.pop();
    recent = next;
    store.setState(RECENT_STATE, recentState(next));
  }

  public function forgetRecent(path:String):Void {
    var next = recent.copy();
    if (next.remove(path)) {
      recent = next;
      store.setState(RECENT_STATE, recentState(next));
    }
  }

  /** File existence is external state; keep one tracked value per recent path. */
  public function recentExists(path:String):Bool {
    var state = recentAvailability.get(path);
    if (state == null) {
      state = new RecentAvailability(FileSystem.exists(path));
      recentAvailability.set(path, state);
    }
    return state.exists;
  }

  public function refreshRecentAvailability():Void {
    for (path in recent) {
      var state = recentAvailability.get(path);
      if (state != null) state.exists = FileSystem.exists(path);
    }
  }

  /** Copies the paths that are strings, up to the recent-list limit. */
  static function readRecent(stored:Null<JsonValue>, into:Array<String>):Void {
    var items = stored == null ? null : stored.asList();
    if (items == null) return;
    for (item in items) {
      var path = item.asText();
      if (path != null && into.length < MAX_RECENT) into.push(path);
    }
  }

  /** The recent list as the settings store keeps it. */
  static function recentState(paths:Array<String>):JsonValue
    return JsonValue.List([for (path in paths) JsonValue.Text(path)]);

  /** Copies the values earlier builds kept in preferences.json; unusable values are skipped. */
  function importLegacy(legacyFile:String):Void {
    var text:Null<String> = null;
    try text = File.getContent(legacyFile) catch (_:Dynamic) return;
    var data = text == null ? null : switch std.json.Json.parse(text) {
      case Ok(value): value.asObject();
      case Err(_): null;
    };
    if (data == null) return;
    store.batch(function() {
      if (data.bool("showStartPage") == false) setShowStartPage(false);
      // An earlier build wrote a whole number; anything else is skipped.
      var antialiasing = data.number("antialiasing");
      if (antialiasing != null && antialiasing == Math.ffloor(antialiasing) && Math.abs(antialiasing) < 1e9)
        setAntialiasing(Std.int(antialiasing));
      var paths:Array<String> = [];
      readRecent(data.field("recent"), paths);
      if (paths.length > 0) store.setState(RECENT_STATE, recentState(paths));
    }
    );
  }
}

private class RecentAvailability implements Observable {
  public var exists:Bool;
  public function new(exists:Bool) this.exists = exists;
}
