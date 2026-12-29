package materia.machine.welding;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;

/**
 * The swan neck of a robot MIG torch (`WeldingTorch`): the elbow at the bend and the neck, along +Z of its own frame.
 * It is mated to the torch's `neck` connector, which puts +Z along the nozzle's axis. Its own part, so that its collision
 * shape is the neck and not a hull around the whole bent torch.
 *
 * CAD frame: the elbow's centre at the origin, the neck along +Z. Connectors: `base` (the elbow's centre) and `nozzle` (the
 * neck's end, where `WeldingTorchNozzle` is mated).
 */
class WeldingTorchNeck extends MachineComponent {

  public function new(public final bendDegrees:Float = 45) {
    super('WELD-TORCH-NECK-${Dimension.format(bendDegrees)}DEG',
      'Robot MIG torch swan neck, ${Dimension.format(bendDegrees)} degrees',
      "brass",
      true);
    addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null), [
      materia.machine.component.Procurement.ProcurementCodec.choice("process", "MIG"),
      materia.machine.component.Procurement.ProcurementCodec.requirement("neckBend", "deg", null, null, bendDegrees)
    ]));
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("base", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("nozzle", Mount, AssemblyFrames.axial(0, 0, WeldingTorch.NECK_LENGTH));
    declareMass(WeldingTorch.NECK_MASS, Vector(0, 0, 0.5 * WeldingTorch.NECK_LENGTH));
  }

  override public function revisionFingerprint():Null<String> {
    final number = materia.machine.component.ComponentNumberKey.encode;
    return materia.machine.component.BomRevision.fingerprint(["WeldingTorchNeck", materialSpec(),
      number(bendDegrees)].join("|"), 1);
  }
  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return b.label(b.unionAll([
      b.label(b.sphere(Vector(), WeldingTorch.NECK_R), "Elbow"),
      b.label(b.cylinderZ(WeldingTorch.NECK_R, 0, WeldingTorch.NECK_LENGTH), "Neck")
    ]), "Swan neck");
}
