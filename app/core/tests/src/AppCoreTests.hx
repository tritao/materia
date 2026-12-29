import app.core.editor.viewport.ViewportInferenceOverlay;
import app.core.ui.DraftInput;
import app.core.ui.DraftInput.VcbCommand;
import app.core.ui.EditorWorkspaceLayout;
import app.core.ui.PerspectiveCamera;
import haxeon.ui.core.UiKey;
import haxeon.ui.docking.DockNode;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspaceModel;
import materia.spatial.SpatialInference3D;
import materia.spatial.SpatialInference3D.InferenceKind;
import materia.spatial.SpatialInference3D.SnapFeature;
import materia.spatial.Vec3;

class AppCoreTests {
  static var assertions = 0;

  static function check(cond:Bool, message:String):Void {
    assertions++;
    if (!cond) throw message;
  }

  static function near(actual:Float, expected:Float, message:String, eps:Float = 1e-9):Void {
    assertions++;
    if (Math.abs(actual - expected) > eps) throw '$message: expected $expected, got $actual';
  }

  public static function main():Void {
    testDecimalUnchanged();
    DocumentLifecycleTests.run();
    testParseVcbValues();
    testParseVcbCounts();
    testVcbKeys();
    testOverlayProjection();
    testOverlayDashes();
    testWorkspaceLayoutPruning();
    ActiveViewportToolTests.run(check);
    AngleControlTests.run(check);
    ViewportSectionTests.run(check);
    EditorExtensionTests.run(check);
    check(AppPreferencesTests.main() == 0, "AppPreferencesTests");
    check(EditorToolbarLayoutTests.main() == 0, "EditorToolbarLayoutTests");
    EditorWorkspaceLayoutTests.run(check);
    InsetsEscapeTests.main();
    println('AppCore tests passed ($assertions assertions)');
  }

  static function value(text:String):Null<Float> return switch DraftInput.parseVcb(text) {
    case VcbValue(amount, _): amount;
    default: null;
  };

  static function unit(text:String):Null<String> return switch DraftInput.parseVcb(text) {
    case VcbValue(_, u): u;
    default: null;
  };

  static function repeat(text:String):Int return switch DraftInput.parseVcb(text) {
    case VcbRepeat(count): count;
    default: -1;
  };

  static function divide(text:String):Int return switch DraftInput.parseVcb(text) {
    case VcbDivide(count): count;
    default: -1;
  };

  static function typed(keys:Array<UiKey>, shift:Bool = false):String {
    var text = "";
    for (key in keys) text = DraftInput.vcbKey(text, key, shift) ?? text;
    return text;
  }

  static function testDecimalUnchanged():Void {
    check(DraftInput.decimal("12", UiKey.Value5) == "125", "decimal appends digits");
    check(DraftInput.decimal("12", UiKey.Minus) == "-12", "decimal toggles sign");
    check(DraftInput.decimal("1.2", UiKey.Period) == "1.2", "decimal keeps one point");
    check(DraftInput.decimal("", UiKey.Backspace) == "", "decimal backspace on empty");
    check(DraftInput.decimal("1", UiKey.A) == null, "decimal ignores letters");
  }

  static function testParseVcbValues():Void {
    near(value("25") ?? Math.NaN, 25.0, "plain integer");
    check(unit("25") == null, "plain value has no unit");
    near(value("-12.5") ?? Math.NaN, -12.5, "negative decimal");
    near(value(".5") ?? Math.NaN, 0.5, "leading point");
    near(value("4.") ?? Math.NaN, 4.0, "trailing point");
    near(value(" 25 mm ") ?? Math.NaN, 25.0, "whitespace ignored");
    check(unit("25mm") == "mm", "mm unit");
    check(unit("1.5CM") == "cm" && value("1.5cm") == 1.5, "cm unit, case-insensitive");
    check(unit("2m") == "m", "m unit");
    check(unit("1in") == "in", "in unit");
    check(unit("3ft") == "ft", "ft unit");
    final inch = DraftInput.parseVcb("1in");
    check(inch != null && DraftInput.vcbMillimetres(inch) == 25.4, "inches to millimetres");
    final cm = DraftInput.parseVcb("1.5cm");
    check(cm != null && DraftInput.vcbMillimetres(cm) == 15.0, "centimetres to millimetres");
    final bare = DraftInput.parseVcb("2");
    check(bare != null && DraftInput.vcbMillimetres(bare, "in") == 50.8, "bare value uses the document unit");
    final count = DraftInput.parseVcb("*3");
    check(count != null && DraftInput.vcbMillimetres(count) == null, "counts have no length");
    for (bad in [
      "",
      "-",
      ".",
      "1.2.3",
      "abc",
      "12km",
      "mm",
      "1e3",
      "nan",
      "inf",
      "--4",
      "5 5x",
      "5 5",
      "25 mm mm",
      "* 5"
    ]) {
      check(DraftInput.parseVcb(bad) == null, 'rejects "$bad"');
    }
  }

