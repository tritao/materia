import app.core.ui.DraftInput;
import materia.cad.ui.PartMoveCopyDraft;
import materia.cad.ui.PartMoveCopyDraft.CopyArray;
import materia.cad.ui.PartMoveCopyDraft.PartCopyPattern;
import materia.cad.ui.PartMoveCopyDraft.VcbKeys;
import haxeon.ui.core.UiKey;
import materia.sim.blueprint.ui.BlueprintMoveCopyController;
import materia.sim.blueprint.ui.BlueprintMoveCopyController.MoveCopyRay;
import materia.spatial.SpatialInference3D.InferenceKind;
import materia.spatial.SpatialInference3D.SnapFeature;
import materia.spatial.Vec3;

/** Pure Move-Copy math: drags, flush snapping, VCB entries and the pattern parameters they produce. */
class MoveCopyTests {
  @:processWide("the tally of this single-threaded test program")
  static var assertions = 0;

  static function check(cond:Bool, message:String):Void {
    assertions++;
    if (!cond) throw message;
  }

  static function near(actual:Float, expected:Float, message:String):Void
    check(Math.abs(actual - expected) < 1e-6, '$message: expected $expected, got $actual');

  public static function main():Void {
    testArrays();
    testKeys();
    testPartPatterns();
    testSlide();
    testFlush();
    testTurn();
    MoveCopyGestureTests.run(check);
    InContextEditTests.run(check);
    SectionPlaneTests.run(check);
    println('Move-Copy tests passed ($assertions assertions)');
  }

  /** A 20 mm cube grabbed at the middle of its top face, seen from above. */
  static function controller(snaps:Array<SnapFeature>, rotate:Bool = false):BlueprintMoveCopyController
    return BlueprintMoveCopyController({
      grab: Vec3(0.1, 0.0, 0.02),
      low: Vec3(0.09, -0.01, 0.0),
      high: Vec3(0.11, 0.01, 0.02),
      center: Vec3.zero(),
      snaps: snaps,
      lengthUnit: "mm"
    }, rotate);

  static function down(x:Float, y:Float):MoveCopyRay
    return MoveCopyRay(Vec3(x, y, 1.0), Vec3(0.0, 0.0, -1.0), 0.002);

  static function type(copy:BlueprintMoveCopyController, keys:Array<UiKey>):Void {
    for (key in keys) _ = copy.type(key);
  }

  static function testArrays():Void {
    final repeat = CopyArray.of(DraftInput.parseVcb("*5"), 40.0);
    check(repeat.count == 5 && !repeat.divided, "*5 makes five instances");
    near(repeat.step, 40.0, "*5 keeps the spacing");
    near(repeat.total, 160.0, "*5 spans four gaps");
    final divide = CopyArray.of(DraftInput.parseVcb("/5"), -200.0);
    check(divide.count == 5 && divide.divided, "/5 makes five instances");
    near(divide.step, -50.0, "/5 divides the span over four gaps, keeping its direction");
    check(CopyArray.of(null, 40.0).count == 2, "no entry is a single copy");
  }

  static function testKeys():Void {
    final keys = VcbKeys();
    check(keys.type("", UiKey.LeftShift) == null, "Shift types nothing itself");
    check(keys.type("", UiKey.Value8) == "*", "Shift+8 types *");
    check(keys.type("*", UiKey.Value8) == "*8", "Shift counts for one key");
    _ = keys.type("", UiKey.LeftShift);
    keys.snapped(0.01);
    check(keys.type("", UiKey.Value8) == "8", "a released Shift no longer types *");
  }

