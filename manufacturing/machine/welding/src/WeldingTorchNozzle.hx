package materia.machine.welding;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;

/**
 * The gas nozzle and contact tip of a robot MIG torch (`WeldingTorch`), along +Z of its own frame, mated to the end of the
 * swan neck (`WeldingTorchNeck`). Its own part, so that its collision shape is the nozzle and not a hull around the step
 * from the neck's radius to the nozzle's.
 *
 * CAD frame: the nozzle's base at the origin, the tip pointing along +Z. Connector `base`.
 */
class WeldingTorchNozzle extends MachineComponent {
  public function new(final bendDegrees:Float = 45) {
    super('WELD-TORCH-NOZZLE-${Dimension.format(bendDegrees)}DEG',
      'Robot MIG torch gas nozzle and contact tip',
      "brass",
      true);
    addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null), [
      materia.machine.component.Procurement.ProcurementCodec.choice("process", "MIG"),
      materia.machine.component.Procurement.ProcurementCodec.requirement("neckBend", "deg", null, null, bendDegrees)
    ]));
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("base", Mount, AssemblyFrames.axial(0, 0, 0));
    declareMass(WeldingTorch.NOZZLE_MASS, Vector(0, 0, 0.5 * WeldingTorch.NOZZLE_LENGTH));
  }

  override public function revisionFingerprint():Null<String> return materia.machine.component.BomRevision.fingerprint([
    "WeldingTorchNozzle",
    materialSpec(),
    materia.machine.component.ComponentNumberKey.encode(bendDegrees)
  ].join("|"), 1);

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final nozzle = WeldingTorch.NOZZLE_LENGTH;
    return b.label(b.unionAll([
      b.label(b.cylinderZ(WeldingTorch.NOZZLE_R, 0, nozzle), "Nozzle"),
      b.label(b.cylinderZ(WeldingTorch.TIP_R, nozzle, nozzle + WeldingTorch.TIP_PROTRUSION), "Tip")
    ]), "Nozzle and tip");
  }
}