  static function testParseVcbCounts():Void {
    check(repeat("*5") == 5, "*5 repeats");
    check(repeat("5*") == 5, "5* repeats");
    check(repeat("5x") == 5, "5x repeats");
    check(repeat("x5") == 5, "x5 repeats");
    check(repeat("X12") == 12, "X12 repeats, case-insensitive");
    check(divide("/5") == 5, "/5 divides");
    check(divide("5/") == 5, "5/ divides");
    check(repeat("*2") == 2 && divide("/2") == 2, "count 2 is the minimum");
    for (bad in ["*1", "*0", "/1", "/0", "*", "/", "x", "*-5", "/-3", "*2.5", "5mmx", "*5x", "/5/", "*1001", "x5mm"]) {
      check(DraftInput.parseVcb(bad) == null, 'rejects "$bad"');
    }
    check(repeat('*${DraftInput.MAX_VCB_COUNT}') == DraftInput.MAX_VCB_COUNT, "max count accepted");
  }

  static function testVcbKeys():Void {
    check(typed([UiKey.Value2, UiKey.Value5, UiKey.M, UiKey.M]) == "25mm", "typing 25mm");
    check(typed([UiKey.Value2, UiKey.M, UiKey.M, UiKey.M]) == "2mm", "a third m is refused");
    check(typed([UiKey.Value1, UiKey.I, UiKey.N]) == "1in", "typing 1in");
    check(typed([UiKey.Value1, UiKey.I, UiKey.M]) == "1i", "invalid unit letters are refused");
    check(typed([UiKey.KpMultiply, UiKey.Value5]) == "*5", "keypad *5");
    check(typed([UiKey.Value8], true) == "*", "shift+8 types *");
    check(typed([UiKey.Value5, UiKey.X]) == "5x", "typing 5x");
    check(typed([UiKey.Value5, UiKey.X, UiKey.Value3]) == "5x", "no digits after a suffix count");
    check(typed([UiKey.Slash, UiKey.Kp4]) == "/4", "typing /4");
    check(typed([UiKey.Minus, UiKey.Value3, UiKey.Period, UiKey.Value5]) == "-3.5", "typing -3.5");
    check(typed([UiKey.Value3, UiKey.Minus]) == "-3", "minus toggles the sign");
    check(typed([UiKey.Slash, UiKey.Minus]) == "/", "no sign on counts");
    check(typed([UiKey.Value1, UiKey.Period, UiKey.Period]) == "1.", "one decimal point");
    check(typed([UiKey.Value1, UiKey.M, UiKey.X]) == "1m", "no count after a unit");
    check(DraftInput.vcbKey("", UiKey.Backspace) == null, "backspace on empty yields to the tool");
    check(DraftInput.vcbKey("*5", UiKey.Backspace) == "*", "backspace trims");
    check(DraftInput.vcbKey("5", UiKey.A) == null, "unrelated keys pass through");
    check(DraftInput.vcbKey("5", UiKey.Value1, true) == null, "shifted digits pass through");
  }

