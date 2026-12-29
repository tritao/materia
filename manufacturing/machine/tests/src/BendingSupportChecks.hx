import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.machine.pressbrake.planning.SheetGrip;
import materia.machine.robotics.CobotClass;
import materia.spatial.Transform3;
import materia.spatial.Vec2;

/** Formed stock must be supported by real contacts; source orientation must preserve stock thickness. */
class BendingSupportChecks {
  public static function main():Void run();

  public static function run():Void {
    BendingStrokeWindingChecks.run();
    BendingStockClearanceChecks.run();
    final part = BendingPartPlan(3);
    final cell = BendingCell(part, Reach1300, 450, 550, true);
    final placement = BendingSupportPlacement(cell, part.sheet);
    final held = SheetGrip(1, Vec2(20, 9), true);
    final underside = SheetGrip(1, Vec2(30, 9), false);
    if (placement.rejection(part.sheet.evaluate(part.sheet.flat()), held, underside) == null)
      throw "A flat supported sheet cannot expose both opposing faces for pickup";
    final formed = part.sheet.flat();
    formed.set(2, part.sheet.bend(2).angle);
    final next = SheetGrip(3, Vec2(9, 9), true, Math.PI / 2);
    if (placement.rejection(part.sheet.evaluate(formed), held, next) != null)
      throw "A formed flange must permit a supported side pickup or a clear overhang";
    final opposite = SheetGrip(held.wall, held.center, !held.faceA, held.rotation);
    if (placement.rejection(part.sheet.evaluate(formed), held, opposite) == null)
      throw "Opposing grips must not rely on an unclamped edge balance";
    final ready:Map<String, Float> = [];
    final joints = cell.arm.ready();
    for (i in 0...joints.length) ready.set('arm/j${i + 1}', joints[i]);
    final integrity = materia.machine.assembly.AssemblyIntegrity.check(cell, {
      floorZ: 0,
      initialState: ready,
      sweepStates: [ready]
    });
    PressAssemblyIntegrityChecks.requirePressAndCell("bending support cell", integrity);
    cell.addStock(held);
    final model = AssemblyModel("mm");
    cell.addTo(model, "");
    final state = AssemblyState(model.definition("support-check"));
    final blank = state.worldPose("blank");
    final top = state.worldConnector(cell.stockSeat.occurrence, cell.stockSeat.connector);
    if (Math.abs(blank.z - top.z - part.sheet.thickness()) > 1e-8)
      throw "Face-A-up stock penetrates its source support";
    final shape = BendingBlank(part.sheet).geometry();
    final bounds = shape.shape.bounds();
    final low = bounds.get_min();
    final high = bounds.get_max();
    final table = state.worldPose(cell.stockSeat.occurrence);
    final contained = blank.x + low.get_x() >= table.x - 150 && blank.x + high.get_x() <= table.x + 150
      && blank.y + low.get_y() >= table.y - 150 && blank.y + high.get_y() <= table.y + 150;
    shape.close();
    if (!contained) throw "The face-A-up blank overhangs its source table";
    final arm = BendingRobotGeometry(cell.arm).arm;
    final wound = [
      -0.8050260290560601,
      -2.3606591199887403,
      3.850306290533003,
      -4.6312398251240365,
      -3.9073629507626553,
      -2.3561944912465416
    ];
    final lifted = BendingRobotGeometry.leastWound(arm, BendingRobotGeometry.lifts(arm), wound);
    if (lifted == null) throw "The supported side pickup must retain a bounded equivalent joint lift";
    final original = arm.tcpPose(wound);
    final equivalent = arm.tcpPose(lifted);
    if (original.translation().sub(equivalent.translation()).norm() > 1e-10
      || original.rotation().angularDistance(equivalent.rotation()) > 1e-7) {
      throw "Changing joint winding must preserve the physical TCP pose";
    }
    final inverse = materia.motion.robot.BranchIk.of(arm, materia.motion.robot.HandlingPlanRunner.gripperTolerance());
    final seeds = BendingRobotGeometry.inverseSeeds(arm, inverse, original, wound);
    if (seeds.length == 0) throw "A reachable mounted-tool pose needs model-derived inverse branches";
    for (candidate in seeds) {
      final actual = arm.tcpPose(candidate);
      if (actual.translation().sub(original.translation()).norm() > 1e-7
        || actual.rotation().angularDistance(original.rotation()) > 1e-6) {
        throw "A model-derived bend seed must match the complete mounted TCP pose";
      }
    }
    final retained = BendingHandlingReach.solveFixed(arm, wound, original, {
      rootFromPress: Transform3.identity(),
      press: [],
      stock: []
    });
    for (index in 0...wound.length) {
      if (Math.abs(retained[index] - wound[index]) > 1e-8)
        throw "Ordinary carried handling must retain an already conditioned reference winding";
    }
    final unwound = BendingHandlingReach.solveFixed(arm, wound, original, {
      rootFromPress: Transform3.identity(),
      press: [],
      stock: []
    }, {
      preferUnwound: true
    });
    final unwoundPose = arm.tcpPose(unwound);
    var originalTurns = 0.0;
    var selectedTurns = 0.0;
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
