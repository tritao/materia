package app.core.ui;

import materia.project.FileAccess;
import std.Observable;

import haxeon.ui.Path;

import haxeon.ui.properties.PropertyValue;
import haxeon.ui.settings.SettingsRegistry;
import haxeon.ui.settings.SettingsStore;
import std.json.JsonValue;

/**
 * Per-user settings kept beside the workspace layout, plus the recent-files list.
 *
 * The values live in a SettingsStore (see AppSettings for the definitions), so the
 * settings dialog edits the same values.
 */
class AppPreferences implements Observable {
  public static inline final MAX_RECENT:Int = 10;
  /** Samples per pixel for the 3D viewport's edges on a GPU that supports it. */
  public static inline final DEFAULT_ANTIALIASING:Int = haxeon.editor.ViewportLook.SampleCount;
  static inline final RECENT_STATE:String = "recent";

  public final store:SettingsStore;
  public private(set) var showStartPage:Bool;
  /** Samples per pixel for the 3D viewport; one means anti-aliasing is off. */
  public var antialiasing:Int {
    get return store.getInt(AppSettings.ANTIALIASING);
  }
  public var recent:Array<String> = [];
  final recentAvailability:Map<String, RecentAvailability> = Map();

  public function new(file:String, ?registry:SettingsRegistry) {
    store = SettingsStore(registry ?? AppSettings.registry(), file);
    showStartPage = store.getBool(AppSettings.SHOW_START_PAGE);
    store.onChanged(AppSettings.SHOW_START_PAGE, _ -> {
      showStartPage = store.getBool(AppSettings.SHOW_START_PAGE);
    });
    readRecent(store.getState(RECENT_STATE), recent);
  }

  public static function besideWorkspace(workspacePath:String, ?registry:SettingsRegistry):AppPreferences {
    final directory = ({final _p = std.fs.Path.of(workspacePath).parent();
    _p?.toString() ?? "";
    });
    return AppPreferences(std.fs.Path.of(directory).join("settings.json").toString(), registry);
  }

  public function setShowStartPage(value:Bool):Void store.set(AppSettings.SHOW_START_PAGE, PropertyValue.Bool(value));

  /** Counts outside one to sixteen are refused and leave the saved choice alone. */
  public function setAntialiasing(value:Int):Void store.set(AppSettings.ANTIALIASING, PropertyValue.Int(value));

  /** Moves the path to the front of the recent list, dropping duplicates and the oldest entries. */
  public function addRecent(path:String):Void {
    if (path == null || path == "") return;
    final absolute = std.fs.Files.metadata(path).isOk() ? FileAccess.canonical(path).toString() : path;
    final next = recent.copy();
    next.remove(absolute);
    next.unshift(absolute);
    while (next.length > MAX_RECENT) next.pop();
    recent = next;
    store.setState(RECENT_STATE, recentState(next));
  }

  public function forgetRecent(path:String):Void {
    final next = recent.copy();
    if (next.remove(path)) {
      recent = next;
      store.setState(RECENT_STATE, recentState(next));
    }
  }

  /** File existence is external state; keep one tracked value per recent path. */
  public function recentExists(path:String):Bool {
    var state = recentAvailability.get(path);
    if (state == null) {
      state = RecentAvailability(std.fs.Files.metadata(path).isOk());
      recentAvailability.set(path, state);
    }
    return state.exists;
  }

  public function refreshRecentAvailability():Void {
    for (path in recent) {
      final state = recentAvailability.get(path);
      if (state != null) state.exists = std.fs.Files.metadata(path).isOk();
    }
  }

  /** Copies the paths that are strings, up to the recent-list limit. */
  static function readRecent(stored:Null<JsonValue>, into:Array<String>):Void {
    final items = stored?.asList();
    if (items == null) return;
    for (item in items) {
      final path = item.asText();
      if (path != null && into.length < MAX_RECENT) into.push(path);
    }
  }

  /** The recent list as the settings store keeps it. */
  static function recentState(paths:Array<String>):JsonValue
    return JsonValue.List([for (path in paths) JsonValue.Text(path)]);
}

private class RecentAvailability implements Observable {
  public var exists:Bool;
  public function new(exists:Bool) this.exists = exists;
}
