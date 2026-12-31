package app.desktop;

import app.EditorApp;

import app.chrome.ExampleCatalog;
import app.core.project.BrowserFileStorage.BrowserOpenedFile;
import app.core.project.SceneFileDialogs;
import app.project.BrowserExamples;
import app.project.BrowserFiles;
import materia.project.scene.PreparedSceneCaches;

import haxeon.ui.FontCollection.FontFamily;
import haxeon.ui.host.UiHost;
import haxeon.ui.host.UiHostOptions;
import haxeon.ui.host.UiHostOptions.UiFontAsset;
import haxeon.ui.theme.Theme;
import materia.project.CanonicalJson;
import std.StackTrace;
import std.collections.ReadonlyArray;

/**
 * Browser entry point for the reference editor. The page calls the exposed `configure`, then `main` once, which starts
 * the editor on the shared app loop; from each requestAnimationFrame tick it then calls `haxeon.platform.BrowserHost.tick`
 * and `tick`. The editor itself is the one `Main.open` hosts on the desktop.
 */
class MainWeb {
  @:processWide("the one editor of the page and its settings; a page runs on one thread")
  static final page = WebPage();

  /** Sets the initial canvas size in CSS pixels and the theme (0 = light, 1 = dark) before `main`. */
  @:expose public static function configure(canvasWidth:Int, canvasHeight:Int, theme:Int):Int {
    if (page.started || canvasWidth <= 0 || canvasHeight <= 0) return 1;
    page.width = canvasWidth;
    page.height = canvasHeight;
    page.darkTheme = theme == 1;
    return 0;
  }

