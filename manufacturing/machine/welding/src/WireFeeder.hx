package materia.machine.welding;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;

/** Wire feeder for a robot torch: a closed box with the wire spool and drive rolls inside. It
 * takes weld current, shielding gas and control from the power source and passes them, with the
 * wire, on to the torch.
 *
 * CAD frame: a box centred over its origin in X and Y, standing on its base at z=0. Connector:
 * `mount` (the base, +Y along +Z). Ports: `power`, `gas` and `control` inlets, and the supplies
 * `torchPower`, `torchGas`, `torchControl` and `torchWire`.
 */
class WireFeeder extends MachineComponent {
  /**
   * The wire it feeds, in millimetres, and its top speed in metres per minute. `depositionEfficiency` is the fraction of
   * the melted wire that reaches the weld (the rest is spatter and fume): a property of the wire and its shielding gas,
   * which `SOLID_WIRE_EFFICIENCY` gives for solid steel wire in argon-CO2. The weld recipe and the simulated weld both take
   * it from here, through the scene's torch block.
   */
  public final wireDiameterMm:Float;
  public static inline final SOLID_WIRE_EFFICIENCY:Float = 0.95;

  public function new(public final width:Float = 160,
      public final length:Float = 400,
      public final height:Float = 250,
      wireDiameterMm:Float = 1.2,
      public final maxSpeedMPerMin:Float = 20,
      public final depositionEfficiency:Float = SOLID_WIRE_EFFICIENCY) {
    if (!(width > 0) || !(length > 0) || !(height > 0)) throw "Wire feeder needs positive dimensions";
    if (!(wireDiameterMm > 0) || !(maxSpeedMPerMin > 0)) throw "Wire feeder needs a positive wire diameter and speed";
    super('WIRE-FEEDER-${Dimension.format(width)}x${Dimension.format(length)}x${Dimension.format(height)}',
      "Wire feeder for robot MIG torch, 4-roll drive",
      "painted steel",
      true);
    this.wireDiameterMm = wireDiameterMm;
    addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null), [
      materia.machine.component.Procurement.ProcurementCodec.requirement("wireDiameter", "mm", null, null,
        wireDiameterMm),
      materia.machine.component.Procurement.ProcurementCodec.requirement("wireSpeed", "m/min", maxSpeedMPerMin),
      materia.machine.component.Procurement.ProcurementCodec.requirement("driveRolls", "1", null, null, 4)
    ]));
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addPort({name: "power",
      kind: ElectricalPower, role: Consumer, iface: WeldingInterfaces.weldCable(), required: true});
    addPort({name: "gas", kind: Gas, role: Consumer, iface: WeldingInterfaces.gas(), required: true});
    addPort({name: "control", kind: Signal, role: Consumer, iface: WeldingInterfaces.control(), required: true});
    addPort({
      name: "torchPower",
      kind: ElectricalPower,
      role: Supply,
      iface: WeldingInterfaces.weldCable(),
      required: false
    });
    addPort({name: "torchGas", kind: Gas, role: Supply, iface: WeldingInterfaces.gas(), required: false});
    addPort({name: "torchControl", kind: Signal, role: Supply, iface: WeldingInterfaces.control(), required: false});
    addPort({name: "torchWire", kind: Wire, role: Supply, iface: WeldingInterfaces.wireLiner(), required: false});
    addBridge("power", "torchPower");
    addBridge("gas", "torchGas");
    addBridge("control", "torchControl");
    addFacet(WireFeedFacet(wireDiameterMm, maxSpeedMPerMin, depositionEfficiency));
    declareMass(14, Vector(0, 0, height / 2));
  }

  override public function revisionFingerprint():Null<String> {
    final number = materia.machine.component.ComponentNumberKey.encode;
    final inputs = [
      "WireFeeder",
      materialSpec(),
      number(width),
      number(length),
      number(height),
      number(wireDiameterMm),
      number(maxSpeedMPerMin),
      number(depositionEfficiency)
    ];
    return materia.machine.component.BomRevision.fingerprint(inputs.join("|"), 1);
  }
  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return b.label(b.boxBetween(-width / 2, width / 2, -length / 2, length / 2, 0, height), "Case");
}
