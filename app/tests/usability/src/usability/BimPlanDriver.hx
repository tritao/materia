package usability;

import haxeon.ui.core.RenderNode;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import materia.bim.core.Storey;
import materia.bim.ui.ArchitectureSession;
import materia.bim.ui.FloorPlanEdit.PlanFrame;

/**
 * What the building journeys share: a building opened from a copy of an example, the mouse on its floor plan, the
 * ribbon's tools and the Inspector's lists. The plan is one picture without a control for each element, so its camera is
 * read to aim, as `UiDriver.clickSketch` does in the 3D view.
 */
@:access(usability.UsabilitySuite) @:access(usability.UiDriver) @:access(app.EditorApp)
class BimPlanDriver {
  public static inline final PLAN = "2D floor plan";
  /** The strip below the drawing that holds the plan's caption and scale bar. */
  static inline final CAPTION_HEIGHT = 30.0;

  public function new(final suite:UsabilitySuite, final editor:UiDriver) {}

  /** An editor showing the plan of a copy of the repository's `example`, in a folder of its own. */
  public static function openExample(suite:UsabilitySuite, example:String):UiDriver {
    final folder = suite.newFolder();
    final path = folder + "/" + (example.splitOnceLast("/")?.after ?? example);
    std.fs.Files.writeText(path, UsabilitySuite.readRepository(example)).unwrap();
    final editor = suite.launchDocument(folder, path);
    editor.waitFor("the building to open", _ -> editor.visible(PLAN, AccessibilityRole.Image));
    return editor;
  }

  public function building():ArchitectureSession {
    final open = editor.app.session.extensions.get(ArchitectureSession.DOC_KEY);
    if (open == null) throw "No building is open";
    return open;
  }

  /** The level on the plan. */
  public function level():Storey {
    final session = building();
    return session.plan.levels[session.floorIndex];
  }

  /** The building took the last edit; otherwise it says why not. */
  public function checkAccepted(what:String):Void {
    final message = building().message;
    UsabilitySuite.check(message == "", 'the building accepts $what, got "$message"');
  }

  // Plan

  /** Clicks the plan where it shows the point `x`, `y`, in millimetres. */
  public function clickPlan(x:Float, y:Float):Void {
    final at = planPoint(x, y);
    editor.clock += UiDriver.CLICK_SPACING;
    editor.press(at, 0, 0.0);
    _ = editor.settle();
  }

  /** Drags over the plan between two points in millimetres. */
  public function dragPlan(x:Float, y:Float, endX:Float, endY:Float):Void {
    final from = planPoint(x, y);
    final to = planPoint(endX, endY);
    editor.clock += UiDriver.CLICK_SPACING;
    final ui = editor.ui;
    final held = UiModifier.empty();
    final at = editor.clock;
    ui.pointerMove(from.x, from.y);
    _ = editor.submit();
    ui.pointerDown(from.x, from.y, 0, held, 0, null, at);
    _ = editor.submit();
    ui.pointerMove(to.x, to.y);
    _ = editor.submit();
    ui.pointerUp(to.x, to.y, 0, held, 0, null, at + 0.3);
    _ = editor.settle();
  }

  /** Where in the window the plan shows a point; fails when it is out of sight or under another control. */
  function planPoint(x:Float, y:Float):{x:Float, y:Float} {
    final session = building(), plan = editor.require(PLAN, AccessibilityRole.Image), bounds = plan.viewportBounds();
    // Only the Terrain tool fits the whole site in the plan.
    final frame = PlanFrame(level(), bounds.width, bounds.height - CAPTION_HEIGHT, {
      camera: session.camera,
      basis: session.basis,
      reference: session.referenceFloor(),
      columns: session.plan.building.columns,
      site: session.tool == "Terrain" ? session.plan.building.terrain : null
    });
    final at = {x: bounds.x + frame.x(x), y: bounds.y + frame.y(y)};
    final shown = UiDriver.shownBounds(plan, editor.frame);
    if (at.x < shown.x || at.y < shown.y || at.x >= shown.x + shown.width || at.y >= shown.y + shown.height)
      throw 'The plan point $x, $y is outside the plan';
    var over:Null<RenderNode> = null;
    for (hit in editor.ui.events.hitTestPath(at.x, at.y)) {
      if (hit.semantics != null) over = hit;
    }
    if (over != plan)
      throw 'The plan point $x, $y is under ' + (over == null ? "nothing" : UiDriver.describe(over));
    return at;
  }

  // Ribbon

  /** Brings a ribbon tab to the front; a click on the one already there would collapse the ribbon. */
  public function showTools(tab:String):Void {
    final name = 'Show $tab tools';
    if (editor.visible(name, AccessibilityRole.Button)) editor.click(name, AccessibilityRole.Button);
  }

  /** Clicks the tool whose hint starts with `hint` on the ribbon tab `tab`; the hint may go on with what it lacks. */
  public function chooseTool(tab:String, hint:String):Void {
    showTools(tab);
    final name = UsabilitySuite.startingWith(editor, hint);
    editor.click(name, AccessibilityRole.Button);
    UsabilitySuite.check(editor.isOn(name, AccessibilityRole.Button), '"$name" is the tool in use');
  }

  // Panels

  /** Chooses from a list by its option alone: the same words may be on screen elsewhere. */
  public function pick(list:String, option:String):Void {
    editor.clickNode(editor.reveal(list, AccessibilityRole.ComboBox));
    editor.clickNode(editor.reveal(option, AccessibilityRole.ListItem));
  }

  /** What the drop-down list named `list` shows, once scrolled to. */
  public function choice(list:String):String {
    _ = editor.reveal(list, AccessibilityRole.ComboBox);
    return UsabilitySuite.comboValue(editor, list);
  }

  /** The control is on screen, or its panel scrolls to it. */
  public function checkReached(name:String, role:AccessibilityRole, at:String):Void
    UsabilitySuite.check(editor.onScreen(editor.reveal(name, role)), '"$name" can be reached' + at);

  /** Checks and audits the screen at each window size, pausing video for secondary sizes, and leaves it at the first. */
  public function eachSize(name:String, check:(String) -> Void):Void {
    for (i in 0...UsabilitySuite.PART_WINDOWS.length) {
      final size = UsabilitySuite.PART_WINDOWS[i];
      final runCheck = () -> {
        final at = UsabilitySuite.resizePart(editor, size);
        check(at);
        suite.step(name + at);
      };
      if (i == 0) runCheck() else suite.withVideoPaused(runCheck);
    }
    suite.withVideoPaused(() -> UsabilitySuite.resizePart(editor, UsabilitySuite.PART_WINDOWS[0]));
  }
}
