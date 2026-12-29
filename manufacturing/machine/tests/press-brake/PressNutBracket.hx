import materia.assembly.AssemblyFrames;
import materia.machine.component.BomRevision;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentNumberKey;
import materia.machine.component.Dimension;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.component.Procurement.ProcurementCodec;
import materia.machine.component.ProcurementIntent;
import materia.machine.motion.BallNut;

/** Counterbored flange bracket: the flange meets the shoulder, the screw clears the remaining plate. */
class PressNutBracket extends MachineComponent {

  public function new(final nut:BallNut, final width:Float = 100, final depth:Float = 100) {
    final drawing = 'PRESS-NUT-BRACKET-${Dimension.format(width)}x${Dimension.format(depth)}';
    super(drawing, "Counterbored ball-nut bracket", "steel", true);
    declareDrawingNumber(drawing);
    addFacet(ProcurementIntent(Make("steel fabrication and machining"), [
      ProcurementCodec.requirement("width", "mm", null, null, width),
      ProcurementCodec.requirement("depth", "mm", null, null, depth),
      ProcurementCodec.requirement("thickness", "mm", null, null, 16)
    ]));
    addFacet(EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.translation(0, 0, 0));
    addConnector("nut", Mount, AssemblyFrames.axial(0, 0, 8));
  }

  override public function revisionFingerprint():Null<String>
    return BomRevision.fingerprint([
      "PRESS-NUT-BRACKET",
      materialSpec(),
      ComponentNumberKey.encode(width),
      ComponentNumberKey.encode(depth),
      ComponentNumberKey.encode(nut.flangeDiameter),
      ComponentNumberKey.encode(nut.screwDiameter)
    ].join("|"), 1);

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final bracket = b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, 16), "bracket");
    return b.label(b.cutAll(bracket, [
      b.cylinderZ(nut.radialReach() + 0.05, -1, 8),
      b.cylinderZ(nut.screwDiameter / 2 + 0.5, 7, 17)
    ], [
      "flange-pocket",
      "screw-clearance"
    ]), "Nut bracket");
  }
}
