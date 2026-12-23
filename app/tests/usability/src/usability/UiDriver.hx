package usability;

import app.Main.ReferenceEditorApp;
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

/**
 * Drives the editor the way a person at the desk does: it reads the submitted frame, finds a control by its visible
 * name, and sends pointer, wheel and keyboard input to the UI. It never runs a command or sets editor state itself, so
 * a journey written with it fails when a control is missing, disabled, hidden or covered.
 */
class UiDriver {
  static inline var FRAME_SECONDS = 1.0 / 60.0;
  /** Clicks are spaced this far apart, so two of them in a journey are never read as a double click. */
  static inline var CLICK_SPACING = 1.0;
  static inline var MAX_SETTLE_FRAMES = 60;
  /** How the timeline names a feature: its number, label and kind. */
  static final STEP_NAME = std.regex.Regex.compile("^[0-9]+\\. .+ \\([A-Za-z]+\\)").unwrap();

  public final fonts:FontCollection;
  public final frame:LayoutFrame;
  /** The file the editor was opened with, or null when it started empty. */
  public final documentPath:Null<String>;
  final app:ReferenceEditorApp;
  final ui:UiContext;
  var clock:Float;

  /**
   * A new editor in a `width` by `height` window, with its workspace and preferences kept in `directory`, and showing
   * `document` when given. The 3D panel needs a `host`; without one it is a line of text.
   */
  public function new(fonts:FontCollection, directory:String, width:Float, height:Float, ?document:String,
      ?host:UiHostContext) {
    this.fonts = fonts;
    documentPath = document;
    frame = new LayoutFrame(width, height);
    frame.deltaSeconds = FRAME_SECONDS;
    app = new ReferenceEditorApp(fonts, directory + "/workspace.json", hostContext: host, projectPath: document);
    ui = app.context();
    ui.buildContext.environment.reducedMotion = true;
    clock = PlatformClock.now();
    settle();
  }

  /**
   * An editor showing a copy in `directory` of the part `example`, a path from the repository root, so that saving never
   * touches the example. `change` edits the copy's source before it is opened. The host has no window or GPU: the 3D
   * panel lays out its toolbar and the part's timeline and takes input, but draws no model.
   */
  public static function openPart(fonts:FontCollection, events:EventPump, directory:String, example:String,
      width:Float, height:Float, ?change:String->String):UiDriver {
    var source = std.fs.Files.readText(app.RepositoryFiles.resolve(example)).unwrap();
    var folder = std.fs.Files.canonical(directory).unwrap().toString();
    var copy = folder + "/" + std.fs.Path.of(example).name();
    std.fs.Files.writeText(copy, change == null ? source : change(source)).unwrap();
    return new UiDriver(fonts, directory, width, height, copy, UiHostContext.detached(fonts, events));
  }

  public function dispose():Void app.dispose();

  // Frames

  /** Advances the editor by one frame and returns the tree it shows. */
  public function submit():RenderNode {
    app.tick();
    return app.submit(frame);
  }

