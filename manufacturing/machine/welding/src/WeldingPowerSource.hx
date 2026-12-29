package materia.machine.welding;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;

/** Single-phase MIG/MAG power source for robot welding. It runs from 230 V mains, passes the
 * shielding gas through to the feeder, and takes its trigger and setpoints from the robot's
 * controller.
 *
 * CAD frame: a box centred over its origin in X and Y, standing on its base at z=0, front toward
 * +Y. Connector: `base` (+Y along +Z). Ports: the `mains` inlet, the `gas` inlet and `control`
 * inlet, the weld output sockets `weldPositive` (to the feeder) and `weldNegative` (the work
 * lead), and the pass-throughs `gasOut` and `feederControl`.
 */
class WeldingPowerSource extends MachineComponent {
  /** The port the work lead leaves by, which the work clamp's lead plugs into. */
  public static inline final WORK_LEAD:String = "weldNegative";

  /** Arc power delivered per watt drawn from the mains: about 0.88 for an inverter source. */
  public final efficiency:Float;

  public function new(public final maxCurrentA:Float = 350,
      public final width:Float = 600,
      public final depth:Float = 300,
      public final height:Float = 450,
      efficiency:Float = 0.88) {
    if (!(efficiency > 0 && efficiency <= 1)) throw "Welding power source needs an efficiency in (0, 1]";
    if (!(maxCurrentA > 0) || !(width > 0)
      || !(depth > 0) || !(height > 0)) {
      throw "Welding power source needs a positive rating and dimensions";
    }
    super('WELD-SOURCE-${Dimension.format(maxCurrentA)}A-230V',
      'MIG/MAG power source, ${Dimension.format(maxCurrentA)} A, 230 V single-phase',
      "painted steel",
      true);
    this.efficiency = efficiency;
    addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null), [
      materia.machine.component.Procurement.ProcurementCodec.choice("process", "MIG/MAG"),
      materia.machine.component.Procurement.ProcurementCodec.requirement("weldingCurrent", "A", maxCurrentA),
      materia.machine.component.Procurement.ProcurementCodec.requirement("inputVoltage", "V", null, null, 230),
      materia.machine.component.Procurement.ProcurementCodec.choice("inputPhase", "single")
    ]));
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("base", Mount, AssemblyFrames.axial(0, 0, 0));
    addPort({name: "mains", kind: ElectricalPower, role: Consumer, iface: WeldingInterfaces.mains(), required: true});
    addPort({name: "gas", kind: Gas, role: Consumer, iface: WeldingInterfaces.gas(), required: true});
    addPort({name: "control", kind: Signal, role: Consumer, iface: WeldingInterfaces.control(), required: true});
    addPort({
      name: "weldPositive",
      kind: ElectricalPower,
      role: Supply,
      iface: WeldingInterfaces.weldCable(),
      required: false
    });
    addPort({
      name: "weldNegative",
      kind: ElectricalPower,
      role: Supply,
      iface: WeldingInterfaces.weldCable(),
      required: false
    });
    addPort({name: "gasOut", kind: Gas, role: Supply, iface: WeldingInterfaces.gas(), required: false});
    addPort({name: "feederControl", kind: Signal, role: Supply, iface: WeldingInterfaces.control(), required: false});
    addBridge("gas", "gasOut");
    addBridge("control", "feederControl");
    addFacet(WeldingSupplyFacet([Mig, Mag], maxCurrentA, AnalogIo, efficiency));
    declareMass(55, Vector(0, 0, 0.4 * height));
  }

  override public function revisionFingerprint():Null<String> {
    final number = materia.machine.component.ComponentNumberKey.encode;
    final inputs = [
      "WeldingPowerSource",
      materialSpec(),
      number(width),
      number(depth),
      number(height),
      number(maxCurrentA),
      number(efficiency)
    ];
    return materia.machine.component.BomRevision.fingerprint(inputs.join("|"), 1);
  }
  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, height), "Case");
}
