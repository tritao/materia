import materia.cad.modeling.Part;
import materia.machine.component.BomRevision;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentNumberKey;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.component.Procurement.ProcurementCodec;
import materia.machine.component.ProcurementIntent;
import materia.machine.structural.FrameAssembly;
import materia.machine.structural.RectTube;

/** Purchased floor service-rack envelope; detachable valve clamps are removed for withdrawal. */
class SheetValveServiceStand extends MachineComponent {
  final frame:FrameAssembly;
  final stations:Array<Float>;
  final ids:Array<String> = [];
  public function new(x:Float, ys:Array<Float>) {
    super("SHEET-VALVE-SERVICE-RACK", "Assumed floor valve service rack", "steel", false);
    stations = ys.copy();
    frame = FrameAssembly();
    addFacet(ProcurementIntent(Buy(null, null, null), [
      ProcurementCodec.requirement("length", "mm", null, null, ys[ys.length - 1] - ys[0] + 200),
      ProcurementCodec.requirement("height", "mm", null, null, 470)
    ]));
    addFacet(EngineeringMetadata.assumed(""));
    final tube = RectTube(25, 25, 2);
    function member(id:String, a:Array<Float>, b:Array<Float>):Void {
      frame.point(id + "a", a[0], a[1], a[2]);
      frame.point(id + "b", b[0], b[1], b[2]);
      frame.member(id, id + "a", id + "b", tube);
      ids.push(id);
    }
    final first = ys[0] - 100;
    final last = ys[ys.length - 1] + 100;
    // Keep the longitudinal bar below the manifold outlet/trunk envelope.
    final barZ = 75.0;
    member("bar", [x, first, barZ], [x, last, barZ]);
    for (i in 0...2) {
      final y = i == 0 ? first : last;
      member('leg$i', [x, y, 25], [x, y, barZ]);
      member('foot$i', [x - 150, y, 12.5], [x + 150, y, 12.5]);
    }
    for (i in 0...ys.length) {
      final y = ys[i];
      member('arch${i}a', [x, y - 80, barZ], [x, y - 80, 470]);
      member('arch${i}b', [x, y + 80, barZ], [x, y + 80, 470]);
      member('arch${i}top', [x, y - 80, 470], [x, y + 80, 470]);
    }
  }
  override public function revisionFingerprint():Null<String> {
    final inputs = ["SheetValveServiceStand", materialSpec()];
    for (station in stations) inputs.push(ComponentNumberKey.encode(station - stations[0]));
    return BomRevision.fingerprint(inputs.join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function geometry(detail:ComponentDetail = Preview):Part {
    final parts = [for (id in ids) frame.geometry(id)];
    final result = Part.fuseAll(parts);
    for (p in parts) p.close();
    return result;
  }
}
