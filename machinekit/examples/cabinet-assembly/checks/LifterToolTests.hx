import machinekit.robot.EndEffectorControls;
import machinekit.robotics.RobotFlange;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

class LifterToolTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  public static function main():Void {
    var design = CabinetToolSet.reference(new RobotFlange(50), CabinetToolSet.cabinetTools());
    var tool = design.configuration("lifter"), controls = EndEffectorControls.derive(tool, "lifter");
    check(controls.suctions.length == 4 && controls.vacuumChannel() != null && controls.vacuumSensor != null,
      "Lifter must reuse the shared four-contact vacuum control and pressure-feedback derivation");
    var vacuum = tool.upstream("tool/payload/valve", "vacuumIn"),
      control = tool.upstream("tool/payload/valve", "control");
    check(vacuum.external && vacuum.port.instanceId == "robot/master" && vacuum.port.portName == "vacuumIn"
      && control.external && control.port.instanceId == "robot/master" && control.port.portName == "vacuumEnableIn",
      "Vacuum and valve control must cross distinct typed changer services");
    var context = tool.solve(), tcp = tool.mountTFrame("contact", null, context).raw();
    for (i in 0...4) {
      var cup = tool.mountTFrame('cup$i', null, context).raw();
      check(Math.abs(cup.y - tcp.y) < 1e-8, "All four physical cup contacts must lie in the declared TCP plane");
      var p = CabinetLifterTool.sites()[i];
      check(Math.abs(Math.abs(cup.x - tcp.x) - Math.abs(p.x)) < 1e-8
        && Math.abs(Math.abs(cup.z - tcp.z) - Math.abs(p.y)) < 1e-8,
        "Actual cup mounts must preserve their declared spread");
    }
    var assets = CabinetToolExchange.prepare(CabinetScrewdrivingCell.scene(false, true, new CabinetProduct().modules),
      CabinetToolSet.cabinetTools());
    var owner = new CabinetToolExchange(assets);
    try {
      owner.select("lifter");
      check(owner.active == "lifter" && owner.cell.parent("lifter/half") == "arm/tool/robot/master",
        "Actual certified dock transfer must mount the lifter on the same arm");
      var target = Transform3.from(new Vec3(0, -0.5, 0.30), new Quat(1, 0, 0, 0));
      owner.moveTool(target);
      var actual = owner.activeToolFrame();
      check(actual.translation().sub(target.translation()).norm() < 0.000005
        && actual.rotation().angularDistance(target.rotation()) < 0.00005,
        "Full-arm FK must reach the panel approach with the actual lifter calibration");
      // Explicit installed-route fixture, independent of the tool's commanded
      // pose. This check includes the completed harness volume, not bare modules.
      var product = new CabinetProduct(),
        harnesses = new CabinetHarnessPlan(product),
        at = harnesses.target(owner.worldPose("work/backplate"));
      for (c in product.connections) {
        var member = "work/" + c.harness;
        owner.addProcessPart({id: member, pose: at, hulls: harnesses.solids(c.id)});
        owner.cell.attach(member, "work/backplate", Transform3.identity(),
          owner.worldPose("work/backplate").inverse().compose(at), 0.0005, 0.02);
      }
      var q = owner.planner.coordinates();
      check(owner.planner.certify(q, q),
        "Actual arm/lifter at the approach must also clear all installed harness CAD: " + owner.planner.failure);
      check(owner.cell.timeSeconds == owner.planner.timeSeconds && owner.cell.timeSeconds > 0,
        "Dock and approach must preserve the continuous planning clock");
      println('Lifter actual tool: four cup frames, typed vacuum/control/feedback, certified dock transfer, full-arm panel approach and populated harness clearance passed at ${owner.cell.timeSeconds} planning seconds.');
      owner.dispose();
    } catch (error:Exception) {
      owner.dispose();
      throw error;
    }
  }
}
