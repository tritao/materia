package materia.machine.screwdriving;

import materia.assembly.AssemblyFrames;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;

/** Assumed controller cabinet; program slots carry no invented tightening recipes. */
class TighteningController extends MachineComponent {
  public function new(?programs:Array<Int>, controlInterface:TighteningControlInterface = DiscreteIO) {
    super("CUSTOM-TIGHTENING-CONTROLLER", "Tightening controller cabinet", "steel", true);
    addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null), [
      materia.machine.component.Procurement.ProcurementCodec.choice("controlInterface", '$controlInterface'),
      materia.machine.component.Procurement.ProcurementCodec.requirement("inputVoltage", "V", null, null, 230),
      materia.machine.component.Procurement.ProcurementCodec.requirement("programs", "1",
        programs?.length ?? 4)
    ]));
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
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
    addFacet(TighteningSupplyFacet(programs ?? [1, 2, 3, 4], controlInterface));
  }
  override public function revisionFingerprint():Null<String> {
    final supply = TighteningSupplyFacet.of(this);
    if (supply == null) return null;
    return materia.machine.component.BomRevision.fingerprint([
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
