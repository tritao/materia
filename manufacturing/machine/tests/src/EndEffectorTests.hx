import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.InertiaTensor;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.assembly.MachineAssembly.AssemblyBomMass;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;
import materia.machine.robotics.EndEffector;
import materia.machine.robotics.EndEffectorFrames;

private class EndEffectorTestPart extends MachineComponent {
  public function new(name:String, mass:Float, ?mountFrame:AssemblyFrame) {
    super(name, name, "steel", true);
    addConnector("mount", Mount, mountFrame ?? AssemblyFrames.identity());
    addConnector("tip", Mount, AssemblyFrames.translation(0, 20, 0));
    declareMass(mass, Vector(0, 0, 0), InertiaTensor(1, 0, 0, 2, 0, 3));
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> return b.block(2, 2, 2);
}

class EndEffectorTests {
  static function close(actual:Float, expected:Float,
      label:String):Void if (Math.abs(actual - expected) > 1e-6) throw '$label: expected $expected, got $actual';

  static function fails(action:() -> Void, fragment:String):Void {
    try action() catch (e:Exception) {
      if (!'$e'.contains(fragment)) throw 'Expected "$fragment", got $e';
      return;
    }
    throw 'Expected failure containing "$fragment"';
  }

  public static function run():Void {
    final tool = EndEffector();
    tool.addComponent("plate", EndEffectorTestPart("PLATE", 2));
    tool.addComponent("cup", EndEffectorTestPart("CUP", 1));
    tool.mount("plate", "mount");
    tool.addMate("cup-mate", "fixed", "plate", "tip", "cup", "mount");
    tool.addMemberConnector("cup", "contact", AssemblyFrames.translation(0, 10, 0));
    tool.addBomItem({partNumber: "TUBE", description: "Attached tube", quantity: 1, material: "polyurethane"},
      1,
      Attached(1, "cup", Vector(0, 10, 0)));
    tool.workingFrame("contact", "cup", "contact", true);
    tool.validate();
    final tcp = tool.mountTFrame("contact");
    close(tcp.raw().y, 30, "contact y");
    final mass = tool.massPropertiesAtMount();
    close(mass.mass, 4, "mass");
    close(mass.centreOfMass.y, 12.5, "centre y");
    final robot = EndEffectorFrames.toRobotFrame(tcp);
    close(robot.z, 0.03, "robot metres");
    final approach = EndEffectorFrames.approachYToZ(tcp.raw());
    final axis = AssemblyFrames.transformVector(approach, 0, 0, 1);
    close(axis.z, 1, "robot approach rotation");

    final rotated = EndEffector();
    final half = Math.sqrt(0.5);
    rotated.addComponent("plate",
      EndEffectorTestPart("ROTATED", 2, AssemblyFrame(10, 0, 0, 0, 0, half, half)));
    rotated.mount("plate", "mount");
    rotated.workingFrame("tip", "plate", "tip", true);
    rotated.validate();
    final rotatedFrame = rotated.mountTFrame("tip");
    close(rotatedFrame.raw().x, 20, "rotated TCP x");
    close(rotatedFrame.raw().y, 10, "rotated TCP y");
    final rotatedMass = rotated.massPropertiesAtMount();
    close(rotatedMass.centreOfMass.x, 0, "rotated mass x");
    close(rotatedMass.centreOfMass.y, 10, "rotated mass y");
    if (rotatedMass.inertia == null) throw "Expected rotated inertia";
    final inertia = rotatedMass.inertia;
    close(inertia.xx, 2, "rotated inertia xx");
    close(inertia.yy, 1, "rotated inertia yy");

    final broken = EndEffector();
    broken.group("Tool");
    broken.addComponent("plate", EndEffectorTestPart("BROKEN", 1));
    broken.workingFrame("bad", "absent", "tip");
    final findings = broken.check().items;
    if (findings.length != 2 || findings[0].code != "eoat.missing-mount" || findings[1].code != "eoat.invalid-frame"
      || findings[1].subject != "bad") {
      throw "End effector diagnostics must collect mount and frame faults";
    }
    broken.diagnostics.error("transmission.parts", "plate", "A source part cannot rebuild");
    final copiedBroken = EndEffector();
    broken.copyInto(copiedBroken);
    if (copiedBroken.diagnostics.items.length != 1 || copiedBroken.diagnostics.items[0].code
      != "transmission.parts") {
      throw "End effector copies must retain diagnostic findings";
    }

    final missing = EndEffector();
    missing.addComponent("plate", EndEffectorTestPart("PLATE", 1));
    fails(() -> missing.validate(), "mount");
    final floating = EndEffector();
    floating.addComponent("plate", EndEffectorTestPart("PLATE", 1));
    floating.addComponent("cup", EndEffectorTestPart("CUP", 1));
    floating.mount("plate", "mount");
    fails(() -> floating.validate(), "not attached");
    final unknown = EndEffector();
    unknown.addComponent("plate", EndEffectorTestPart("PLATE", 1));
    unknown.mount("plate", "mount");
    unknown.workingFrame("bad", "plate", "missing");
    fails(() -> unknown.validate(), "Unknown connector");
  }
}
