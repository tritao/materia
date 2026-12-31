package usability;

import app.EditorApp;
import app.core.workbench.EditorPluginBundle;
import app.viewport.EditorPerspectiveViewport;
import haxeon.platform.app.PlatformClock;
import haxeon.platform.event.EventPump;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.Rect;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.RenderNode.UiDirtyFlag;
import haxeon.ui.core.UiContext;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.semantics.Semantics.AccessibilityAction;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.semantics.Semantics.AccessibilityState;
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

/**
 * Drives the editor the way a person at the desk does: it reads the submitted frame, finds a control by its visible
 * name, and sends pointer, wheel and keyboard input to the UI. It never runs a command or sets editor state itself, so
 * a journey written with it fails when a control is missing, disabled, hidden or covered. The one thing it reads from
 * the editor to aim is the 3D view's camera, since a sketch is drawn there and has no controls of its own.
 */
@:access(app.EditorApp) @:access(app.viewport.EditorPerspectiveViewport) class UiDriver implements std.Disposable {
  static inline final FRAME_SECONDS = 1.0 / 60.0;
  /** Clicks are spaced this far apart, so two of them in a journey are never read as a double click. */
  static inline final CLICK_SPACING = 1.0;
  static inline final MAX_SETTLE_FRAMES = 60;
  /** How far one notch of the wheel scrolls; a long panel is scrolled by as many as it takes. */
  static inline final WHEEL_NOTCH = 60.0;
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
  final app:EditorApp;
  /** The context of `app`, which disposes of it. */
  @:borrowed final ui:UiContext;
  final recorder:Null<VisualRecorder>;
  var clock:Float;
  var cameraClock:Float;
  var boundCameraViewport:Null<EditorPerspectiveViewport> = null;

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
    ui.buildContext.environment.reducedMotion = true;
    clock = PlatformClock.now();
    cameraClock = std.time.Clock.unixTime();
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
  public function resize(width:Float, height:Float):RenderNode {
    final changed = Math.round(frame.width) != Math.round(width) || Math.round(frame.height) != Math.round(height);
    frame.setViewport(width, height);
    final root = settle();
    if (changed) {
      recorder?.onActionComplete(this, 'Resize window to ${Math.round(width)}x${Math.round(height)}', "resize");
    }
    return root;
  }

  /** Submits frames until the UI asks for no further build or layout. */
  public function settle():RenderNode {
    // Two frames at least: the first shows the input, the second what that frame's own build changed.
    var root = submit();
    root = submit();
    var frames = 2;
    while (ui.dirtyFlags.contains(UiDirtyFlag.NeedsLayout) && frames < MAX_SETTLE_FRAMES) {
      root = submit();
      frames++;
    }
    return root;
  }

  /** Keeps the editor running until `ready` accepts the shown tree; fails after `seconds` without it. */
  public function waitFor(description:String, ready:(RenderNode) -> Bool, seconds:Float = 20.0):RenderNode {
    final deadline = PlatformClock.now() + seconds;
    var root = submit();
    while (!ready(root)) {
      if (PlatformClock.now() > deadline)
        throw 'Waited $seconds s for $description; the window shows: ' + labels().join(" | ");
      std.time.Clock.sleep(0.002);
      root = submit();
    }
    return settle();
  }

  /** The tree last submitted. */
  public function tree():RenderNode {
    final current = ui.root;
    return current ?? submit();
  }

  // Finding controls

  /**
   * The control or text named `label`, preferring what a user would aim for: a visible control, then visible text,
   * then anything laid out out of sight. Null when the tree has none.
   */
  public function find(label:String, ?role:AccessibilityRole):Null<RenderNode>
    return findIn(tree(), label, role);

  /** `find` within one part of the window, such as a row or a panel. */
  public function findIn(scope:RenderNode, label:String, ?role:AccessibilityRole):Null<RenderNode> {
    var best:Null<RenderNode> = null;
    var bestRank = 0;
    scope.walk(node -> {
      final semantics = node.semantics;
      if (semantics == null || semantics.label != label || (role != null && semantics.role != role)) return;
      final rank = (onScreen(node) ? 2 : 0) + (isInteractive(node) ? 1 : 0) + 1;
      if (rank > bestRank) {
        best = node;
        bestRank = rank;
      }
    });
    return best;
  }

  /** Like `find`, but fails with the visible labels when there is no such control. */
  public function require(label:String, ?role:AccessibilityRole):RenderNode {
    final found = find(label, role);
    if (found == null) throw 'No ' + wanted(label, role) + '; the window shows: ' + labels().join(" | ");
    return found;
  }

  /** Whether a control or text named `label` is on screen. */
  public function visible(label:String, ?role:AccessibilityRole):Bool {
    final found = find(label, role);
    return found != null && onScreen(found);
  }

  /** Whether some visible text or control name contains `fragment`. */
  public function shows(fragment:String):Bool {
    for (label in labels()) {
      if (label.contains(fragment)) return true;
    }
    return false;
  }

  /** The names of everything on screen, in tree order, each once. */
  public function labels(?role:AccessibilityRole):Array<String> {
    final result:Array<String> = [];
    tree().walk(node -> {
      final semantics = node.semantics;
      if (semantics == null || (role != null && semantics.role != role) || !onScreen(node)) return;
      final label = semantics.label;
      if (label != null && label != "" && !result.contains(label)) result.push(label);
    });
    return result;
  }

  /** Whether the checkbox, tab or toggle named `label` is on: checked or selected. */
  public function isOn(label:String, ?role:AccessibilityRole):Bool {
    final semantics = require(label, role).semantics;
    return semantics != null && (semantics.states.contains(AccessibilityState.Checked)
      || semantics.states.contains(AccessibilityState.Selected));
  }

  /** What the field named `label` holds. */
  public function fieldValue(label:String):String {
    final value = require(label, AccessibilityRole.TextField).accessibleValue();
    return value ?? "";
  }

  public function enabled(label:String, ?role:AccessibilityRole):Bool
    return isEnabled(require(label, role));

  /** The row of the tree view that shows `label` as its text. */
  public function row(label:String):Null<RenderNode> {
    var result:Null<RenderNode> = null;
    tree().walk(node -> {
      final semantics = node.semantics;
      if (result == null && semantics != null && semantics.role == AccessibilityRole.TreeItem && onScreen(node)
        && findIn(node, label, AccessibilityRole.Text) != null) {
        result = node;
      }
    });
    return result;
  }

  public function requireRow(label:String):RenderNode {
    final found = row(label);
    if (found == null) throw 'No tree row shows "$label"; the window shows: ' + labels().join(" | ");
    return found;
  }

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
    replaceIn(revealed(() -> inspectorField(section, label)), text);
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
        && onScreen(node) && scrollViewport(node) == null) {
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
   * Clicks the open sketch at `x`, `y` in its own units, where the 3D view shows that point. It works without a GPU:
   * the view finds the point under the pointer from its camera. Dimension labels and constraint marks cannot be hit
   * this way, because the view only learns where they are by painting them. Two clicks at one place in quick succession
   * are a double click, which the view tells by the wall clock and not by `CLICK_SPACING`.
   */
  /** Clicks the open sketch at `x`, `y` in its own units, routed through `VisualRecorder` pointer glide and ripple. */
  public function clickSketch(x:Float, y:Float):RenderNode {
    final at = sketchPoint(x, y);
    return clickAt(at.x, at.y, 'Sketch ($x, $y)');
  }

  /** Glides the synthetic pointer to window coordinates `(x, y)`, clicks, settles, and notifies `VisualRecorder`. */
  public function clickAt(x:Float, y:Float, actionLabel:String = "", clickStyle:Int = 0):RenderNode {
    recorder?.onPointerGlide(this, x, y);
    clock += CLICK_SPACING;
    press({x: x, y: y}, 0, 0.0);
    final root = settle();
    recorder?.onClickComplete(this, x, y, actionLabel, clickStyle);
    return root;
  }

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

  // Pointer

  /** Clicks the visible control named `label`. */
  public function click(label:String, ?role:AccessibilityRole):RenderNode
    return clickNode(require(label, role));

  public function doubleClick(label:String, ?role:AccessibilityRole):RenderNode {
    final node = require(label, role);
    final at = target(node);
    recorder?.onPointerGlide(this, at.x, at.y);
    clock += CLICK_SPACING;
    press(at, 0, 0.0);
    press(at, 0, 0.1);
    final root = settle();
    recorder?.onClickComplete(this, at.x, at.y, 'Double-click ${describe(node)}', 2);
    return root;
  }

  public function rightClick(label:String, ?role:AccessibilityRole):RenderNode
    return rightClickNode(require(label, role));

  /** Rests the pointer over the control, as to read its tooltip. */
  public function hover(label:String, ?role:AccessibilityRole):RenderNode {
    final node = require(label, role);
    final at = target(node);
    recorder?.onPointerGlide(this, at.x, at.y);
    ui.pointerMove(at.x, at.y);
    final root = settle();
    recorder?.onActionComplete(this, 'Hover ${describe(node)}', "hover");
    return root;
  }

  public function clickNode(node:RenderNode):RenderNode return pressOnce(node, 0);

  public function rightClickNode(node:RenderNode):RenderNode return pressOnce(node, 1);

  /** Turns the wheel over the control; positive `deltaY` moves its content up. */
  public function scroll(label:String, deltaY:Float, ?role:AccessibilityRole):RenderNode {
    final at = target(require(label, role));
    return scrollAt(at.x, at.y, deltaY);
  }

  public function scrollAt(x:Float, y:Float, deltaY:Float):RenderNode {
    ui.pointerMove(x, y);
    ui.scroll(x, y, 0.0, deltaY);
    return settle();
  }

  /** Scrolls the panel holding `label` with the wheel until the control is on screen, and returns it. */
  public function reveal(label:String, ?role:AccessibilityRole):RenderNode
    return revealed(() -> require(label, role));

  /** Scrolls to the control `locate` finds, which is looked up again after every turn of the wheel. */
  function revealed(locate:() -> RenderNode):RenderNode {
    var node = locate();
    for (_ in 0...40) {
      final clip = scrollViewport(node);
      if (clip == null) return node;
      final bounds = node.viewportBounds();
      final above = bounds.y < clip.y;
      final below = bounds.y + bounds.height > clip.y + clip.height;
      if (!above && !below) return node;
      if (above && below && onScreen(node)) return node;
      final past = above ? clip.y - bounds.y : bounds.y + bounds.height - clip.y - clip.height;
      final turn = Math.fceil(past / WHEEL_NOTCH) * WHEEL_NOTCH;
      scrollAt(clip.x + clip.width / 2, clip.y + clip.height / 2, above ? -turn : turn);
      node = locate();
    }
    throw "Scrolling does not bring " + describe(node) + " on screen";
  }

  // Keyboard

  /** Presses and releases a key, sent to whatever holds the focus. */
  public function pressKey(key:UiKey, ?modifiers:UiModifier):RenderNode {
    final held:UiModifier = modifiers ?? UiModifier.empty();
    ui.key(UiEventKind.KeyDown, key, held);
    ui.key(UiEventKind.KeyUp, key, held);
    final root = settle();
    recorder?.onActionComplete(this, 'Key: ${formatShortcut(key, held)}', "key");
    return root;
  }

  /** Types into the focused control. */
  public function typeText(text:String):RenderNode {
    if (ui.focus.focusedId == null) throw 'Typing "$text" goes nowhere: no control has the focus';
    ui.text(UiEventKind.TextInput, text);
    final root = settle();
    recorder?.onActionComplete(this, 'Type "$text"', "type");
    return root;
  }

  static function formatShortcut(key:UiKey, modifiers:UiModifier):String {
    final parts:Array<String> = [];
    if (modifiers.contains(UiModifier.Control)) parts.push("Ctrl");
    if (modifiers.contains(UiModifier.Shift)) parts.push("Shift");
    if (modifiers.contains(UiModifier.Alt)) parts.push("Alt");
    parts.push('$key');
    return parts.join("+");
  }

  /** Clicks the field named `label` and types `text` over what it holds. */
  public function replaceText(label:String, text:String):RenderNode
    return replaceIn(reveal(label, AccessibilityRole.TextField), text);

  function replaceIn(field:RenderNode, text:String):RenderNode {
    clickNode(field);
    pressKey(UiKey.A, UiModifier.Control);
    return typeText(text);
  }

  // Reading nodes

  /** Whether part of `node` is drawn inside the window and its clip. */
  public function onScreen(node:RenderNode):Bool {
    if (!node.isLaidOut() || !node.isDrawn()) return false;
    final seen = shownBounds(node, frame);
    return seen.width > 0.0 && seen.height > 0.0;
  }

  /** The part of `node` inside its clip and the window. */
  public static function shownBounds(node:RenderNode, frame:LayoutFrame):Rect {
    final bounds = node.clippedViewportBounds();
    final left = Math.max(0.0, bounds.x);
    final top = Math.max(0.0, bounds.y);
    final right = Math.min(frame.width, bounds.x + bounds.width);
    final bottom = Math.min(frame.height, bounds.y + bounds.height);
    return Rect(left, top, Math.max(0.0, right - left), Math.max(0.0, bottom - top));
  }

  /** Whether `node` is a control: it takes the keyboard focus or offers an action. Scroll areas are not controls. */
  public static function isInteractive(node:RenderNode):Bool {
    final semantics = node.semantics;
    if (semantics == null) return node.focusable;
    final role = semantics.role;
    if (role == AccessibilityRole.ScrollArea || role == AccessibilityRole.Menu || role == AccessibilityRole.List
      || role == AccessibilityRole.Dialog || role == AccessibilityRole.Tree || role == AccessibilityRole.TabList
      || role == AccessibilityRole.Collection || role == AccessibilityRole.Grid) {
      return false;
    }
    if (node.focusable) return true;
    final actions = semantics.actions;
    return actions.contains(AccessibilityAction.Activate) || actions.contains(AccessibilityAction.Toggle)
      || actions.contains(AccessibilityAction.Select) || actions.contains(AccessibilityAction.SetValue)
      || actions.contains(AccessibilityAction.Increment) || actions.contains(AccessibilityAction.Expand);
  }

  /** Whether `node` and everything it is inside of accept input. */
  public static function isEnabled(node:RenderNode):Bool {
    var current:Null<RenderNode> = node;
    while (current != null) {
      final semantics = current.semantics;
      if (!current.enabled || (semantics != null && semantics.states.contains(AccessibilityState.Disabled)))
        return false;
      current = current.parent;
    }
    return true;
  }

  public static function describe(node:RenderNode):String {
    final semantics = node.semantics;
    if (semantics == null) {
      return node.text != "" ? 'text "${node.text}"'
        : "unnamed " + (node.styleType ?? "node");
    }
    final label = semantics.label;
    return roleName(semantics.role) + (label == null || label == "" ? " without a name" : ' "$label"');
  }

  public static function roleName(role:AccessibilityRole):String return switch role {
    case AccessibilityRole.Text: "text";
    case AccessibilityRole.Button: "button";
    case AccessibilityRole.Checkbox: "checkbox";
    case AccessibilityRole.Radio: "radio button";
    case AccessibilityRole.Switch: "switch";
    case AccessibilityRole.Slider: "slider";
    case AccessibilityRole.TextField: "text field";
    case AccessibilityRole.ComboBox: "combo box";
    case AccessibilityRole.Link: "link";
    case AccessibilityRole.Tab: "tab";
    case AccessibilityRole.MenuItem: "menu item";
    case AccessibilityRole.ListItem: "list item";
    case AccessibilityRole.TreeItem: "tree item";
    case AccessibilityRole.CollectionItem: "collection item";
    case AccessibilityRole.Cell: "cell";
    case AccessibilityRole.ColumnHeader: "column header";
    case AccessibilityRole.Separator: "separator";
    case AccessibilityRole.Dialog: "dialog";
    case AccessibilityRole.ScrollArea: "scroll area";
    case AccessibilityRole.Group: "group";
    case AccessibilityRole.Image: "image";
    case AccessibilityRole.TabList: "tab list";
    case AccessibilityRole.TabPanel: "panel";
    case AccessibilityRole.Menu: "menu";
    case AccessibilityRole.Tree: "tree";
    default: "control";
  };

  // Internals

  function pressOnce(node:RenderNode, button:Int):RenderNode {
    final at = target(node);
    recorder?.onPointerGlide(this, at.x, at.y);
    clock += CLICK_SPACING;
    press(at, button, 0.0);
    final root = settle();
    final verb = button == 1 ? "Right-click" : "Click";
    recorder?.onClickComplete(this, at.x, at.y, '$verb ${describe(node)}', button == 1 ? 1 : 0);
    return root;
  }

  /** Moves to the point and presses there, with a frame between the press and the release as in real use. */
  function press(at:{x:Float, y:Float}, button:Int, after:Float):Void {
    ui.pointerMove(at.x, at.y);
    submit();
    ui.pointerDown(at.x, at.y, button, UiModifier.empty(), 0, null, clock + after);
    submit();
    ui.pointerUp(at.x, at.y, button, UiModifier.empty(), 0, null, clock + after + 0.05);
  }

  /** Where a user aims to hit `node`; fails when it is out of sight, disabled or under something else. */
  function target(node:RenderNode):{x:Float, y:Float} {
    if (!onScreen(node)) throw describe(node) + " is not on screen";
    if (isInteractive(node) && !isEnabled(node)) throw describe(node) + " is disabled";
    final bounds = shownBounds(node, frame);
    final x = bounds.x + bounds.width / 2, y = bounds.y + bounds.height / 2;
    final path = ui.events.hitTestPath(x, y);
    for (hit in path) {
      if (hit == node || inside(hit, node)) return {x: x, y: y};
    }
    // Text takes no pointer of its own: the control it labels does.
    if (!isInteractive(node)) {
      for (hit in path) {
        if (isInteractive(hit) && inside(node, hit)) return {x: x, y: y};
      }
    }
    var over:Null<RenderNode> = null;
    for (hit in path) {
      if (hit.semantics != null) over = hit;
    }
    throw describe(node) + ' cannot be clicked at $x, $y: the pointer is over '
      + (over == null ? "nothing" : describe(over));
  }

  static function inside(node:RenderNode, container:RenderNode):Bool {
    var current:Null<RenderNode> = node;
    while (current != null) {
      if (current == container) return true;
      current = current.parent;
    }
    return false;
  }

  /** The window of the scroll area `node` moves in, or null when it does not scroll. */
  function scrollViewport(node:RenderNode):Null<Rect> {
    var current:Null<RenderNode> = node;
    while (current != null) {
      final parent = current.parent;
      if (current.scroll != null && parent != null) return shownBounds(parent, frame);
      current = parent;
    }
    return null;
  }

  static function wanted(label:String, role:Null<AccessibilityRole>):String
    return (role == null ? "control or text" : roleName(role)) + ' named "$label"';
}
