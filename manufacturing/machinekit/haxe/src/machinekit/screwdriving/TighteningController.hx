package machinekit.screwdriving;

import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

/** Assumed controller cabinet; program slots carry no invented tightening recipes. */
class TighteningController extends MachineComponent {
  public function new(?programs:Array<Int>, controlInterface:TighteningControlInterface = DiscreteIO) {
    super("CUSTOM-TIGHTENING-CONTROLLER", "Tightening controller cabinet", "steel", true);
    addFacet(new machinekit.component.ProcurementIntent(Buy(null, null, null), [
      machinekit.component.Procurement.ProcurementCodec.choice("controlInterface", '$controlInterface'),
      machinekit.component.Procurement.ProcurementCodec.requirement("inputVoltage", "V", null, null, 230),
      machinekit.component.Procurement.ProcurementCodec.requirement("programs", "1",
        programs == null ? 4 : programs.length)
    ]));
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    addConnector("base", Mount, AssemblyFrames.axial(0, 0, 0));
    addPort({
      name: "mains",
      kind: ElectricalPower,
      role: Consumer,
      iface: ScrewdrivingInterfaces.mains(),
      required: true
    });
    addPort({
      name: "toolPower",
      kind: ElectricalPower,
      role: Supply,
      iface: ScrewdrivingInterfaces.tool(),
      required: false
    });
    addPort({name: "tool", kind: Signal, role: Supply, iface: ScrewdrivingInterfaces.tool(), required: false});
    addPort({
      name: "control",
      kind: Signal,
      role: Consumer,
      iface: ScrewdrivingInterfaces.control(controlInterface),
      required: true
    });
    addFacet(new TighteningSupplyFacet(programs == null ? [1, 2, 3, 4] : programs, controlInterface));
  }
  override public function revisionFingerprint():Null<String> {
    var supply = TighteningSupplyFacet.of(this);
    if (supply == null) return null;
    return machinekit.component.BomRevision.fingerprint([
      "TighteningController",
      materialSpec(),
      '${supply.controlInterface}',
      supply.programs.join(",")
    ].join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return b.label(b.boxBetween(-125, 125, -100, 100, 0, 400), "Cabinet");
}
