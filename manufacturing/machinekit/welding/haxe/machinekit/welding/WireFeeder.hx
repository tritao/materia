package machinekit.welding;

import cadkit.modeling.Vector;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

/** Wire feeder for a robot torch: a closed box with the wire spool and drive rolls inside. It
 * takes weld current, shielding gas and control from the power source and passes them, with the
 * wire, on to the torch.
 *
 * CAD frame: a box centred over its origin in X and Y, standing on its base at z=0. Connector:
 * `mount` (the base, +Y along +Z). Ports: `power`, `gas` and `control` inlets, and the supplies
 * `torchPower`, `torchGas`, `torchControl` and `torchWire`.
 */
class WireFeeder extends MachineComponent {
  public final width:Float;
  public final length:Float;
  public final height:Float;
  /**
   * The wire it feeds, in millimetres, and its top speed in metres per minute. `depositionEfficiency` is the fraction of
   * the melted wire that reaches the weld (the rest is spatter and fume): a property of the wire and its shielding gas,
   * which `SOLID_WIRE_EFFICIENCY` gives for solid steel wire in argon-CO2. The weld recipe and the simulated weld both take
   * it from here, through the scene's torch block.
   */
  public final wireDiameterMm:Float;
  public final maxSpeedMPerMin:Float;
  public final depositionEfficiency:Float;
  public static inline final SOLID_WIRE_EFFICIENCY:Float = 0.95;

  public function new(width:Float = 160,
      length:Float = 400,
      height:Float = 250,
      wireDiameterMm:Float = 1.2,
      maxSpeedMPerMin:Float = 20,
      depositionEfficiency:Float = SOLID_WIRE_EFFICIENCY) {
    if (!(width > 0) || !(length > 0) || !(height > 0)) throw "Wire feeder needs positive dimensions";
    if (!(wireDiameterMm > 0) || !(maxSpeedMPerMin > 0)) throw "Wire feeder needs a positive wire diameter and speed";
    super('WIRE-FEEDER-${Dimension.format(width)}x${Dimension.format(length)}x${Dimension.format(height)}',
      "Wire feeder for robot MIG torch, 4-roll drive",
      "painted steel",
      true);
    this.width = width;
    this.length = length;
    this.height = height;
    this.wireDiameterMm = wireDiameterMm;
    this.maxSpeedMPerMin = maxSpeedMPerMin;
    this.depositionEfficiency = depositionEfficiency;
    addFacet(new machinekit.component.ProcurementIntent(Buy(null, null, null), [
      machinekit.component.Procurement.ProcurementCodec.requirement("wireDiameter", "mm", null, null, wireDiameterMm),
      machinekit.component.Procurement.ProcurementCodec.requirement("wireSpeed", "m/min", maxSpeedMPerMin),
      machinekit.component.Procurement.ProcurementCodec.requirement("driveRolls", "1", null, null, 4)
    ]));
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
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
    addFacet(new WireFeedFacet(wireDiameterMm, maxSpeedMPerMin, depositionEfficiency));
    declareMass(14, new Vector(0, 0, height / 2));
  }

  override public function revisionFingerprint():Null<String> {
    var number = machinekit.component.ComponentNumberKey.encode;
    var inputs = [
      "WireFeeder",
      materialSpec(),
      number(width),
      number(length),
      number(height),
      number(wireDiameterMm),
      number(maxSpeedMPerMin),
      number(depositionEfficiency)
    ];
    return machinekit.component.BomRevision.fingerprint(inputs.join("|"), 1);
  }
  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return b.label(b.boxBetween(-width / 2, width / 2, -length / 2, length / 2, 0, height), "Case");
}
