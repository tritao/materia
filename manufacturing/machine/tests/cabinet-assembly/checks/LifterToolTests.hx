import materia.cadbridge.robot.EndEffectorControls;
import materia.machine.robotics.RobotFlange;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

class LifterToolTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  public static function main():Void {
    final design = CabinetToolSet.reference(RobotFlange(50), CabinetToolSet.cabinetTools());
    final tool = design.configuration("lifter");
    final controls = EndEffectorControls.derive(tool, "lifter");
    check(controls.suctions.length == 4 && controls.vacuumChannel() != null && controls.vacuumSensor != null,
      "Lifter must reuse the shared four-contact vacuum control and pressure-feedback derivation");
    final vacuum = tool.upstream("tool/payload/valve", "vacuumIn");
    final control = tool.upstream("tool/payload/valve", "control");
    check(vacuum.external && vacuum.port.instanceId == "robot/master" && vacuum.port.portName == "vacuumIn"
      && control.external && control.port.instanceId == "robot/master" && control.port.portName == "vacuumEnableIn",
      "Vacuum and valve control must cross distinct typed changer services");
    final context = tool.solve();
    final tcp = tool.mountTFrame("contact", null, context).raw();
    for (i in 0...4) {
      final cup = tool.mountTFrame('cup$i', null, context).raw();
      check(Math.abs(cup.y - tcp.y) < 1e-8, "All four physical cup contacts must lie in the declared TCP plane");
      final p = CabinetLifterTool.sites()[i];
      check(Math.abs(Math.abs(cup.x - tcp.x) - Math.abs(p.x)) < 1e-8
        && Math.abs(Math.abs(cup.z - tcp.z) - Math.abs(p.y)) < 1e-8,
        "Actual cup mounts must preserve their declared spread");
    }
    final assets = CabinetToolExchange.prepare(CabinetScrewdrivingCell.scene(false, true, CabinetProduct().modules),
      CabinetToolSet.cabinetTools());
    final owner = CabinetToolExchange(assets);
    defer owner.dispose();
    owner.select("lifter");
    check(owner.active == "lifter" && owner.cell.parent("lifter/half") == "arm/tool/robot/master",
      "Actual certified dock transfer must mount the lifter on the same arm");
    final target = Transform3.from(Vec3(0, -0.5, 0.30), Quat(1, 0, 0, 0));
    owner.moveTool(target);
    final actual = owner.activeToolFrame();
    check(actual.translation().sub(target.translation()).norm() < 0.000005
      && actual.rotation().angularDistance(target.rotation()) < 0.00005,
      "Full-arm FK must reach the panel approach with the actual lifter calibration");
    // Explicit installed-route fixture, independent of the tool's commanded
    // pose. This check includes the completed harness volume, not bare modules.
    final product = CabinetProduct();
    final harnesses = CabinetHarnessPlan(product);
    final at = harnesses.target(owner.worldPose("work/backplate"));
    for (c in product.connections) {
      final member = "work/" + c.harness;
      owner.addProcessPart({id: member, pose: at, hulls: harnesses.solids(c.id)});
      owner.cell.attach(member, "work/backplate", Transform3.identity(),
        owner.worldPose("work/backplate").inverse().compose(at), 0.0005, 0.02);
    }
    final q = owner.planner.coordinates();
    check(owner.planner.certify(q, q),
      "Actual arm/lifter at the approach must also clear all installed harness CAD: " + owner.planner.failure);
    check(owner.cell.timeSeconds == owner.planner.timeSeconds && owner.cell.timeSeconds > 0,
      "Dock and approach must preserve the continuous planning clock");
    println('Lifter actual tool: four cup frames, typed vacuum/control/feedback, certified dock transfer, full-arm panel approach and populated harness clearance passed at ${owner.cell.timeSeconds} planning seconds.');
  }
}
