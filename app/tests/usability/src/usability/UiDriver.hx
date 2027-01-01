package usability;

import app.EditorApp;
import app.core.workbench.EditorPluginBundle;
import app.viewport.EditorPerspectiveViewport;
import haxeon.platform.event.EventPump;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.Rect;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.UiContext;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.testing.UiTestDriver;
import haxeon.ui.testing.UiTestDriver.UiDriverObserver;
import haxeon.ui.theme.Theme;
import materia.cad.ui.SceneCadAdapter;

/** Optional launch configuration for `UiDriver`. */
typedef UiDriverOptions = {
  final ?document:String;
  final ?host:UiHostContext;
  final ?demo:Bool;
  final ?theme:Theme;
  final ?recorder:VisualRecorder;
  final ?plugins:EditorPluginBundle;
}

/** Optional configuration for `UiDriver.openPart`. */
typedef OpenPartOptions = {
  final ?change:(String) -> String;
  final ?host:UiHostContext;
  final ?theme:Theme;
  final ?recorder:VisualRecorder;
}

private class RecorderObserver implements UiDriverObserver {
  public var driver:Null<UiDriver> = null;
  final recorder:VisualRecorder;

  public function new(recorder:VisualRecorder) this.recorder = recorder;

  public function onPointerGlide(targetX:Float, targetY:Float):Void {
    final target = driver;
    if (target != null) recorder.onPointerGlide(target, targetX, targetY);
  }

  public function onClickComplete(x:Float, y:Float, actionLabel:String, clickStyle:Int):Void {
    final target = driver;
    if (target != null) recorder.onClickComplete(target, x, y, actionLabel, clickStyle);
  }

  public function onKeyPress(key:UiKey, modifiers:UiModifier, actionLabel:String):Void {
    final target = driver;
    if (target != null) recorder.onActionComplete(target, actionLabel, "key");
  }

  public function onActionComplete(actionLabel:String, kind:String):Void {
    final target = driver;
    if (target != null) recorder.onActionComplete(target, actionLabel, kind);
  }
}

/**
 * Drives the editor the way a person at the desk does: it delegates generic accessibility-driven interaction to
 * `haxeon.ui.testing.UiTestDriver` and adds Materia-specific setup, Inspector, timeline, and 3D sketch helpers.
 */