  /** Resizes the window and lets the layout settle. */
  public function resize(width:Float, height:Float):RenderNode {
    frame.setViewport(width, height);
    return settle();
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
  public function waitFor(description:String, ready:RenderNode->Bool, seconds:Float = 20.0):RenderNode {
    var deadline = PlatformClock.now() + seconds;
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
    var current = ui.root;
    return current == null ? submit() : current;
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
    var best:Null<RenderNode> = null, bestRank = 0;
    scope.walk(node -> {
      var semantics = node.semantics;
      if (semantics == null || semantics.label != label || (role != null && semantics.role != role)) return;
      var rank = (onScreen(node) ? 2 : 0) + (isInteractive(node) ? 1 : 0) + 1;
      if (rank > bestRank) {
        best = node;
        bestRank = rank;
      }
    });
    return best;
  }

  /** Like `find`, but fails with the visible labels when there is no such control. */
  public function require(label:String, ?role:AccessibilityRole):RenderNode {
    var found = find(label, role);
    if (found == null) throw 'No ' + wanted(label, role) + '; the window shows: ' + labels().join(" | ");
    return found;
  }

  /** Whether a control or text named `label` is on screen. */
  public function visible(label:String, ?role:AccessibilityRole):Bool {
    var found = find(label, role);
    return found != null && onScreen(found);
  }

  /** Whether some visible text or control name contains `fragment`. */
  public function shows(fragment:String):Bool {
    for (label in labels()) if (label.indexOf(fragment) >= 0) return true;
    return false;
  }

  /** The names of everything on screen, in tree order, each once. */
  public function labels(?role:AccessibilityRole):Array<String> {
    var result:Array<String> = [];
    tree().walk(node -> {
      var semantics = node.semantics;
      if (semantics == null || (role != null && semantics.role != role) || !onScreen(node)) return;
      var label = semantics.label;
      if (label != null && label != "" && result.indexOf(label) < 0) result.push(label);
    });
    return result;
  }

  /** Whether the checkbox, tab or toggle named `label` is on: checked or selected. */
  public function isOn(label:String, ?role:AccessibilityRole):Bool {
    var semantics = require(label, role).semantics;
    return semantics != null && (semantics.states.contains(AccessibilityState.Checked)
      || semantics.states.contains(AccessibilityState.Selected));
  }

  /** What the field named `label` holds. */
  public function fieldValue(label:String):String {
    var value = require(label, AccessibilityRole.TextField).accessibleValue();
    return value == null ? "" : value;
  }

  public function enabled(label:String, ?role:AccessibilityRole):Bool
    return isEnabled(require(label, role));

  /** The row of the tree view that shows `label` as its text. */
  public function row(label:String):Null<RenderNode> {
    var result:Null<RenderNode> = null;
    tree().walk(node -> {
      var semantics = node.semantics;
      if (result == null && semantics != null && semantics.role == AccessibilityRole.TreeItem && onScreen(node)
        && findIn(node, label, AccessibilityRole.Text) != null) result = node;
    });
    return result;
  }

  public function requireRow(label:String):RenderNode {
    var found = row(label);
    if (found == null) throw 'No tree row shows "$label"; the window shows: ' + labels().join(" | ");
    return found;
  }

  // Part documents

  /** The names of the tree rows on screen, from the top. */
  public function hierarchyRows():Array<String> {
    var result:Array<String> = [];
    tree().walk(node -> {
      var semantics = node.semantics;
      if (semantics == null || semantics.role != AccessibilityRole.TreeItem || !onScreen(node)) return;
      var label = semantics.label;
      result.push(label == null ? "" : label);
    });
    return result;
  }

  /** The timeline's feature buttons in order, named like "2. Body (extrude)"; empty when no timeline is shown. */
  public function timelineSteps():Array<String>
    return [for (label in labels(AccessibilityRole.Button)) if (STEP_NAME.isMatch(label)) label];

  /** The name of the timeline's feature `label`, whatever its number and state. */
  public function timelineStep(label:String):String {
    var found = [for (step in timelineSteps()) if (step.indexOf(". " + label + " (") > 0) step];
    if (found.length != 1) throw 'The timeline shows "$label" ${found.length} times: ' + timelineSteps().join(" | ");
    return found[0];
  }

  /** The Inspector's field `label` under the heading `section`; two sections may have fields of the same name. */
  public function inspectorField(section:String, label:String):RenderNode {
    var heading = require(section, AccessibilityRole.Button);
    var parent = heading.parent;
    if (parent != null) {
      var body = parent.children[parent.children.indexOf(heading) + 1];
      var field = body == null ? null : findIn(body, label, AccessibilityRole.TextField);
      if (field != null) return field;
    }
    throw 'The Inspector has no "$label" under "$section"; the window shows: ' + labels().join(" | ");
  }

  public function inspectorValue(section:String, label:String):String {
    var value = inspectorField(section, label).accessibleValue();
    return value == null ? "" : value;
  }

  /** Types `text` over an Inspector field and presses Enter. */
  public function editInspector(section:String, label:String, text:String):RenderNode {
    replaceIn(revealed(() -> inspectorField(section, label)), text);
    return pressKey(UiKey.Enter);
  }

  /** Whether the file bar marks the open document as having unsaved changes. */
  public function showsUnsaved():Bool return visible(documentPath + " *");

  /** The HXD source of the open part as last accepted, to compare in checks only. */
  public function partSource():String {
    var part = app.scene.part;
    if (part == null) throw "The open document is not a part";
    return part.current.source;
  }

  // Pointer

  /** Clicks the visible control named `label`. */
  public function click(label:String, ?role:AccessibilityRole):RenderNode
    return clickNode(require(label, role));

  public function doubleClick(label:String, ?role:AccessibilityRole):RenderNode {
    var at = target(require(label, role));
    clock += CLICK_SPACING;
    press(at, 0, 0.0);
    press(at, 0, 0.1);
    return settle();
  }

  public function rightClick(label:String, ?role:AccessibilityRole):RenderNode
    return rightClickNode(require(label, role));

  /** Rests the pointer over the control, as to read its tooltip. */
  public function hover(label:String, ?role:AccessibilityRole):RenderNode {
    var at = target(require(label, role));
    ui.pointerMove(at.x, at.y);
    return settle();
  }

  public function clickNode(node:RenderNode):RenderNode return pressOnce(node, 0);

  public function rightClickNode(node:RenderNode):RenderNode return pressOnce(node, 1);

  /** Turns the wheel over the control; positive `deltaY` moves its content up. */
  public function scroll(label:String, deltaY:Float, ?role:AccessibilityRole):RenderNode {
    var at = target(require(label, role));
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
  function revealed(locate:Void->RenderNode):RenderNode {
    var node = locate();
    for (_ in 0...40) {
      var clip = scrollViewport(node);
      if (clip == null) return node;
      var bounds = node.viewportBounds();
      var above = bounds.y < clip.y, below = bounds.y + bounds.height > clip.y + clip.height;
      if (!above && !below) return node;
      if (above && below && onScreen(node)) return node;
      scrollAt(clip.x + clip.width / 2, clip.y + clip.height / 2, above ? -60.0 : 60.0);
      node = locate();
    }
    throw "Scrolling does not bring " + describe(node) + " on screen";
  }

  // Keyboard

  /** Presses and releases a key, sent to whatever holds the focus. */
  public function pressKey(key:UiKey, ?modifiers:UiModifier):RenderNode {
    var held:UiModifier = modifiers == null ? UiModifier.empty() : modifiers;
    ui.key(UiEventKind.KeyDown, key, held);
    ui.key(UiEventKind.KeyUp, key, held);
    return settle();
  }

  /** Types into the focused control. */
  public function typeText(text:String):RenderNode {
    if (ui.focus.focusedId == null) throw 'Typing "$text" goes nowhere: no control has the focus';
    ui.text(UiEventKind.TextInput, text);
    return settle();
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
    var seen = shownBounds(node, frame);
    return seen.width > 0.0 && seen.height > 0.0;
  }

  /** The part of `node` inside its clip and the window. */
  public static function shownBounds(node:RenderNode, frame:LayoutFrame):Rect {
    var bounds = node.clippedViewportBounds();
    var left = Math.max(0.0, bounds.x), top = Math.max(0.0, bounds.y);
    var right = Math.min(frame.width, bounds.x + bounds.width);
    var bottom = Math.min(frame.height, bounds.y + bounds.height);
    return new Rect(left, top, Math.max(0.0, right - left), Math.max(0.0, bottom - top));
  }

  /** Whether `node` is a control: it takes the keyboard focus or offers an action. Scroll areas are not controls. */
  public static function isInteractive(node:RenderNode):Bool {
    var semantics = node.semantics;
    if (semantics == null) return node.focusable;
    var role = semantics.role;
    if (role == AccessibilityRole.ScrollArea || role == AccessibilityRole.Menu || role == AccessibilityRole.List
      || role == AccessibilityRole.Dialog || role == AccessibilityRole.Tree || role == AccessibilityRole.TabList
      || role == AccessibilityRole.Collection || role == AccessibilityRole.Grid) return false;
    if (node.focusable) return true;
    var actions = semantics.actions;
    return actions.contains(AccessibilityAction.Activate) || actions.contains(AccessibilityAction.Toggle)
      || actions.contains(AccessibilityAction.Select) || actions.contains(AccessibilityAction.SetValue)
      || actions.contains(AccessibilityAction.Increment) || actions.contains(AccessibilityAction.Expand);
  }

  /** Whether `node` and everything it is inside of accept input. */
  public static function isEnabled(node:RenderNode):Bool {
    var current:Null<RenderNode> = node;
    while (current != null) {
      var semantics = current.semantics;
      if (!current.enabled || (semantics != null && semantics.states.contains(AccessibilityState.Disabled)))
        return false;
      current = current.parent;
    }
    return true;
  }

  public static function describe(node:RenderNode):String {
    var semantics = node.semantics;
    if (semantics == null) return node.text != "" ? 'text "${node.text}"'
      : "unnamed " + (node.styleType == null ? "node" : node.styleType);
    var label = semantics.label;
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
    var at = target(node);
    clock += CLICK_SPACING;
    press(at, button, 0.0);
    return settle();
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
    var bounds = shownBounds(node, frame);
    var x = bounds.x + bounds.width / 2, y = bounds.y + bounds.height / 2;
    var path = ui.events.hitTestPath(x, y);
    for (hit in path) if (hit == node || inside(hit, node)) return {x: x, y: y};
    // Text takes no pointer of its own: the control it labels does.
    if (!isInteractive(node)) for (hit in path) if (isInteractive(hit) && inside(node, hit)) return {x: x, y: y};
    var over:Null<RenderNode> = null;
    for (hit in path) if (hit.semantics != null) over = hit;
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
      var parent = current.parent;
      if (current.scroll != null && parent != null) return shownBounds(parent, frame);
      current = parent;
    }
    return null;
  }

  static function wanted(label:String, role:Null<AccessibilityRole>):String
    return (role == null ? "control or text" : roleName(role)) + ' named "$label"';
}
