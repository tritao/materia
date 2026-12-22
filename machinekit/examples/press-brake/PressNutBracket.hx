import machinekit.component.BomRevision;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentNumberKey;
import machinekit.component.Dimension;
import machinekit.component.EngineeringMetadata;
import machinekit.component.MachineComponent;
import machinekit.component.Procurement.ProcurementCodec;
import machinekit.component.ProcurementIntent;
import machinekit.motion.BallNut;
import materia.assembly.AssemblyFrames;

/** Counterbored flange bracket: the flange meets the shoulder, the screw clears the remaining plate. */
class PressNutBracket extends MachineComponent {
  final nut:BallNut;
  final width:Float;
  final depth:Float;

  public function new(nut:BallNut, width:Float = 100, depth:Float = 100) {
    var drawing = 'PRESS-NUT-BRACKET-${Dimension.format(width)}x${Dimension.format(depth)}';
    super(drawing, "Counterbored ball-nut bracket", "steel", true);
    declareDrawingNumber(drawing);
    addFacet(new ProcurementIntent(Make("steel fabrication and machining"), [
      ProcurementCodec.requirement("width", "mm", null, null, width),
      ProcurementCodec.requirement("depth", "mm", null, null, depth),
      ProcurementCodec.requirement("thickness", "mm", null, null, 16)
    ]));
    addFacet(EngineeringMetadata.assumed(""));
    this.nut = nut;
    this.width = width;
    this.depth = depth;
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

  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    var bracket = b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, 16), "bracket");
    return b.label(b.cutAll(bracket, [
      b.cylinderZ(nut.radialReach() + 0.05, -1, 8),
      b.cylinderZ(nut.screwDiameter / 2 + 0.5, 7, 17)
    ], [
      "flange-pocket",
      "screw-clearance"
    ]), "Nut bracket");
  }
}