  static function testOverlayProjection():Void {
    final camera = PerspectiveCamera();
    final width = 800.0;
    final height = 600.0;
    final drag = SpatialInference3D.projectDragAlongAxis(Vec3.zero(), Vec3.unitZ(), Vec3(0.2, 0.0, 5.0),
      Vec3(0.0, 0.0, -1.0), [SnapFeature.Vertex(Vec3(0.2, 0.0, 0.05))], 0.01);
    check(drag.kind == FlushHeight, "drag fixture snaps flush");
    final projected = ViewportInferenceOverlay.project(ViewportInferenceOverlay.fromDrag(drag), camera, width, height);
    check(projected != null, "flush cue projects");
    if (projected == null) return;
    final at = camera.project(drag.point.x, drag.point.y, drag.point.z, width, height);
    check(at != null, "flush point projects");
    if (at == null) return;
    near(projected.x, at.x, "marker x matches camera projection");
    near(projected.y, at.y, "marker y matches camera projection");
    check(projected.marker == Diamond && projected.label == "Flush", "flush cue uses a diamond and the Flush label");
    check(projected.guide != null, "flush guide is visible");
    near(projected.color.red, 0xF5 / 255.0, "amber red channel", 1e-6);
    near(projected.color.green, 0x9E / 255.0, "amber green channel", 1e-6);

    final free = ViewportInferenceOverlay.fromDrag(SpatialInference3D.projectDragAlongAxis(Vec3.zero(), Vec3.unitZ(),
      Vec3(1.0, 0.0, 0.03), Vec3(-1.0, 0.0, 0.0), [], 0.01));
    final freeProjected = ViewportInferenceOverlay.project(free, camera, width, height);
    check(freeProjected != null && freeProjected.guide == null && freeProjected.marker == Dot,
      "free drag has no guide");
    check(ViewportInferenceOverlay.markerFor(Vertex) == Square, "endpoint square");
    check(ViewportInferenceOverlay.markerFor(ArcCenter) == Crosshair, "center crosshair");
  }

  static function testOverlayDashes():Void {
    final runs = ViewportInferenceOverlay.dashes(0.0, 0.0, 25.0, 0.0, 6.0, 4.0);
    check(runs.length == 12, "three dashes over 25px");
    near(runs[2], 6.0, "first dash ends after one dash length");
    near(runs[4], 10.0, "second dash starts after the gap");
    near(runs[10], 25.0, "last dash is trimmed to the segment end");
    check(ViewportInferenceOverlay.dashes(1.0, 1.0, 1.0, 1.0).length == 0, "degenerate segment has no dashes");
  }

  static function testWorkspaceLayoutPruning():Void {
    final ws = DockWorkspaceModel();
    ws.register(DockPanelDescriptor("hierarchy", "Hierarchy", false, true));
    ws.register(DockPanelDescriptor("perspective", "3D", false, true));
    ws.register(DockPanelDescriptor("inspector", "Inspector", false, true));
    ws.register(DockPanelDescriptor("console", "Console", true, true));

    final placements = EditorWorkspaceLayoutTests.PLACEMENTS;
    final prunedDefault = EditorWorkspaceLayout.layoutForWorkspace(ws,
      EditorWorkspaceLayout.buildDefaultLayout(placements));
    ws.setDefaultLayout(prunedDefault);
    final openDefault = ws.panelIds();
    check(openDefault.join(",") == "hierarchy,perspective,inspector,console",
      'Pruned default layout panels: ${openDefault.join(",")}');

    final prunedSim = EditorWorkspaceLayout.layoutForWorkspace(ws,
      EditorWorkspaceLayout.buildSimulateLayout(placements));
    ws.setDefaultLayout(prunedSim);
    final openSim = ws.panelIds();
    check(openSim.join(",") == "perspective,console,inspector,hierarchy",
      'Pruned simulate layout panels: ${openSim.join(",")}');

    EditorWorkspaceLayout.showPanel(ws, "bim", placements);
    check(!ws.isOpen("bim"), "showPanel ignores unregistered extension panels");

    final fallback = EditorWorkspaceLayout.pruneUnregistered(DockNode.Tabs(["missing", "inspector", "hierarchy"],
      "missing"), id -> ws.get(id) != null);
    check(switch fallback {
      case Tabs(ids, active): ids.join(",") == "inspector,hierarchy" && active == "inspector";
      default: false;
    }, "pruneUnregistered falls back to first kept tab when active tab is unregistered");
  }
}
