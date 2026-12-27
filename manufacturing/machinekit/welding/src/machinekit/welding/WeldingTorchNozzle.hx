package machinekit.welding;

import cadkit.modeling.Vector;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

/**
 * The gas nozzle and contact tip of a robot MIG torch (`WeldingTorch`), along +Z of its own frame, mated to the end of the
 * swan neck (`WeldingTorchNeck`). Its own part, so that its collision shape is the nozzle and not a hull around the step
 * from the neck's radius to the nozzle's.
 *
 * CAD frame: the nozzle's base at the origin, the tip pointing along +Z. Connector `base`.
 */
class WeldingTorchNozzle extends MachineComponent {
  final bendDegrees:Float;
  public function new(bendDegrees:Float = 45) {
    super('WELD-TORCH-NOZZLE-${Dimension.format(bendDegrees)}DEG',
      'Robot MIG torch gas nozzle and contact tip',
      "brass",
      true);
    this.bendDegrees = bendDegrees;
    addFacet(new machinekit.component.ProcurementIntent(Buy(null, null, null), [
      machinekit.component.Procurement.ProcurementCodec.choice("process", "MIG"),
      machinekit.component.Procurement.ProcurementCodec.requirement("neckBend", "deg", null, null, bendDegrees)
    ]));
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    addConnector("base", Mount, AssemblyFrames.axial(0, 0, 0));
    declareMass(WeldingTorch.NOZZLE_MASS, new Vector(0, 0, 0.5 * WeldingTorch.NOZZLE_LENGTH));
  }

  override public function revisionFingerprint():Null<String> return machinekit.component.BomRevision.fingerprint([
    "WeldingTorchNozzle",
    materialSpec(),
    machinekit.component.ComponentNumberKey.encode(bendDegrees)
  ].join("|"), 1);

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var nozzle = WeldingTorch.NOZZLE_LENGTH;
    return b.label(b.unionAll([
      b.label(b.cylinderZ(WeldingTorch.NOZZLE_R, 0, nozzle), "Nozzle"),
      b.label(b.cylinderZ(WeldingTorch.TIP_R, nozzle, nozzle + WeldingTorch.TIP_PROTRUSION), "Tip")
    ]), "Nozzle and tip");
  }
}
