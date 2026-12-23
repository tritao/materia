import cadkit.modeling.Vector;
import machinekit.component.BomRevision;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentNumberKey;
import machinekit.component.Dimension;
import machinekit.component.EngineeringMetadata;
import machinekit.component.MachineComponent;
import machinekit.component.Procurement.ProcurementCodec;
import machinekit.component.ProcurementIntent;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** Lift beam with forward arms and integral hinge pins; its lower face is z=0. */
class PressGaugeLift extends MachineComponent {
  final halfSpacing:Float;

  public function new(halfSpacing:Float) {
    var drawing = 'PRESS-GAUGE-LIFT-${Dimension.format(halfSpacing)}';
    super(drawing, "Backgauge lift beam and finger hinges", "steel", true);
    this.halfSpacing = halfSpacing;
    declareDrawingNumber(drawing);
    addFacet(new ProcurementIntent(Make("steel fabrication and machining"), [
      ProcurementCodec.requirement("halfSpacing", "mm", null, null, halfSpacing)
    ]));
    addFacet(EngineeringMetadata.assumed(""));
    var rotation = new AssemblyFrame(0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0);
    addConnector("nutBracket", Mount, AssemblyFrames.translation(450, 53, 40));
    for (side in [-1, 1]) {
      var name = side < 0 ? "Left" : "Right";
      addConnector('block$name', Mount, AssemblyFrames.compose(AssemblyFrames.translation(side * 200, 20, 20),
        rotation));
      addConnector('finger$name', Mount, AssemblyFrames.axial(side * halfSpacing, -167, 20));
    }
  }

  override public function revisionFingerprint():Null<String>
    return BomRevision.fingerprint(["PRESS-GAUGE-LIFT", materialSpec(),
      ComponentNumberKey.encode(halfSpacing)].join("|"),
      1);

  override public function hasGeometry():Bool return true;

  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    var parts:Array<cadkit.parametric.Feature> = [
      b.label(b.boxBetween(-400, 400, -20, 20, 0, 40), "beam"),
      b.label(b.boxBetween(350, 400, 0, 33, 30, 40), "nut-bracket-pad")
    ];
    for (side in [-1, 1]) {
      var name = side < 0 ? "left" : "right";
      var x = side * halfSpacing;
      parts.push(b.label(b.boxBetween(x - 20, x + 20, -172, -20, 0, 17.5), '$name-arm'));
      parts.push(b.label(b.cylinderAlong(new Vector(x - 15, -167, 20), new Vector(1, 0, 0), 3, 0, 30), '$name-pin'));
    }
    return b.label(b.unionAll(parts), "Gauge lift");
  }
}
