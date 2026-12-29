import materia.assembly.AssemblyFrames;
import materia.machine.component.BomRevision;
import materia.machine.component.ComponentDetail;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.component.Procurement.ProcurementCodec;
import materia.machine.component.ProcurementIntent;

/** Motor face plate with clearance around the screw journal, local +Z along the shaft. */
class PressMotorPlate extends MachineComponent {
  public function new() {
    super("PRESS-MOTOR-PLATE-80x80x10", "Bored press servo face plate", "steel", true);
    declareDrawingNumber("PRESS-MOTOR-PLATE");
    addFacet(ProcurementIntent(Make("steel fabrication and machining"), [
      ProcurementCodec.requirement("width", "mm", null, null, 80),
      ProcurementCodec.requirement("height", "mm", null, null, 80),
      ProcurementCodec.requirement("thickness", "mm", null, null, 10)
    ]));
    addFacet(EngineeringMetadata.assumed(""));
    addConnector("base", Mount, AssemblyFrames.translation(0, -40, 5));
    addConnector("motor", Mount, AssemblyFrames.axial(0, 0, 0));
  }

  override public function revisionFingerprint():Null<String>
    return BomRevision.fingerprint(["PRESS-MOTOR-PLATE", materialSpec(), "80x80x10"].join("|"), 1);

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final plate = b.label(b.boxBetween(-40, 40, -40, 40, 0, 10), "plate");
    return b.label(b.cutAll(plate, [b.cylinderZ(6.5, -1, 11)], ["journal-clearance"]), "Motor plate");
  }
}
