package tests;

import app.Main.ReferenceEditorApp;
import app.Present;
import haxeon.platform.app.Runtime;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiKey;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import materia.project.CanonicalJson;

/** Repeated real Add-button input with hit paths, visibility and frame timings. */
@:access(app.Main.ReferenceEditorApp)
class SceneAddMenuDiagnostics {
  /** The hierarchy's Add button, by its accessible role and label. */
  static function isAdd(node:RenderNode):Bool
    return node.semantics != null && node.semantics.role == AccessibilityRole.Button && node.semantics.label == "Add";
  static function findAdd(root:RenderNode):Null<RenderNode> {
    if (isAdd(root)) return root;
    for (child in root.children) {
      final found = findAdd(child);
      if (found != null) return found;
    }
    return null;
  }
  static function isMenuItem(node:RenderNode):Bool
    return node.semantics != null && node.semantics.role == AccessibilityRole.MenuItem;
  static function hasMenuItem(node:RenderNode):Bool {
    if (isMenuItem(node)) return true;
    for (child in node.children) {
      if (hasMenuItem(child)) return true;
    }
    return false;
  }
  static function hasSemantics(node:RenderNode):Bool {
    if (node.semantics != null) return true;
    for (child in node.children) {
      if (hasSemantics(child)) return true;
    }
    return false;
  }
  static function menuCount(root:RenderNode):Int {
    var count = 0;
    root.walk(node -> {
      if (node.semantics != null && node.semantics.label == "Menu") count++;
    });
    return count;
  }
  /** Capture the real popup in an isolated temporary workspace, in either theme. */
  static function capture():Int {
    final options = haxeon.ui.host.UiHostOptions();
    final dark = std.process.Environment.arguments().contains("--dark");
    final output = "/tmp/materia-add-menu-" + (dark ? "dark-" : "light-") + std.process.Environment.id();
    std.fs.Files.createDirectory(output).unwrap();
    options.title = "Materia Add menu capture " + std.process.Environment.id();
    options.width = 1000;
    options.height = 650;
    var app:Null<ReferenceEditorApp> = null;
    var menuFrames = 0;
    var host:Null<haxeon.ui.host.UiHostContext> = null;
    options.onFrameRendered = () -> {
      final editor = app;
      if (editor == null) return;
      final root = editor.ui.root;
      if (root == null) return;
      if (editor.chrome.hierarchyAddVisible && menuCount(root) == 1) {
        // The host callback precedes presentation; let the first menu frame
        // reach the window before asking the window system for its pixels.
        menuFrames++;
        if (menuFrames < 2) {
          editor.invalidateView();
          return;
        }
        final screenshot = output + "/frame.png";
        if (!std.process.Command("import").args(["-window", options.title, screenshot]).status().unwrap()
          .succeeded()) {
          throw "Menu screenshot failed";
        }
        println("Menu screenshot: " + screenshot);
        final context = host;
        context?.requestClose();
        return;
      }
      final trigger = findAdd(root);
      if (trigger == null || trigger.resolved == null) return;
      final bounds = trigger.globalBounds();
      editor.chrome.hierarchyAddX = bounds.x;
      editor.chrome.hierarchyAddY = bounds.y + bounds.height + 4;
      editor.chrome.hierarchyAddVisible = true;
      editor.invalidateView();
    };
    haxeon.ui.host.UiHost.run(context -> {
      host = context;
      final editor = ReferenceEditorApp(context.fonts, output + "/workspace.json",
        dark ? haxeon.ui.theme.Theme.dark() : haxeon.ui.theme.Theme.light(), {hostContext: context, demo: true});
      editor.workspace.close("start");
      editor.workspace.activate("hierarchy");
      app = editor;
      return editor;
    }, options);
    return 0;
  }
  public static function main():Int {
    if (std.process.Environment.arguments().contains("--capture-menu")) return capture();
    final runtime = Runtime.start();
    var rootDir = std.fs.Files.workingDirectory().toString();
    while (!std.fs.Files.metadata(rootDir + "/app/src/Main.hx").isOk()) {
      rootDir =
        ({final _p = std.fs.Path.of(rootDir).parent();
      _p?.toString() ?? "";
      });
    }
    final fonts = FontCollection.create();
    fonts.add(rootDir + "/haxeon/packages/ui/assets/fonts/IBMPlexSans-Regular.ttf");
    final output = "/tmp/materia-add-menu-" + std.process.Environment.id();
    std.fs.Files.createDirectory(output).unwrap();
    final rows:Array<std.json.JsonValue> = [];
    for (size in [[1320.0, 900.0], [1000.0, 650.0], [1920.0, 1080.0]]) {
      final editor = ReferenceEditorApp(fonts, output + '/workspace-${size[0]}.json', null, {demo: true});
      editor.workspace.close("start");
      editor.workspace.activate("hierarchy");
      final frame = LayoutFrame(size[0], size[1]);
      var root = editor.submit(frame);
      final trigger = findAdd(root);
      if (trigger == null || trigger.resolved == null) throw "Missing Add trigger";
      final bounds = Present.of(trigger.resolved).clippedViewportBounds();
      final x = bounds.x + bounds.width / 2;
      final y = bounds.y + bounds.height / 2;
      // Repeated clicks on the same Add button with and without a frame between press/release.
      for (mode in ["repeat", "split-press", "escape-reopen", "burst"]) {
        editor.chrome.hierarchyAddVisible = false;
        editor.submit(frame);
        for (index in 0...8) {
          if (mode == "escape-reopen") {
            editor.ui.key(UiEventKind.KeyDown, UiKey.Escape);
            editor.submit(frame);
          }
          final before = editor.chrome.hierarchyAddVisible;
          final path = editor.ui.events.hitTestPath(x, y);
          final hits = [for (node in path) node.semantics?.label ?? node.styleType];
          final t0 = std.time.Clock.unixTime();
          editor.ui.pointerDown(x, y, 0);
          final t1 = std.time.Clock.unixTime();
          if (mode == "split-press") editor.submit(frame);
          final t2 = std.time.Clock.unixTime();
          editor.ui.pointerUp(x, y, 0);
          final t3 = std.time.Clock.unixTime();
          final submitted = mode != "burst" || index % 2 == 1;
          if (submitted) root = editor.submit(frame);
          final t4 = std.time.Clock.unixTime();
          final metrics = editor.ui.frameMetrics;
          final row = {
            size: size,
            mode: mode,
            index: index,
            x: x,
            y: y,
            hit: hits,
            before: before,
            after: editor.chrome.hierarchyAddVisible,
            menuCount: menuCount(root),
            reused: metrics?.reusedSubmission ?? false,
            downMs: (t1 - t0) * 1000,
            intermediateFrameMs: (t2 - t1) * 1000,
            upMs: (t3 - t2) * 1000,
            frameMs: (t4 - t3) * 1000,
            inputAndFrameMs: (t4 - t0) * 1000
          };
          if (submitted) {
            final expectedMenus = editor.chrome.hierarchyAddVisible ? 1 : 0;
            if (row.menuCount != expectedMenus) throw 'Popup/state mismatch at ${size[0]} / $mode / $index';
            if (editor.chrome.hierarchyAddVisible) {
              final labels:Array<String> = [];
              root.walk(node -> {
                if (node.semantics != null
                  && node.semantics.role == haxeon.ui.semantics.Semantics.AccessibilityRole.MenuItem) {
                  labels.push(Present.of(node.semantics.label));
                }
              });
              final expected = [
                "Rectangle",
                "New part",
                "Mounting plate",
                "L bracket",
                "Extrusion library…",
                "Stock simulation",
                "Worker",
                "Import STEP part…"
              ];
              if (labels.join("|") != expected.join("|")) throw "Unexpected creation menu: " + labels.join("|");
              var dividers = 0;
              // A divider is the unlabelled row between two of the menu's items.
              root.walk(node -> {
                final parent = node.parent;
                if (parent != null && !hasSemantics(node) && node.children.length == 1
                  && parent.children.any(hasMenuItem)) {
                  dividers++;
                  final line = node.children[0];
                  if (line.resolved == null || line.globalBounds().width < 100) throw "Menu divider collapsed";
                }
              });
              if (dividers != 2) throw "Expected two menu dividers";
            }
            if (!editor.chrome.hierarchyAddVisible) {
              final closedHit = editor.ui.events.hitTestPath(x, y);
              var reachesAdd = false;
              for (node in closedHit) {
                if (isAdd(node)) reachesAdd = true;
              }
              if (!reachesAdd) throw 'Dismissed menu still intercepts Add at ${size[0]} / $mode / $index';
            }
          }
          final recorded = CanonicalJson.toJsonValue(row);
          rows.push(recorded);
          println(std.json.Json.print(recorded));
        }
      }
      editor.dispose();
    }
    std.fs.Files.writeText(output + "/measurements.json",
      std.json.Json.print(CanonicalJson.toJsonValue(rows))).unwrap();
    println('Scene Add: ${rows.length} clicks passed; measurements: $output/measurements.json');
    fonts.dispose();
    runtime.dispose();
    return 0;
  }
}
