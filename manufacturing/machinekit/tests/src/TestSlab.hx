import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.BoltedFace;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;

/** A box between two corners that states its bolted faces, optionally with a vertical bore; for tests of covers and removals. */
class TestSlab extends MachineComponent {
  final min:Array<Float>;
  final max:Array<Float>;
  final faces:Array<BoltedFace>;
  final bore:Null<{x:Float, y:Float, diameter:Float}>;

  public function new(name:String, min:Array<Float>, max:Array<Float>, ?faces:Array<BoltedFace>, ?bore:{
    x:Float,
    y:Float,
    diameter:Float
  }) {
    super("TEST-SLAB-" + name, "Test slab " + name, "steel", true);
    this.min = min;
    this.max = max;
    this.faces = faces == null ? [] : faces;
    this.bore = bore;
  }

  override public function fasteningFaces():Array<BoltedFace> return faces;
  override public function machinable():Bool return true;
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var body:Feature = b.label(b.boxBetween(min[0], max[0], min[1], max[1], min[2], max[2]), "body");
    final cut = bore;
    if (cut != null) body = b.subtract(body, b.cylinderZ(cut.diameter / 2, min[2] - 1, max[2] + 1, cut.x, cut.y));
    return body;
  }
}
