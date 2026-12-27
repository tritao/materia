import cadkit.modeling.AssemblyModel;
import cadkit.modeling.AssemblyState;
import machinekit.pressbrake.planning.SheetGrip;
import machinekit.robotics.CobotClass;
import spatialkit.Transform3;
import spatialkit.Vec2;

/** Formed stock must be supported by real contacts; source orientation must preserve stock thickness. */
class BendingSupportChecks {
  public static function main():Void run();

  public static function run():Void {
    BendingStrokeWindingChecks.run();
    BendingStockClearanceChecks.run();
    var part = new BendingPartPlan(3), cell = new BendingCell(part, Reach1300, 450, 550, true);
    var placement = new BendingSupportPlacement(cell, part.sheet);
    var held = new SheetGrip(1, new Vec2(20, 9), true);
    var underside = new SheetGrip(1, new Vec2(30, 9), false);
    if (placement.rejection(part.sheet.evaluate(part.sheet.flat()), held, underside) == null)
      throw "A flat supported sheet cannot expose both opposing faces for pickup";
    var formed = part.sheet.flat();
    formed.set(2, part.sheet.bend(2).angle);
    var next = new SheetGrip(3, new Vec2(9, 9), true, Math.PI / 2);
    if (placement.rejection(part.sheet.evaluate(formed), held, next) != null)
      throw "A formed flange must permit a supported side pickup or a clear overhang";
    var opposite = new SheetGrip(held.wall, held.center, !held.faceA, held.rotation);
    if (placement.rejection(part.sheet.evaluate(formed), held, opposite) == null)
      throw "Opposing grips must not rely on an unclamped edge balance";
    var ready:Map<String, Float> = [];
    var joints = cell.arm.ready();
    for (i in 0...joints.length) ready.set('arm/j${i + 1}', joints[i]);
    var integrity = machinekit.assembly.AssemblyIntegrity.check(cell, {
      floorZ: 0,
      initialState: ready,
      sweepStates: [ready]
    });
    PressAssemblyIntegrityChecks.requirePressAndCell("bending support cell", integrity);
    cell.addStock(held);
    var model = new AssemblyModel("mm");
    cell.addTo(model, "");
    var state = new AssemblyState(model.definition("support-check"));
    var blank = state.worldPose("blank"),
      top = state.worldConnector(cell.stockSeat.occurrence, cell.stockSeat.connector);
    if (Math.abs(blank.z - top.z - part.sheet.thickness()) > 1e-8)
      throw "Face-A-up stock penetrates its source support";
    var shape = new BendingBlank(part.sheet).geometry(), bounds = shape.shape.bounds();
    var low = bounds.get_min(), high = bounds.get_max(), table = state.worldPose(cell.stockSeat.occurrence);
    var contained = blank.x + low.get_x() >= table.x - 150 && blank.x + high.get_x() <= table.x + 150
      && blank.y + low.get_y() >= table.y - 150 && blank.y + high.get_y() <= table.y + 150;
    shape.close();
    if (!contained) throw "The face-A-up blank overhangs its source table";
    var arm = new BendingRobotGeometry(cell.arm).arm;
    var wound = [
      -0.8050260290560601,
      -2.3606591199887403,
      3.850306290533003,
      -4.6312398251240365,
      -3.9073629507626553,
      -2.3561944912465416
    ];
    var lifted = BendingRobotGeometry.leastWound(arm, BendingRobotGeometry.lifts(arm), wound);
    if (lifted == null) throw "The supported side pickup must retain a bounded equivalent joint lift";
    var original = arm.tcpPose(wound), equivalent = arm.tcpPose(lifted);
    if (original.translation().sub(equivalent.translation()).norm() > 1e-10
      || original.rotation().angularDistance(equivalent.rotation()) > 1e-7) {
      throw "Changing joint winding must preserve the physical TCP pose";
    }
    var inverse = motionkit.robot.BranchIk.of(arm, motionkit.robot.HandlingPlanRunner.gripperTolerance());
    var seeds = BendingRobotGeometry.inverseSeeds(arm, inverse, original, wound);
    if (seeds.length == 0) throw "A reachable mounted-tool pose needs model-derived inverse branches";
    for (candidate in seeds) {
      var actual = arm.tcpPose(candidate);
      if (actual.translation().sub(original.translation()).norm() > 1e-7
        || actual.rotation().angularDistance(original.rotation()) > 1e-6) {
        throw "A model-derived bend seed must match the complete mounted TCP pose";
      }
    }
    var retained = BendingHandlingReach.solveFixed(arm, wound, original, Transform3.identity(), [], [], null);
    for (index in 0...wound.length) {
      if (Math.abs(retained[index] - wound[index]) > 1e-8)
        throw "Ordinary carried handling must retain an already conditioned reference winding";
    }
    var unwound = BendingHandlingReach.solveFixed(arm, wound, original, Transform3.identity(), [], [], null, true);
    var unwoundPose = arm.tcpPose(unwound), originalTurns = 0.0, selectedTurns = 0.0;
    for (i in 0...wound.length) {
      originalTurns += wound[i] * wound[i];
      selectedTurns += unwound[i] * unwound[i];
    }
    if (unwoundPose.translation().sub(original.translation()).norm() > 1e-7
      || unwoundPose.rotation().angularDistance(original.rotation()) > 1e-6 || selectedTurns >= originalTurns
      || BendingRobotGripCheck.marginFailure(arm, unwound) != null) {
      throw "A support target must keep its checked TCP pose and joint margin while avoiding unnecessary turns";
    }
    if (BendingRobotGripCheck.marginFailure(arm, lifted) != null
      || BendingRobotGripCheck.jointMargin(arm, lifted) <= BendingRobotGripCheck.jointMargin(arm, wound)) {
      throw "The equivalent pickup winding must retain conditioning and improve its distance from joint stops";
    }
    println("Bending support checks passed: opposing faces rejected, formed stock supported, source thickness and footprint preserved");
  }
}