  @:expose public static function main():Int {
    try {
      BuiltinWorkbenches.install();
      #if wasm
      // Files from earlier sessions first: the editor reads its settings and workspace while it starts.
      BrowserFiles.start();
      BrowserExamples.configure();
      var identity = MateriaWebFiles.materia_build_identity();
      if (identity.status != 0) throw "Browser build identity is unavailable";
      PreparedSceneCaches.configureBrowser(identity.data.toString());
      #end
      final options = UiHostOptions {title = "Materia", onFrameRendered = () -> {
        page.editor?.projectFrameRendered();
      }, width = page.width, height = page.height};
      // Fetched from the site beside the page (build.sh copies them into assets/).
      options.fonts = [
        UiFontAsset("IBMPlexSans-Regular", "assets/IBMPlexSans-Regular.ttf", FontFamily.Default),
        UiFontAsset("NotoEmoji-Regular", "assets/NotoEmoji-Regular.ttf", FontFamily.Emoji)
      ];
      options.onError = error -> record(error);
      page.started = true;
      UiHost.run(context -> {
        final files = SceneFileDialogs(context #if wasm, BrowserFiles.storage() #end);
        var created = EditorApp(context.fonts, null, page.darkTheme ? Theme.dark() : Theme.light(), {
          hostContext: context,
          files: files
        });
        if (created.preferences.showStartPage) created.showStartPage();
        #if wasm
        files.alsoPicked = paths -> created.rememberAlso(paths);
        // A page opened as `?example=ID` (the docs' "Open in Materia" links) starts loading that example.
        var launch = MateriaWebFiles.materia_launch_example();
        if (launch.status == 0) created.openExampleById(launch.data.toString());
        #end
        page.editor = created;
        return created;
      }, options);
      return 0;
    } catch (error:Exception) {
      record(error);
      return 1;
    }
  }

  /**
   * The editor's own work for one animation frame (background loads, simulation, file sync), after the page's
   * `BrowserHost.tick`: 1 while it runs, 0 before it starts, and -1 once it failed.
   */
  @:expose public static function tick():Int {
    final active = page.editor;
    if (active == null) return 0;
    try {
      active.tick();
      return 1;
    } catch (error:Exception) {
      record(error);
      return -1;
    }
  }

  /**
   * Opens the files that the page hands over, through the ordinary dirty-document and progress workflow: 0 once that has
   * started, 1 while the editor is busy, and 2 when the files cannot be read.
   */
  @:expose public static function openFiles():Int {
    #if wasm
    final app = page.editor;
    if (app == null || app.documents.blocked()) return 1;
    try {
      final files:Array<BrowserOpenedFile> = [];
      for (index in 0...MateriaWebFiles.materia_opened_count()) {
        final path = MateriaWebFiles.materia_opened_path(index);
        final content = MateriaWebFiles.materia_opened_content(index);
        if (path.status != 0 || content.status != 0) return 2;
        files.push(BrowserOpenedFile(path.data.toString(), content.data));
      }
      if (files.length == 0) return 2;
      // A cancelled prompt leaves the stored files as they were, and saving there first cannot overwrite the new ones.
      app.documents.requestOpenFiles(() -> {
        final tops = BrowserFiles.storeAll(files);
        app.rememberAlso(tops.slice(1));
        return tops[0];
      });
      return 0;
    } catch (error:Exception) {
      record(error);
      return 2;
    }
    #else
    return 1;
    #end
  }

  /** Commands whose availability the browser tests check. */
  static final REPORTED_COMMANDS:ReadonlyArray<String> = [
    "editor.new",
    "editor.undo",
    "editor.redo",
    "scene.create",
    "scene.delete",
    "sim.play",
    "sim.step",
    "sim.stop",
    "sim.reset"
  ];

  /**
   * Turns the open document's workbench at `index` of the report's `workbenches` on or off: 1 when it is on afterwards,
   * 0 when it is off, and -1 when there is none.
   */
  @:expose public static function toggleWorkbench(index:Int):Int {
    final app = page.editor;
    if (app == null) return -1;
    final benches = app.session.workbenches().all();
    if (index < 0 || index >= benches.length) return -1;
    final bench = benches[index];
    bench.setActive(!bench.active());
    app.invalidateView();
    return bench.active() ? 1 : 0;
  }

  /**
   * Prints one `materia-report` line of JSON to the page's console: the editor's mode, scene objects, command
   * availability, the document's workbenches and diagnostic state, and every visible widget with a style key or
   * accessibility label, with its accessibility role (haxeon.ui.semantics.Semantics.AccessibilityRole) and value and its
   * bounds in CSS pixels. Browser tests (`web/tools/tour.py`) find controls through it and check each step.
   */
  @:expose public static function report():Int {
    var app = page.editor;
    if (app == null) return 1;
    try {
      final widgets:Array<WidgetReport> = [];
      final root = app.ui.root;
      if (root != null) collectWidgets(root, widgets);
      var state:Null<std.json.JsonValue> = null;
      var stateError:Null<String> = null;
      try {
        state = app.diagnosticState();
      } catch (error:Exception) {
        stateError = '$error';
      }
      var stored:Array<String> = [];
      #if wasm
      stored = storedFiles("/");
      #end
      println("materia-report " + std.json.Json.print(CanonicalJson.toJsonValue({mode: app.mode.id,
        examples: [for (entry in ExampleCatalog.available()) entry.id],
        exampleFailure: app.startFailure,
        projectVariant: app.session.projectVariant,
        robotMotionCount: app.session.robotMotions.length,
        dynamicParts: [for (record in app.scene.records()) if (record.dynamicBody == true) record.id],
        simulationRunning: app.playback.isRunning(),
        simulationActive: app.playback.isActive(),
        simulationError: app.playback.errorMessage(),
        collisions: app.playback.collisionSummary(),
        mission: app.missionController.diagnosticProgress(),
        objects: [for (record in app.scene.records()) {
          id: record.id, label: record.label, type: record.type, x: record.x, y: record.y
        }],
        selected: app.scene.selectedId,
        commands: [for (id in REPORTED_COMMANDS) {
          id: id, enabled: commandEnabled(app, id)
        }],
        workbenches: [for (bench in app.session.workbenches().all()) {
          final about = bench.descriptor();
          {
            id: about.id,
            title: about.title,
            active: bench.active(),
            commands: about.commandIds.length,
            unregistered: about.commandIds.filter(id -> app.commands.get(id) == null)
          };
        }],
          state: state,
          stateError: stateError,
          files: stored,
          widgets: widgets})));
      return 0;
    } catch (error:Exception) {
      record(error);
      return 2;
    }
  }

  #if wasm
  /** Every file below `directory` in the guest's filesystem, which BrowserFiles keeps across page loads. */
  static function storedFiles(directory:String):Array<String> {
    var result:Array<String> = [];
    var names = std.fs.MemoryFileSystem.readDirectory(directory);
    if (names == null) return result;
    for (name in names) {
      var path = (directory == "/" ? "" : directory) + "/" + name;
      if (std.fs.MemoryFileSystem.isDirectory(path)) result = result.concat(storedFiles(path));
      else result.push(path);
    }
    return result;
  }
  #end

  static function commandEnabled(app:EditorApp, id:String):Bool {
    final command = app.commands.get(id);
    if (command == null) return false;
    return command.isEnabled();
  }

  static function collectWidgets(node:haxeon.ui.core.RenderNode, into:Array<WidgetReport>):Void {
    final resolved = node.resolved;
    final semantics = node.semantics;
    var label:Null<String> = null;
    var value:Null<String> = null;
    var role:Null<Int> = null;
    if (semantics != null) {
      label = semantics.label;
      value = node.accessibleValue();
      // The page reports NativeKit's role code, which the browser tests look up (tools/tour.py ROLES): the role is NativeKit's.
      role = semantics.role.rawValue;
    }
    if (resolved != null && (node.styleId != null || label != null)) {
      final bounds = resolved.clippedViewportBounds();
      if (bounds.width > 0 && bounds.height > 0) {
        into.push({
          key: node.styleId,
          label: label,
          role: role,
          value: value,
          x: bounds.x,
          y: bounds.y,
          width: bounds.width,
          height: bounds.height,
          enabled: node.enabled
        });
      }
    }
    for (child in node.children) collectWidgets(child, into);
  }

  /** Failures go to the page's console; `main` and `frame` also report them through their result. */
  static function record(error:Exception):Void {
    println("materia: " + '$error' + "\n" + StackTrace.toString(StackTrace.exceptionStack()));
  }
}

/** A visible widget in a `materia-report` line; its bounds are in CSS pixels. */
private typedef WidgetReport = {
  var key:Null<String>;
  var label:Null<String>;
  var role:Null<Int>;
  var value:Null<String>;
  var x:Float;
  var y:Float;
  var width:Float;
  var height:Float;
  var enabled:Bool;
}

/** What `configure` sets before the page's editor starts, and that editor. */
private class WebPage {
  public var width = 1280;
  public var height = 800;
  public var darkTheme = false;
  public var started = false;
  public var editor:Null<EditorApp>;

  public function new() {}
}
