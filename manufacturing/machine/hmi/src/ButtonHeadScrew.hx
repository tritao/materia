package materia.machine.hmi;

import materia.cad.modeling.Plane;
import materia.cad.modeling.Polygon;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.parametric.recording.Outline;
import materia.cad.threads.ThreadSpec;
import materia.cad.threads.ThreadedFace.ThreadStart;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;
import materia.machine.standard.FastenerThreads;

/** Dimensions of an ISO 7380 button head socket screw. */
typedef ButtonHeadScrewSpec = {
  name:String,
  diameter:Float,
  pitch:Float,
  length:Float,
  headDiameter:Float,
  headHeight:Float,
  socketAcrossFlats:Float,
  socketDepth:Float
}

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

  public function new(spec:ButtonHeadScrewSpec) {
    this.name = spec.name;
    this.diameter = spec.diameter;
    this.length = spec.length;
    this.headDiameter = spec.headDiameter;
    this.headHeight = spec.headHeight;
    this.socketAcrossFlats = spec.socketAcrossFlats;
    this.socketDepth = spec.socketDepth;
    super('ISO7380-${spec.name}-${spec.length}', 'button head screw ${spec.name} x ${spec.length}', "stainless A2-70");
    this.thread = FastenerThreads.metric(spec.diameter, spec.pitch);
    addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, "ISO 7380")));
  }

  /** M3 x `length`: 5.7 mm head, 1.65 high, 2 mm hex socket. */
  public static function m3(length:Float):ButtonHeadScrew return ButtonHeadScrew({
    name: "M3",
    diameter: 3.0,
    pitch: 0.5,
    length: length,
    headDiameter: 5.7,
    headHeight: 1.65,
    socketAcrossFlats: 2.0,
    socketDepth: 1.0
  });

  /** M2.5 x `length`: 4.7 mm head, 1.4 high, 1.5 mm hex socket. */
  public static function m2_5(length:Float):ButtonHeadScrew return ButtonHeadScrew({
    name: "M2.5",
    diameter: 2.5,
    pitch: 0.45,
    length: length,
    headDiameter: 4.7,
    headHeight: 1.4,
    socketAcrossFlats: 1.5,
    socketDepth: 0.8
  });

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final h = headDiameter / 2;
    final k = headHeight;
    final head = Outline(0, 0).line(h, 0).line(h, k * 0.45).line(h * 0.88, k * 0.8).line(h * 0.6, k * 0.97)
      .line(h * 0.3, k).line(0, k).close().turned(b);
    final shank = b.label(b.cylinderZ(diameter / 2, -length, 0), "Shank");
    final body = b.unionAll([
      b.label(head, "Head"),
      b.label(b.thread(shank, "cyl.side", thread, AxisMaximum, length), "Threaded shank")
    ]);
    final socket = b.extrude(b.polygon(Polygon.regular(6, socketAcrossFlats), Plane.XY().offset(k - socketDepth)),
      socketDepth + 0.1);
    return b.label(b.cutAll(b.label(body, "Screw"), [socket], ["Socket"]), "Hex socket");
  }
}
