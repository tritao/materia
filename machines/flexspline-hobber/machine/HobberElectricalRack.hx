import hobber.HobberElectricalPanel;
import hobber.HobberSkeleton;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.machine.control.BissMaster;
import materia.machine.control.power.AcMains;
import materia.machine.control.power.AcRmsVoltage;
import materia.machine.control.power.DcCurrent;
import materia.machine.control.power.PhaseRmsCurrent;
import materia.machine.control.power.ThreePhaseDcSupply;
import materia.machine.control.power.ThreePhaseRectifier;
import materia.machine.design.DesignRequirement;
import materia.machine.motion.MotorDriver;
import materia.machine.motion.RotaryAxisSpec;

class HobberElectricalRack extends HobberUnit {

  public function new(skeleton:HobberSkeleton, tableSpec:RotaryAxisSpec) {
    super("electrical", skeleton);
    final supply = ThreePhaseRectifier(AcMains(ThreePhase, AcRmsVoltage(400), 50),
      DcCurrent(40),
      6,
      240,
      120,
      100,
      15000);
    // The rack is a free-standing floor unit with its own base plate on the floor, not part of the machine's structure (it was
    // mated to the bed's lifting seat 650 mm away); the wiring to the machine is by ports, not by a mate.
    addComponent("electricalPanel", HobberElectricalPanel(), layout.electricalPanelPose());
    fixedPart("powerSupply", supply, layout.electricalDevicePose(0, 130), "electricalPanel");
    exposePort("mains", "powerSupply", "mains");
    // The 48 V bus for the A actuator, from the same mains: it takes back what the actuator regenerates in a brake chopper and resistor.
    fixedPart("supply48",
      ThreePhaseDcSupply(AcMains(ThreePhase, AcRmsVoltage(400), 50), 48, 20, {
        outlets: 1,
        width: 125,
        height: 125,
        depth: 120,
        regenerativePower: 300
      }),
      layout.electricalDevicePose(-105, HobberElectricalPanel.ELECTRICAL_HEIGHT - 120), "electricalPanel");
    exposePort("mains48", "supply48", "mains");
    // The three sealed scales are read by a BiSS-C master module of the controller.
    fixedPart("bissMaster", BissMaster(4),
      layout.electricalDevicePose(110, HobberElectricalPanel.ELECTRICAL_HEIGHT - 120), "electricalPanel");
    final ids = ["Xdrive", "Zdrive", "Ydrive", "table-drive", "hob-drive"];
    for (i in 0...ids.length) {
      final id = ids[i];
      fixedPart(id + "-driver", MotorDriver("GENERIC-400V-SERVO-AMP",
        PhaseRmsCurrent(id == "table-drive" ? tableSpec.number("peakCurrent") : 20)),
        layout.electricalDevicePose(-140 + (i % 3) * 140, 300 + (i / 3).toInt() * 250), "electricalPanel");
      connectPorts(id + "-power", "powerSupply", "power" + (i + 1), id + "-driver", "power");
    }

  }

}
