import materia.assembly.AssemblyFrames;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.CollisionHullFacet;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;
import materia.machine.fluid.pneumatic.SuctionCup;
import materia.machine.fluid.pneumatic.VacuumControlValve;
import materia.machine.fluid.pneumatic.VacuumPressureSensor;
import materia.machine.robotics.ArmTool;
import materia.machine.robotics.EndEffector;
import materia.machine.robotics.EndEffectorPlate;
import materia.machine.robotics.RobotFlange;

/** Reference spreader and four long legs leave the populated plate's centre
 * clear. Geometry and pneumatic topology are real CAD; seal force, payload and
 * moment ratings remain open hardware inputs. No retention-physics claim.
 */
private class CabinetLifterFrame extends MachineComponent {
  final boxes:Array<Array<Float>>;
  public function new() {
    super("CABINET-LIFTER-FRAME-310x270x230", "Reference cabinet plate/cover lifter", "aluminium 6061", true);
    boxes = [
      [-35, -35, 0, 35, 35, 6],
      [-10, -10, 6, 10, 10, 100],
      [-10, -135, 80, 10, 135, 100],
      [-155, -135, 80, 155, -115, 100],
      [-155, 115, 80, 155, 135, 100]
    ];
    for (x in [-145.0, 145.0]) {
      for (y in [-125.0, 125.0]) boxes.push([x - 10, y - 10, 100, x + 10, y + 10, 220]);
    }
    addFacet(CollisionHullFacet.fromBoxes(boxes));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("contact", Face, AssemblyFrames.translation(0, 0, 230));
    addPort({name: "vacuum", kind: Vacuum, role: Consumer, iface: PushIn(4), required: true});
    for (i in 0...CabinetLifterTool.sites().length) {
      final p = CabinetLifterTool.sites()[i];
      addConnector('cup$i', Mount, AssemblyFrames.axial(p.x, p.y, 220));
      addPort({name: 'cup$i', kind: Vacuum, role: Supply, iface: PushIn(4), required: false});
      addBridge("vacuum", 'cup$i');
    }
    addConnector("valve", Mount, AssemblyFrames.axial(35, 0, 8));
    addConnector("sensor", Mount, AssemblyFrames.axial(-35, 0, 8));
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final labels = ["Tool plate", "Stem", "Spreader", "Left arm", "Right arm"];
    var leg = 0;
    return b.label(b.unionAll([for (k => box in boxes) b.label(b.boxBetween(box[0], box[3], box[1], box[4], box[2],
      box[5]), k < labels.length ? labels[k] : 'Leg ${++leg}')]), "Frame");
  }
}

private class CabinetLifterCup extends SuctionCup {
  public function new() {
    super(20, 10, null, null, materia.machine.component.PortInterface.PushIn(4));
    addFacet(CollisionHullFacet([CollisionHullFacet.cylinder(10, 0, 10)]));
  }
}

class CabinetLifterTool implements ArmTool {
  public function new() {}
  public static function sites():Array<{x:Float,
    y:Float}> return [for (x in [-145.0, 145.0]) for (y in [-125.0, 125.0]) {
      x: x,
      y: y
    }];
  public function expose(arm:materia.machine.assembly.MachineAssembly):Void {
    arm.exposeConnector("toolContact", "tool/frame", "contact");
    arm.exposePort("vacuum", "tool/valve", "vacuumIn");
    arm.exposePort("vacuumEnable", "tool/valve", "control");
  }
  public function build(flange:RobotFlange):EndEffector {
    final result = EndEffector();
    result.addComponent("plate", EndEffectorPlate(flange));
    result.addComponent("frame", CabinetLifterFrame());
    result.mount("plate", "robot");
    result.addMate("frame-mount", "fixed", "plate", "tool", "frame", "mount");
    result.addComponent("valve", VacuumControlValve(4));
    result.addComponent("sensor", VacuumPressureSensor(4));
    result.addMate("valve-mount", "fixed", "frame", "valve", "valve", "mount");
    result.addMate("sensor-mount", "fixed", "frame", "sensor", "sensor", "mount");
    result.connectPorts("valve-sensor", "valve", "vacuumOut", "sensor", "vacuumIn");
    result.connectPorts("sensor-manifold", "sensor", "vacuumOut", "frame", "vacuum");
    for (i in 0...sites().length) {
      result.addComponent('cup$i', CabinetLifterCup());
      result.addMate('cup$i-mount', "fixed", "frame", 'cup$i', 'cup$i', "mount");
      result.connectPorts('cup$i-vacuum', "frame", 'cup$i', 'cup$i', "vacuum");
      result.workingFrame('cup$i', 'cup$i', "contact");
    }
    result.exposePort("vacuum", "valve", "vacuumIn");
    result.exposePort("vacuumEnable", "valve", "control");
    result.workingFrame("contact", "frame", "contact", true);
    return result;
  }
}
