package machinekit.milling;

import machinekit.assembly.MachineAssembly;
import machinekit.component.ComponentValues;
import machinekit.control.ControlCabinet;
import machinekit.motion.MotorDriver;
import machinekit.power.AcMains;
import machinekit.power.DcCurrent;
import machinekit.power.PhaseRmsCurrent;
import machinekit.power.ThreePhaseRectifier;
import materia.assembly.AssemblyFrames as F;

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
    cabinet = new ControlCabinet(body);
    var width = cabinet.n("width"), depth = cabinet.n("depth"), height = cabinet.n("height"), wall = cabinet.n("wall");
    var rows = cabinet.parameterCount("dinRows"), pitch = height / (rows + 1);
    addComponent("body", cabinet);
    // Units stand on the back wall's rails: their height up the wall, their depth out toward the door.
    var onRail = [1.0, 0, 0, 0, 0, 1, 0, -1, 0], back = -depth / 2 + wall + 7.5, row = 1, x = -width / 2 + 2 * wall;
    function mount(id:String, unit:machinekit.component.MachineComponent, unitWidth:Float):Void {
      if (x + unitWidth > width / 2 - 2 * wall) {
        row++;
        x = -width / 2 + 2 * wall;
      }
      if (row > rows) throw "Drive cabinet rows are full";
      var pose = F.fromRotationMatrix(x + unitWidth / 2, back, row * pitch, onRail);
      x += unitWidth + GAP;
      addComponent(id, unit, pose);
      addMemberConnector("body", 'to-$id', pose);
      addMemberConnector(id, "seat", F.identity());
      addMate('$id-on-rail', Fixed, "body", 'to-$id', id, "seat");
    }
    var rectifier = new ThreePhaseRectifier(mains, supply, amplifiers.length, 240, 120, 100, regenerativePower);
    mount("supply", rectifier, rectifier.width);
    exposePort("mains", "supply", "mains");
    var k = 1;
    for (a in amplifiers) {
      var amplifier = new MotorDriver(a.designation, a.current);
      mount(a.id, amplifier, amplifier.rating.width);
      connectPorts('${a.id}-power', "supply", 'power$k', a.id, "power");
      k++;
    }
    exposeConnector("floor", "body", "mount");
  }
}
