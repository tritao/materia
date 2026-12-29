import materia.assembly.AssemblyFrames;
import materia.machine.component.BomRevision;
import materia.machine.component.ComponentDetail;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.component.Procurement.ProcurementCodec;
import materia.machine.component.ProcurementIntent;

/** Sheet enclosure with two mounting trays; all electronics sit on a tray rather than in free space. */
class PressCabinet extends MachineComponent {
  public function new() {
    super("PRESS-CABINET-350x400x205", "Press electrical cabinet with two trays", "steel", true);
    declareDrawingNumber("PRESS-CABINET");
    addFacet(ProcurementIntent(Make("steel fabrication and machining"), [
      ProcurementCodec.requirement("width", "mm", null, null, 350),
      ProcurementCodec.requirement("depth", "mm", null, null, 400),
      ProcurementCodec.requirement("height", "mm", null, null, 205)
    ]));
    addFacet(EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.translation(175, 0, 0));
    addConnector("power", Mount, AssemblyFrames.axial(0, -100, 110));
    for (index in 1...4) addConnector('driver$index', Mount, AssemblyFrames.axial(0, -140 + (index - 1) * 120, 10));
  }

  override public function revisionFingerprint():Null<String>
    return BomRevision.fingerprint(["PRESS-CABINET", materialSpec(), "350x400x205"].join("|"), 1);

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final parts:Array<materia.cad.parametric.Feature> = [
      b.label(b.boxBetween(-175, 175, -200, 200, 0, 10), "floor"),
      b.label(b.boxBetween(-175, 175, -200, 200, 200, 205), "roof"),
      b.label(b.boxBetween(-170, 170, -195, 195, 100, 110), "upper-tray")
    ];
    for (side in [-1, 1]) {
      final x = side * 172.5;
      final y = side * 197.5;
      parts.push(b.label(b.boxBetween(x - 2.5, x + 2.5, -200, 200, 10, 200), side < 0 ? "left" : "right"));
      parts.push(b.label(b.boxBetween(-170, 170, y - 2.5, y + 2.5, 10, 200), side < 0 ? "front" : "rear"));
    }
    return b.label(b.unionAll(parts), "Cabinet");
  }
}
