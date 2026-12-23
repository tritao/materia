package machinekit.hmi;

import cadkit.modeling.Plane;
import cadkit.modeling.Polygon;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import cadkit.parametric.recording.Outline;
import cadkit.threads.ThreadSpec;
import cadkit.threads.ThreadedFace.ThreadStart;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import machinekit.standard.FastenerThreads;

/**
 * An ISO 7380 button head socket screw, A2 stainless. Frame: the head's bearing face at z = 0, the domed head (with a hex
 * socket) above it and the shank below. The thread is a texture on the shank (`Threads.attach`), not geometry: the shank
 * is the nominal diameter, which is also the bore of its insert.
 */
class ButtonHeadScrew extends MachineComponent {
  public final name:String;
  public final diameter:Float;
  public final length:Float;
  public final headDiameter:Float;
  public final headHeight:Float;
  public final socketAcrossFlats:Float;
  public final socketDepth:Float;
  public final thread:ThreadSpec;

  public function new(name:String,
      diameter:Float,
      pitch:Float,
      length:Float,
      headDiameter:Float,
      headHeight:Float,
      socketAcrossFlats:Float,
      socketDepth:Float) {
    super('ISO7380-$name-$length', 'button head screw $name x $length', "stainless A2-70");
    this.name = name;
    this.thread = FastenerThreads.metric(diameter, pitch);
    this.diameter = diameter;
    this.length = length;
    this.headDiameter = headDiameter;
    this.headHeight = headHeight;
    this.socketAcrossFlats = socketAcrossFlats;
    this.socketDepth = socketDepth;
    addFacet(new machinekit.component.ProcurementIntent(Buy(null, null, "ISO 7380")));
  }

  /** M3 x `length`: 5.7 mm head, 1.65 high, 2 mm hex socket. */
  public static function m3(length:Float):ButtonHeadScrew return new ButtonHeadScrew("M3",
    3.0,
    0.5,
    length,
    5.7,
    1.65,
    2.0,
    1.0);

  /** M2.5 x `length`: 4.7 mm head, 1.4 high, 1.5 mm hex socket. */
  public static function m2_5(length:Float):ButtonHeadScrew return new ButtonHeadScrew("M2.5",
    2.5,
    0.45,
    length,
    4.7,
    1.4,
    1.5,
    0.8);

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var h = headDiameter / 2, k = headHeight;
    var head = new Outline(0, 0).line(h, 0).line(h, k * 0.45).line(h * 0.88, k * 0.8).line(h * 0.6, k * 0.97)
      .line(h * 0.3, k).line(0, k).close().turned(b);
    var shank = b.label(b.cylinderZ(diameter / 2, -length, 0), "Shank");
    var body = b.unionAll([
      b.label(head, "Head"),
      b.label(b.thread(shank, "cyl.side", thread, AxisMaximum, length), "Threaded shank")
    ]);
    var socket = b.extrude(b.polygon(Polygon.regular(6, socketAcrossFlats), Plane.XY().offset(k - socketDepth)),
      socketDepth + 0.1);
    return b.label(b.cutAll(b.label(body, "Screw"), [socket], ["Socket"]), "Hex socket");
  }
}