  static function testPartPatterns():Void {
    switch PartMoveCopyDraft.linear(DraftInput.parseVcb("/5"), -100.0, [0.0, 1.0, 0.0]) {
      case Ok(LinearCopies(count, spacing, direction)):
        check(count == 5 && direction[0] == 0.0 && direction[1] == -1.0, "a backward drag reverses the direction");
        near(spacing, 25.0, "/5 spacing");
      default: check(false, "/5 is a linear pattern");
    }
    check(PartMoveCopyDraft.linear(DraftInput.parseVcb("*5"), 0.0, [1.0, 0.0, 0.0]).isErr(), "no distance, no pattern");
    function span(text:String, angle:Float):Null<{count:Int, span:Float}>
      return switch PartMoveCopyDraft.circular(DraftInput.parseVcb(text), angle, 25.0) {
        case Ok(CircularCopies(count, _, _, total)): {count: count, span: total};
        default: null;
      };
    check(span("*5", 30.0)?.count == 5 && span("*5", 30.0)?.span == 120.0, "*5 repeats the angle");
    check(span("/5", 120.0)?.count == 5 && span("/5", 120.0)?.span == 120.0, "/5 divides the angle");
    check(span("*5", 90.0)?.count == 4 && span("*5", 90.0)?.span == 360.0, "a closed ring drops the doubled instance");
    check(span("*6", 90.0) == null && span("", 360.0) == null, "copies never land on each other");
    final offsets = PartMoveCopyDraft.linearOffsets(3, 10.0);
    check(offsets[0] == -10.0 && offsets[1] == 0.0 && offsets[2] == 10.0, "the kernel centres a linear pattern");
  }

  static function testSlide():Void {
    final copy = controller([]);
    copy.drag(down(0.1, 0.0));
    check(!copy.ready(), "a press alone is no copy");
    copy.drag(down(0.14, 0.003));
    near(copy.measure, 40.0, "the drag follows X");
    check(copy.axisIndex == 0 && copy.inference?.kind == InferenceKind.AxisX, "on the red axis");
    check(copy.cue() == "Copy 40.0 mm · Type distance, *N (repeat), or /N (divide)", "cue: " + copy.cue());
    copy.drag(down(0.097, -0.05));
    near(copy.measure, -50.0, "the nearest axis wins");
    check(copy.axisIndex == 1, "on the green axis");
    type(copy, [UiKey.Right]);
    copy.drag(down(0.13, -0.05));
    near(copy.measure, 30.0, "an arrow locks the axis");

    type(copy, [UiKey.Value5]);
    check(!copy.isCount() && copy.measure == 5.0, "digits set the spacing");
    copy.drag(down(0.2, 0.0));
    near(copy.measure, 5.0, "a typed spacing holds");
    type(copy, [UiKey.X]);
    check(copy.isCount() && copy.headline() == "5 × 30.0 mm", "5x repeats the drag: " + copy.headline());
    type(copy, [UiKey.Backspace, UiKey.Backspace]);
    near(copy.measure, 30.0, "deleting the text returns to the drag");
    type(copy, [UiKey.KpDivide]);
    check(!copy.complete(), "a lone / is not an entry");
    type(copy, [UiKey.Value4]);
    check(copy.isCount() && copy.headline() == "4 over 30.0 mm", "/4 divides the drag");

    final exact = controller([]);
    exact.drag(down(0.06, 0.0));
    type(exact, [UiKey.Value2, UiKey.Period, UiKey.Value5, UiKey.C, UiKey.M]);
    near(exact.measure, -25.0, "a typed distance points the way of the drag");
    exact.settle();
    type(exact, [UiKey.KpMultiply, UiKey.Value3]);
    check(exact.headline() == "3 × -25.0 mm", "*3 repeats a settled distance: " + exact.headline());
  }

  static function testFlush():Void {
    final copy = controller([
      Vertex(Vec3(0.2, 0.0, 0.05)),
      EdgeSegment(Vec3(0.15, 0.0, 0.0), Vec3(0.3, 0.0, 0.0))
    ]);
    copy.drag(down(0.2005, 0.0));
    check(copy.inference?.kind == InferenceKind.FlushHeight, "a hovered vertex snaps flush");
    near(copy.measure, 100.0, "the middle needs the least adjustment");
    copy.drag(down(0.17, 0.0));
    near(copy.measure, 70.0, "an edge along the axis does not snap");
  }

  static function testTurn():Void {
    final copy = controller([], true);
    copy.drag(down(0.0, 0.1));
    near(copy.measure, 90.0, "a quarter turn");
    copy.drag(down(-0.1, 0.001));
    copy.drag(down(0.0, -0.1));
    near(copy.measure, 270.0, "the turn continues past 180°");
    type(copy, [UiKey.Value3, UiKey.Value0]);
    near(copy.measure, 30.0, "digits set the angle");
    type(copy, [UiKey.M, UiKey.M]);
    check(!copy.complete(), "an angle takes no length unit");
    copy.settle();
    type(copy, [UiKey.R]);
    check(!copy.rotate && copy.text == "" && !copy.ready(), "R switches to moving");
  }
}