@:access(app.EditorApp) @:access(app.viewport.EditorPerspectiveViewport) class UiDriver implements std.Disposable {
  static inline final FRAME_SECONDS = UiTestDriver.FRAME_SECONDS;
  /** Clicks are spaced this far apart, so two of them in a journey are never read as a double click. */
  static inline final CLICK_SPACING = UiTestDriver.CLICK_SPACING;
  /** The accessible name of the 3D view. */
  static inline final MODEL_VIEW = "Scene perspective GPU view";
  /** How the text over the 3D view that names the active sketch tool starts. */
  static inline final SKETCH_TOOL = "Sketch · ";
  /** How the heading of the Sketch panel's constraints starts; their number follows. */
  static inline final CONSTRAINT_LIST = "CONSTRAINT LIST (";
  /** How the timeline names a feature: its number, label and kind. */
  static final STEP_NAME = std.regex.Regex.compile("^[0-9]+\\. .+ \\([A-Za-z]+\\)").unwrap();

  public final frame:LayoutFrame;
  /** The file the editor was opened with, or null when it started empty. */
  public final documentPath:Null<String>;
  public var clock(get, set):Float;
  final app:EditorApp;
  /** The context of `app`, which disposes of it. */
  @:borrowed final ui:UiContext;
  final recorder:Null<VisualRecorder>;
  var inner:UiTestDriver;
  var cameraClock:Float;
  var boundCameraViewport:Null<EditorPerspectiveViewport> = null;

  function get_clock():Float return inner.clock;

  function set_clock(value:Float):Float return inner.clock = value;

  /**
   * A new editor in a `width` by `height` window, with its workspace and preferences kept in `directory`, and showing
   * `document` when given. The 3D panel needs a `host`; without one it is a line of text. With `demo` the editor opens
   * the sample scene, building and telemetry of `materia --demo`.
   */
  public function new(@:borrowed public final fonts:FontCollection, directory:String, width:Float, height:Float,
      ?options:UiDriverOptions) {
    final document = options?.document;
    documentPath = document;
    recorder = options?.recorder;
    frame = LayoutFrame(width, height);
    frame.deltaSeconds = FRAME_SECONDS;
    app = EditorApp(fonts, directory + "/workspace.json", options?.theme, {
      hostContext: options?.host,
      projectPath: document,
      demo: options?.demo ?? false,
      plugins: options?.plugins
    });
    ui = app.context();
    final observer:Null<RecorderObserver> = recorder == null ? null : RecorderObserver(recorder);
    inner = UiTestDriver(ui, frame, fonts, () -> submit(), observer);
    cameraClock = std.time.Clock.unixTime();
    if (observer != null) observer.driver = this;
    ensureCameraClock();
    settle();
  }

  /**
   * An editor showing a copy in `directory` of the part `example`, a path from the repository root, so that saving never
   * touches the example. `options.change` edits the copy's source before it is opened. When `options.host` is omitted, a
   * detached host is used (the 3D panel lays out its toolbar and timeline and takes input without drawing a model).
   */
  public static function openPart(fonts:FontCollection, events:EventPump, directory:String, example:String,
      width:Float, height:Float, ?options:OpenPartOptions):UiDriver {
    final source = std.fs.Files.readText(materia.project.scene.RepositoryFiles.resolve(example)).unwrap();
    final folder = std.fs.Files.canonical(directory).unwrap().toString();
    final copy = folder + "/" + std.fs.Path.of(example).name();
    final change = options?.change;
    std.fs.Files.writeText(copy, change == null ? source : change(source)).unwrap();
    return UiDriver(fonts, directory, width, height, {
      document: copy,
      host: options?.host ?? UiHostContext.detached(fonts, events),
      demo: false,
      theme: options?.theme,
      recorder: options?.recorder
    });
  }

  /**
   * Opens the saved scene at `path` in the active tab, as choosing it in Open does. The system's file dialog has no
   * window here, so this stands in for the dialog's answer.
   */
  public function openFile(path:String):RenderNode {
    app.documents.requestOpenPath(path);
    return settle();
  }

  public function dispose():Void app.dispose();

  // Frames

  /** Current text in the editor console buffer, regardless of whether the Console dock panel is open. */
  public function consoleText():String return app.console.document.text;

  function ensureCameraClock():Void {
    final vp = app.perspectiveViewport;
    if (vp == null || vp == boundCameraViewport) return;
    final wall = std.time.Clock.unixTime();
    if (cameraClock < wall) cameraClock = wall;
    boundCameraViewport = vp;
    vp.setCameraClock(() -> cameraClock);
  }

  /** Advances the editor by one frame and returns the tree it shows. */
  public function submit():RenderNode {
    ensureCameraClock();
    app.tick();
    final root = app.submit(frame);
    ensureCameraClock();
    return root;
  }

  /** Advances the deterministic 3D camera transition clock by `deltaSeconds` and submits one frame. */
  public function advanceCameraClock(deltaSeconds:Float):RenderNode {
    ensureCameraClock();
    cameraClock += deltaSeconds;
    return submit();
  }

  /** Resizes the window and lets the layout settle. */
  public function resize(width:Float, height:Float):RenderNode return inner.resize(width, height);

  /** Submits frames until the UI asks for no further build or layout. */
  public function settle():RenderNode return inner.settle();

  /** Keeps the editor running until `ready` accepts the shown tree; fails after `seconds` without it. */
  public function waitFor(description:String, ready:(RenderNode) -> Bool, seconds:Float = 20.0):RenderNode
    return inner.waitFor(description, ready, seconds);

  /** The tree last submitted. */
  public function tree():RenderNode return inner.tree();

  // Finding controls

  public function find(label:String, ?role:AccessibilityRole):Null<RenderNode> return inner.find(label, role);

  public function findIn(scope:RenderNode, label:String, ?role:AccessibilityRole):Null<RenderNode>
    return inner.findIn(scope, label, role);

  public function require(label:String, ?role:AccessibilityRole):RenderNode return inner.require(label, role);

  public function visible(label:String, ?role:AccessibilityRole):Bool return inner.visible(label, role);

  public function shows(fragment:String):Bool return inner.shows(fragment);

  public function labels(?role:AccessibilityRole):Array<String> return inner.labels(role);

  public function isOn(label:String, ?role:AccessibilityRole):Bool return inner.isOn(label, role);

  public function fieldValue(label:String):String return inner.fieldValue(label);

  public function enabled(label:String, ?role:AccessibilityRole):Bool return inner.enabled(label, role);

  public function row(label:String):Null<RenderNode> return inner.row(label);

  public function requireRow(label:String):RenderNode return inner.requireRow(label);

  // Part documents

  /** The names of the tree rows on screen, from the top. */
  public function hierarchyRows():Array<String> {
    final result:Array<String> = [];
    tree().walk(node -> {
      final semantics = node.semantics;
      if (semantics == null || semantics.role != AccessibilityRole.TreeItem || !onScreen(node)) return;
      final label = semantics.label;
      result.push(label ?? "");
    });
    return result;
  }

  /** The timeline's feature buttons in order, named like "2. Body (extrude)"; empty when no timeline is shown. */
  public function timelineSteps():Array<String>
    return [for (label in labels(AccessibilityRole.Button)) if (STEP_NAME.isMatch(label)) label];

  /** The name of the timeline's feature `label`, whatever its number and state. */
  public function timelineStep(label:String):String {
    final found = [for (step in timelineSteps()) if ((step.splitOnce(". " + label + " (")?.before ?? "") != "") step];
    if (found.length != 1) throw 'The timeline shows "$label" ${found.length} times: ' + timelineSteps().join(" | ");
    return found[0];
  }

  /** The Inspector's field `label` under the heading `section`; two sections may have fields of the same name. */
  public function inspectorField(section:String, label:String):RenderNode {
    final heading = require(section, AccessibilityRole.Button);
    final parent = heading.parent;
    if (parent != null) {
      final body = parent.children[parent.children.indexOf(heading) + 1];
      final field = body == null ? null : findIn(body, label, AccessibilityRole.TextField);
      if (field != null) return field;
    }
    throw 'The Inspector has no "$label" under "$section"; the window shows: ' + labels().join(" | ");
  }

  public function inspectorValue(section:String, label:String):String {
    final value = inspectorField(section, label).accessibleValue();
    return value ?? "";
  }

  /** Types `text` over an Inspector field and presses Enter. */
  public function editInspector(section:String, label:String, text:String):RenderNode {
    inner.replaceIn(inner.revealed(() -> inspectorField(section, label)), text);
    return pressKey(UiKey.Enter);
  }

  /** Whether the file bar marks the open document as having unsaved changes. */
  public function showsUnsaved():Bool {
    final path = documentPath;
    return path != null
      && visible(app.chrome.DocumentTabBar.compactPath(path) + " (unsaved)", AccessibilityRole.Button);
  }

  /** The HXON source of the open part as last accepted, to compare in checks only. */
  public function partSource():String {
    final part = SceneCadAdapter.of(app.scene).part;
    if (part == null) throw "The open document is not a part";
    return part.current.source;
  }

  /** Selects the timeline's feature `label`, unless it is selected already: another click would let go of it. */
  public function selectStep(label:String):RenderNode {
    final step = timelineStep(label);
    return isOn(step, AccessibilityRole.Button) ? tree() : click(step, AccessibilityRole.Button);
  }

  /** Opens the form of the feature `label` from PART TOOLS. */
  public function openFeatureForm(label:String):RenderNode {
    selectStep(label);
    clickNode(reveal("Edit feature", AccessibilityRole.Button));
    if (!editsFeature(label)) throw 'Edit feature does not open "$label"; the window shows: ' + labels().join(" | ");
    return tree();
  }

  /** Whether PART TOOLS shows the form of the feature `label`. */
  public function editsFeature(label:String):Bool return find("EDIT • " + label, AccessibilityRole.Text) != null;

  // Sketches

  /** Opens the part's active sketch from PART TOOLS, and leaves the Sketch panel in front as the editor does. */
  public function openSketch():RenderNode {
    clickNode(reveal("Edit sketch", AccessibilityRole.Button));
    if (!sketching()) throw "Edit sketch does not open the sketch; the window shows: " + labels().join(" | ");
    return tree();
  }

  /** Whether a sketch is open: the 3D view names its tool, and the Sketch panel has a tab. */
  public function sketching():Bool return sketchToolText() != null && visible("Sketch", AccessibilityRole.Tab);

  /** The tools offered over the 3D view, in order. The Sketch panel has buttons of the same names, left out here. */
  public function sketchTools():Array<String> {
    var strip = sketchTool("Select").parent;
    while (strip != null && findIn(strip, "Line", AccessibilityRole.Button) == null) strip = strip.parent;
    final result:Array<String> = [];
    if (strip != null) {
      strip.walk(node -> {
        final semantics = node.semantics;
        if (semantics == null || semantics.role != AccessibilityRole.Button || !onScreen(node)) return;
        final label = semantics.label;
        if (label != null) result.push(label);
      });
    }
    return result;
  }

  /** The button over the 3D view for the sketch tool `label`. It does not scroll, as the Sketch panel's does. */
  public function sketchTool(label:String):RenderNode {
    var result:Null<RenderNode> = null;
    tree().walk(node -> {
      final semantics = node.semantics;
      if (result == null && semantics != null && semantics.role == AccessibilityRole.Button && semantics.label == label
        && onScreen(node) && inner.scrollViewport(node) == null) {
        result = node;
      }
    });
    if (result == null) throw 'The 3D view offers no sketch tool "$label"; the window shows: ' + labels().join(" | ");
    return result;
  }

  /** The sketch tool in use, such as "select", as the 3D view names it. */
  public function activeSketchTool():String return sketchCorner()[0].removePrefix(SKETCH_TOOL);

  /** What the 3D view says of the solver, such as "Fully defined", "2 degrees of freedom" or "Redundant constraints". */
  public function sketchStatus():String return sketchCorner()[1];

  /** What the 3D view adds beside Apply and Cancel: why the sketch was refused, and what the tool asks for next. */
  public function sketchHints():Array<String> return sketchCorner().slice(2);

  /** The texts beside Apply over the 3D view, without those of the buttons. */
  function sketchCorner():Array<String> {
    final tool = sketchToolText();
    if (tool == null) throw "No sketch is open; the window shows: " + labels().join(" | ");
    var corner = tool.parent;
    while (corner != null && findIn(corner, "Apply", AccessibilityRole.Button) == null) corner = corner.parent;
    if (corner == null) throw "The open sketch has no Apply beside its tool";
    final within:RenderNode = corner;
    final result:Array<String> = [];
    within.walk(node -> {
      final semantics = node.semantics;
      if (semantics == null || semantics.role != AccessibilityRole.Text || !onScreen(node)) return;
      final label = semantics.label;
      if (label != null && label != "" && !insideButton(node)) result.push(label);
    });
    if (result.length < 2) throw "The open sketch does not say where its solver stands: " + result.join(" | ");
    return result;
  }

  function sketchToolText():Null<RenderNode> {
    for (label in labels(AccessibilityRole.Text)) {
      if (label.startsWith(SKETCH_TOOL)) return find(label, AccessibilityRole.Text);
    }
    return null;
  }

  static function insideButton(node:RenderNode):Bool {
    var current = node.parent;
    while (current != null) {
      final semantics = current.semantics;
      if (semantics != null && semantics.role == AccessibilityRole.Button) return true;
      current = current.parent;
    }
    return false;
  }

  /**
   * The rows of the Sketch panel's constraint list from the top, such as "Reach · distance = 60", with those scrolled
   * out of sight. The panel must be in front. Fails when the number in the heading is not the number of rows.
   */
  public function sketchConstraints():Array<String> {
    var heading:Null<RenderNode> = null;
    tree().walk(node -> {
      final semantics = node.semantics;
      if (semantics == null || semantics.role != AccessibilityRole.Button) return;
      final label = semantics.label;
      if (label != null && label.startsWith(CONSTRAINT_LIST)) heading = node;
    });
    final top = heading;
    if (top == null) throw "The Sketch panel lists no constraints; the window shows: " + labels().join(" | ");
    var panel:RenderNode = top;
    while (panel.scroll == null) {
      final parent = panel.parent;
      if (parent == null) throw "The constraint list is not in a scrolling panel";
      panel = parent;
    }
    final result:Array<String> = [];
    var below = false;
    panel.walk(node -> {
      if (node == top) {
        below = true;
        return;
      }
      final semantics = node.semantics;
      if (!below || semantics == null || semantics.role != AccessibilityRole.Button) return;
      final label = semantics.label;
      if (label != null && !label.startsWith("Delete ")) result.push(label);
    });
    final title = describe(top);
    if (!title.contains(CONSTRAINT_LIST + result.length + ")"))
      throw title + ' is over ${result.length} rows: ' + result.join(" | ");
    return result;
  }

  /**
   * Clicks the open sketch at `x`, `y` in its own units, routed through `VisualRecorder` pointer glide and ripple,
   * where the 3D view shows that point.
   */
  public function clickSketch(x:Float, y:Float):RenderNode {
    final at = sketchPoint(x, y);
    return clickAt(at.x, at.y, 'Sketch ($x, $y)');
  }

  /** Glides the synthetic pointer to window coordinates `(x, y)`, clicks, settles, and notifies `VisualRecorder`. */
  public function clickAt(x:Float, y:Float, actionLabel:String = "", clickStyle:Int = 0):RenderNode
    return inner.clickAt(x, y, actionLabel, clickStyle);

  /** True while the 3D viewport camera is mid-transition. */
  public function cameraAnimating():Bool {
    ensureCameraClock();
    final viewport = app.perspectiveViewport;
    if (viewport == null) return false;
    final view:EditorPerspectiveViewport = viewport;
    return view.cameraAnimating();
  }

  /** Advances the deterministic camera clock until any active 3D viewport transition finishes and the UI settles. */
  public function settleCamera():Void {
    ensureCameraClock();
    var steps = 0;
    while (cameraAnimating() && steps < 100) {
      advanceCameraClock(0.05);
      steps++;
    }
    if (steps > 0) settle();
  }

  /** Where in the window the open sketch's point is; fails when it is out of sight or under a control. */
  function sketchPoint(x:Float, y:Float):{x:Float, y:Float} {
    final viewport = app.perspectiveViewport;
    if (viewport == null) throw "The editor has no 3D view: open it with a host";
    final view:EditorPerspectiveViewport = viewport;
    settleCamera();
    final space = SceneCadAdapter.of(app.scene).sketchSpace();
    if (space == null) throw "No sketch is open to click in";
    final node = require(MODEL_VIEW, AccessibilityRole.Image);
    final bounds = node.viewportBounds();
    final world = space.toWorld(x, y);
    final point = view.camera.project(world.x, world.y, world.z, bounds.width, bounds.height);
    if (point == null) throw 'The sketch point $x, $y is behind the view';
    final at = {x: bounds.x + point.x, y: bounds.y + point.y};
    final shown = shownBounds(node, frame);
    if (at.x < shown.x || at.y < shown.y || at.x >= shown.x + shown.width || at.y >= shown.y + shown.height)
      throw 'The sketch point $x, $y is outside the 3D view';
    var over:Null<RenderNode> = null;
    for (hit in ui.events.hitTestPath(at.x, at.y)) {
      if (hit.semantics != null) over = hit;
    }
    if (over != node) throw 'The sketch point $x, $y is under ' + (over == null ? "nothing" : describe(over));
    return at;
  }

  // Pointer (delegated to `UiTestDriver`)

  public function click(label:String, ?role:AccessibilityRole):RenderNode return inner.click(label, role);

  public function doubleClick(label:String, ?role:AccessibilityRole):RenderNode return inner.doubleClick(label, role);

  public function rightClick(label:String, ?role:AccessibilityRole):RenderNode return inner.rightClick(label, role);

  public function hover(label:String, ?role:AccessibilityRole):RenderNode return inner.hover(label, role);

  public function clickNode(node:RenderNode):RenderNode return inner.clickNode(node);

  public function rightClickNode(node:RenderNode):RenderNode return inner.rightClickNode(node);

  public function press(at:{x:Float, y:Float}, button:Int, after:Float):Void return inner.press(at, button, after);

  public function drag(fromX:Float, fromY:Float, toX:Float, toY:Float, steps:Int = 8, button:Int = 0):RenderNode
    return inner.drag(fromX, fromY, toX, toY, steps, button);

  public function scroll(label:String, deltaY:Float, ?role:AccessibilityRole):RenderNode
    return inner.scroll(label, deltaY, role);

  public function scrollAt(x:Float, y:Float, deltaY:Float):RenderNode return inner.scrollAt(x, y, deltaY);

  public function reveal(label:String, ?role:AccessibilityRole):RenderNode return inner.reveal(label, role);

  // Keyboard (delegated to `UiTestDriver`)

  public function pressKey(key:UiKey, ?modifiers:UiModifier):RenderNode return inner.pressKey(key, modifiers);

  public function typeText(text:String):RenderNode return inner.typeText(text);

  public function replaceText(label:String, text:String):RenderNode return inner.replaceText(label, text);

  public function replaceIn(field:RenderNode, text:String):RenderNode return inner.replaceIn(field, text);

  public function scrollViewport(node:RenderNode):Null<Rect> return inner.scrollViewport(node);

  // Reading nodes (delegated to `UiTestDriver`)

  public function onScreen(node:RenderNode):Bool return inner.onScreen(node);

  public static function shownBounds(node:RenderNode, frame:LayoutFrame):Rect
    return UiTestDriver.shownBounds(node, frame);

  public static function isInteractive(node:RenderNode):Bool return UiTestDriver.isInteractive(node);

  public static function isEnabled(node:RenderNode):Bool return UiTestDriver.isEnabled(node);

  public static function describe(node:RenderNode):String return UiTestDriver.describe(node);

  public static function roleName(role:AccessibilityRole):String return UiTestDriver.roleName(role);
}
