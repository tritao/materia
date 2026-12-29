import materia.cad.modeling.Axis;
import materia.cad.modeling.Location;
import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.Sheet;
import materia.cad.sheetmetal.SheetBuilder;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetMaterial;
import materia.cad.sheetmetal.WallEdge;
import materia.cad.sheetmetal.WallOutline;
import materia.cad.sheetmetal.process.AirBending;
import materia.cad.sheetmetal.process.ProcessBendRule;
import materia.drawing.dxf.Segment;
import materia.machine.pressbrake.planning.BackgaugeStroke;
import materia.machine.pressbrake.planning.BendOrientation;
import materia.machine.pressbrake.planning.BendSetup;
import materia.machine.pressbrake.planning.BendTimeModel;
import materia.machine.pressbrake.planning.CoalPrismQuery;
import materia.machine.pressbrake.planning.ConvexPrism;
import materia.machine.pressbrake.planning.GaugeEdge;
import materia.machine.pressbrake.planning.GeometricGripCheck;
import materia.machine.pressbrake.planning.GripCandidateResult.GripAccepted;
import materia.machine.pressbrake.planning.GripCandidateResult.GripRejected;
import materia.machine.pressbrake.planning.GripCheck;
import materia.machine.pressbrake.planning.GripperBox;
import materia.machine.pressbrake.planning.PressGeometry;
import materia.machine.pressbrake.planning.PressWallPrismQuery;
import materia.machine.pressbrake.planning.SheetGrip;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.spatial.Vec2;

/** Whole-patch support and physical gripper clearance through registration, withdrawal and bending. */
class GripChecks {
  static var checks:Int = 0;

  public static function main():Void run();

  static function check(value:Bool, label:String):Void {
    checks++;
    if (!value) throw label;
  }

  static function box(x:Float, y:Float, z:Float, width:Float, length:Float, height:Float):ConvexPrism
    return ConvexPrism("wall-probe", [
      Vector(x, y, z),
      Vector(x + width, y, z),
      Vector(x + width, y + length, z),
      Vector(x, y + length, z)
    ], Vector(0, 0, height));

  static function diagnosis(code:String, action:() -> Void):SheetDiagnosis {
    checks++;
    try action() catch (failure:SheetDiagnosis) {
      if (failure.code == code) return failure;
      throw failure;
    }
    throw "Expected " + code;
  }

  static function accept(checker:GripCheck, sheet:Sheet, setup:materia.machine.pressbrake.planning.BendSetupResult,
      grip:SheetGrip, gauge:BackgaugeStroke):Void {
    if (checker.checkCandidates(sheet, setup, [grip], gauge)[0] is GripRejected(_, diagnosis)) {
      throw diagnosis;
    }
  }

