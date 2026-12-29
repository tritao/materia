@:access(WeldPlanningTests) class WeldPlanningMain {
  public static function main():Void {
    if (std.process.Environment.variable("PROCESSKIT_ORIENTATION_ONLY") == "1") {
      WeldPlanningTests.testOfflineOrientation();
      return;
    }
    if (std.process.Environment.variable("PROCESSKIT_PASS_PATH_ONLY") == "1") {
      WeldPassPathTests.run();
      return;
    }
    WeldPlanningTests.run();
    WeldPassPathTests.run();
    final cell = WeldPlanningTests.cell(null);
    final planning = materia.process.WeldingPlanRunner.planning(cell.clearance.arm ?? throw Exception("Missing arm"),
      2.0,
      cell.clearance);
    final planned = planning.planner.plan(WeldPlanningTests.seam(), cell.start);
    if (planned.checked == 0
      || planned.plan.length() < 0.099) {
      throw "Shared execution planner did not verify the full weld";
    }
    final end = planning.compiler.solver.forward(planned.endJoints);
    if (Math.sqrt(Math.pow(end.x - planned.retreat.x, 2) + Math.pow(end.y - planned.retreat.y,
      2) + Math.pow(end.z - planned.retreat.z,
      2)) > 0.0005) {
      throw "Verified final joints do not reach the retreat pose";
    }
    println("Shared welding motion factory: complete compiled motion passes");
  }
}
