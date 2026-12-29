package materia.machine.milling;

import materia.assembly.AssemblyFrames as F;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentValues;
import materia.machine.control.ControlCabinet;
import materia.machine.control.power.AcMains;
import materia.machine.control.power.DcCurrent;
import materia.machine.control.power.PhaseRmsCurrent;
import materia.machine.control.power.ThreePhaseRectifier;
import materia.machine.motion.MotorDriver;

/** One servo amplifier in the cabinet: its member id, catalogue designation and current limit. */
typedef MillAmplifier = {id:String, designation:String, current:PhaseRmsCurrent};

/**
  A mill's drive cabinet: the `ControlCabinet` body ("body", its open front +Y), a rectifier ("supply") feeding a DC bus
  from the mains, and one amplifier per servo, all on the DIN rows in order from the bottom left. The supply's mains port
  is exposed as "mains"; the machine records each servo against its amplifier (`MachineAssembly.addMotor`).

  The rectifier stands for the amplifiers' own input stages as one bus, the convention the drive model checks against.
 **/
class MillDriveCabinet extends MachineAssembly {
  /** Clearance between units on a DIN row, mm. */
  public static inline final GAP:Float = 10;

  public final cabinet:ControlCabinet;

  public function new(mains:AcMains, supply:DcCurrent, regenerativePower:Float, amplifiers:Array<MillAmplifier>,
      ?body:ComponentValues) {
    super();
    cabinet = ControlCabinet(body);
    final width = cabinet.n("width");
    final depth = cabinet.n("depth");
    final height = cabinet.n("height");
    final wall = cabinet.n("wall");
    final rows = cabinet.parameterCount("dinRows");
    final pitch = height / (rows + 1);
    addComponent("body", cabinet);
    // Units stand on the back wall's rails: their height up the wall, their depth out toward the door.
    final onRail = [1.0, 0, 0, 0, 0, 1, 0, -1, 0];
    final back = -depth / 2 + wall + 7.5;
    var row = 1;
    var x = -width / 2 + 2 * wall;
    function mount(id:String, unit:materia.machine.component.MachineComponent, unitWidth:Float):Void {
      if (x + unitWidth > width / 2 - 2 * wall) {
        row++;
        x = -width / 2 + 2 * wall;
      }
      if (row > rows) throw "Drive cabinet rows are full";
      final pose = F.fromRotationMatrix(x + unitWidth / 2, back, row * pitch, onRail);
      x += unitWidth + GAP;
      addComponent(id, unit, pose);
      addMemberConnector("body", 'to-$id', pose);
      addMemberConnector(id, "seat", F.identity());
      addMate('$id-on-rail', Fixed, "body", 'to-$id', id, "seat");
    }
    final rectifier = ThreePhaseRectifier(mains, supply, amplifiers.length, 240, 120, 100, regenerativePower);
    mount("supply", rectifier, rectifier.width);
    exposePort("mains", "supply", "mains");
    var k = 1;
    for (a in amplifiers) {
      final amplifier = MotorDriver(a.designation, a.current);
      mount(a.id, amplifier, amplifier.rating.width);
      connectPorts('${a.id}-power', "supply", 'power$k', a.id, "power");
      k++;
    }
    exposeConnector("floor", "body", "mount");
  }
}