  public static function run():Void {
    checks = 0;
    final wallQuery = PressWallPrismQuery();
    final ring = WallOutline([Segment.arc(Vec2(0, 0), 5, 0, 2 * Math.PI)],
      [[Segment.arc(Vec2(0, 0), 2, 0, -2 * Math.PI)]]);
    final material = box(2.5, -0.1, -1, 0.2, 0.2, 0.5);
    final cavity = box(-0.1, -0.1, -1, 0.2, 0.2, 0.5);
    final tangent = box(5, -0.1, -1, 1, 0.2, 0.5);
    final penetrating = box(4.999, -0.01, -1, 1, 0.02, 0.5);
    final surface = box(2.5, -0.1, 0, 0.2, 0.2, 1);
    final below = box(2.5, -0.1, -3, 0.2, 0.2, 0.5);
    final transforms = [
      Location.identity(),
      Location.translation(Vector(31, 17, 23)).compose(Location.rotation(Axis(Vector(),
        Vector(1, 2, 3)), 0.7))
    ];
    for (placement in transforms) {
      check(wallQuery.overlap(ring, 1.5, placement, material.placed(placement)),
        "Exact curved wall retains physical material at arbitrary orientation");
      check(!wallQuery.overlap(ring, 1.5, placement, cavity.placed(placement)),
        "Exact wall query preserves curved holes");
      check(!wallQuery.overlap(ring, 1.5, placement, tangent.placed(placement)),
        "Outer circular boundary contact remains clear");
      check(wallQuery.overlap(ring, 1.5, placement, penetrating.placed(placement)),
        "Small penetration of a circular wall boundary is detected");
      check(!wallQuery.overlap(ring, 1.5, placement, surface.placed(placement)),
        "Gripper contact with a curved wall surface is not volume overlap");
      check(!wallQuery.overlap(ring, 1.5, placement, below.placed(placement)), "Finite stock thickness is respected");
    }
    final press = PressBrake(true, null, null, 30);
    final geometry = PressGeometry.of(press);
    final station = press.toolLayout.stations()[0];
    final stock = SheetMaterial("grip-steel", 1.5, {
      kFactors: SheetDemoParts.kFactorsA(),
      process: ProcessBendRule(station.processTooling()),
      mechanical: {uts: 400, yield: 250, youngs: 205000}
    });
    final part = SheetBuilder(stock);
    final sheet = part.sheet;
    final root = part.wall(WallOutline.rectangle(60, 100));
    part.flange(root, 1, 40, Math.PI / 2, stock.defaultRadius(Math.PI / 2));
    final planner = BendSetup(geometry);
    final bend = sheet.bends()[0];
    final setup = planner.plan({
      sheet: sheet,
      state: sheet.flat(),
      bend: bend.id,
      station: station,
      orientation: BendOrientation(true, false, -10),
      gaugeEdge: GaugeEdge(bend.wallB, WallEdge(1)),
      process: AirBending()
    });
    final withdrawal = BackgaugeStroke(setup.registration, 20);
    final envelope = GripperBox(10, 10, 15);
    final geometric = GeometricGripCheck(geometry, envelope, CoalPrismQuery());
    final checker:GripCheck = geometric;
    final grip = SheetGrip(root.id, Vec2(10, 50), true);
    check(envelope.supported(sheet, grip), "The complete patch lies on the chosen wall");
    accept(checker, sheet, setup, grip, withdrawal);
    checks++;
    final underside = SheetGrip(root.id, Vec2(10, 50), false);
    accept(checker, sheet, setup, underside, withdrawal);
    checks++;
    final unsupportedGrip = SheetGrip(root.id, Vec2(1, 50), true);
    final outcomes = geometric.checkCandidates(sheet, setup, [grip, unsupportedGrip, underside], withdrawal);
    check(outcomes.length == 3, "Batched grip clearance returns one typed result per authored candidate");
    switch outcomes[0] {
      case GripAccepted(value): check(BendTimeModel.sameGrip(value, grip),
        "Batched clearance retains the first accepted grip");
      case GripRejected(_, failure): throw failure;
    }
    switch outcomes[1] {
      case GripRejected(value, failure):
        check(BendTimeModel.sameGrip(value, unsupportedGrip) && failure.code == "press.grip-support",
          "Batched clearance retains each unsupported candidate and its diagnosis");
      case GripAccepted(_): throw "Batched clearance cannot accept an unsupported grip";
    }
    switch outcomes[2] {
      case GripAccepted(value): check(BendTimeModel.sameGrip(value, underside),
        "Batched clearance preserves candidate order");
      case GripRejected(_, failure): throw failure;
    }
    for (pose in setup.stroke()) {
      final frame = underside.frame(sheet, pose);
      final expected = pose.wall(root.id).plane.toWorld(Vector(10, 50, -stock.thickness));
      check(frame.plane.origin.subtract(expected).length() < 1e-8
        && Math.abs(frame.plane.normal.dot(pose.wall(root.id).plane.normal) + 1) < 1e-8,
        "Underside grip follows the stock face and points away from material through the stroke");
    }
    check(!envelope.supported(sheet, SheetGrip(root.id, Vec2(1, 50), true)),
      "Patch crossing a wall boundary is refused");
    final oversized:GripCheck = GeometricGripCheck(geometry, GripperBox(10, 10, 350), CoalPrismQuery());
    final interference = diagnosis("press.grip-collision", () -> {
      accept(oversized, sheet, setup, SheetGrip(root.id, Vec2(30, 50), true), withdrawal);
    });
    check(interference.elements.contains("machine:ram"), "Gripper collision names the actual ram body");
    final candidates = geometric.candidates(sheet);
    final repeated = geometric.candidates(sheet);
    check(candidates.length > 0 && candidates.length == repeated.length, "Supported grip candidates are deterministic");
    for (i in 0...candidates.length) {
      final a = candidates[i];
      final b = repeated[i];
      check(a.wall == b.wall && a.center.x == b.center.x && a.center.y == b.center.y && a.faceA == b.faceA,
        "Candidate order and authored coordinates are stable");
    }
    sheet.cutHole(root.id, [Segment.arc(Vec2(30, 50), 1, 0, -2 * Math.PI)]);
    final curvedSetup = planner.plan({
      sheet: sheet,
      state: sheet.flat(),
      bend: bend.id,
      station: station,
      orientation: BendOrientation(true, false, -10),
      gaugeEdge: GaugeEdge(bend.wallB, WallEdge(1)),
      process: AirBending()
    });
    accept(checker, sheet, curvedSetup, grip, BackgaugeStroke(curvedSetup.registration, 20));
    checks++;
    sheet.cutHole(root.id, [Segment.arc(Vec2(12, 52), 1, 0, -2 * Math.PI)]);
    check(!envelope.supported(sheet, grip),
      "An off-center hole invalidates the patch despite solid material at its center");
    final unsupported = diagnosis("press.grip-support", () -> {
      accept(checker, sheet, curvedSetup, grip, withdrawal);
    });
    check(unsupported.elements.contains("wall:" + root.id), "Unsupported grip names the authored wall");
    trace("Grip checks passed (" + checks + " assertions)");
  }
}
