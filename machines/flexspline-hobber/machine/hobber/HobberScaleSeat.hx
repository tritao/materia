package hobber;

import materia.cad.modeling.Vector;
import materia.cad.modeling.Plane;
import materia.machine.component.BoltedFace;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.ManufacturingRoute;
import materia.machine.component.RouteHoles;
import materia.machine.structural.GroundStock;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import hobber.HobberScales.HobberScaleAxis;
import std.thread.Once;

/**
 * GE-X-scale-seat; owns its stock, interfaces and manufacturing route.
 * The ground bar a sealed linear scale's housing is bolted to (X or Z). Recorded in its own frame (`frameFor`): the centre of
 * the bar's housing-side face, +Z into the bar, +X along the scale. The housing sits off-centre across the bar, at the
 * `housing` datum. Its four tapped housing holes are a recorded step; its hole table and its bolted face read the same holes.
 */
class HobberScaleSeat extends HobberMadePart {
  static final seatRecipe = Once<ComponentType>();

  /** Its own recipe: which axis; the bar follows from the scale and its housing. */
  public static function seatType():ComponentType return seatRecipe.get(() -> ComponentType("machinekit.hobbing.scale-seat",
    [P.choice("axis", ["X", "Z"], "X")], v -> HobberScaleSeat(HobberSkeleton.reference(), v.token("axis")),
    false, {materialEditable: false}).versioned(1)
    .numbered(v -> 'HOBBER-GE-${v.token("axis")}-SCALE-SEAT').procured(_ -> Make("steel fabrication and machining"))
    .requiring(_ -> route(HobberSkeleton.reference()).requirements()));

  /** The housing face in the part datum frame, +Z into the bar. */
  static function housingFrame(axis:HobberScaleAxis):AssemblyFrame return HobberScales.seatFace(axis, [0.0, 0, 0],
    HobberScales.SEAT_BAR).frame;

  /** The bar's corners' bounds in `frame` (lows, then highs). */
  static function barBounds(axis:HobberScaleAxis, frame:AssemblyFrame):{lo:Array<Float>, hi:Array<Float>} {
    final toFrame = F.inverse(frame),
      box = barBox(axis),
      lo = [
        Math.POSITIVE_INFINITY,
        Math.POSITIVE_INFINITY,
        Math.POSITIVE_INFINITY
      ],
      hi = [
        Math.NEGATIVE_INFINITY,
        Math.NEGATIVE_INFINITY,
        Math.NEGATIVE_INFINITY
      ];
    for (x in [box[0], box[3]]) {
      for (y in [box[1], box[4]]) {
        for (z in [box[2], box[5]]) {
          final p = F.transformPoint(toFrame, x, y, z), v = [p.x, p.y, p.z];
          for (i in 0...3) {
            lo[i] = Math.min(lo[i], v[i]);
            hi[i] = Math.max(hi[i], v[i]);
          }
        }
      }
    }
    return {lo: lo, hi: hi};
  }

  /** The seat's own frame in the part datum frame: the housing face moved to the centre of the bar's face. */
  public static function frameFor(axis:HobberScaleAxis):AssemblyFrame {
    final housing = housingFrame(axis);
    final b = barBounds(axis, housing);
    return F.compose(housing, F.translation((b.lo[0] + b.hi[0]) / 2, (b.lo[1] + b.hi[1]) / 2, b.lo[2]));
  }
  /** The seat bar under a scale housing as a box (it is authored in the work frame, so no origin shift). */
  public static function barBox(axis:HobberScaleAxis):Array<Float> {
    final b = axis.seatBar;
    if (b == null) throw "Scale " + axis.id + " has no seat bar";
    return [b[0], b[2], b[4], b[1], b[3], b[5]];
  }
  /** The layout this seat is made for. */
  public final skeleton:HobberSkeleton;
  public function new(skeleton:HobberSkeleton, axis:String = "X") {
    if (axis != "X" && axis != "Z") throw "Unknown scale seat";
    super("GE-" + axis + "-scale-seat", ComponentValues().setToken("axis", axis));
    this.skeleton = skeleton;
    finish(true);
  }
  override public function componentType():Null<ComponentType> return seatType();

  /** The housing holes in this bar's frame. */
  function housingHoles():Array<materia.cad.parametric.HoleSpec> {
    final toOwn = F.inverse(frameFor(scaleAxis()));
    return [for (hole in HobberScales.seatHoles(scaleAxis(), HobberScales.SEAT_BAR)) RouteHoles.spec(hole, toOwn)];
  }

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final frame = frameFor(scaleAxis());
    final bounds = barBounds(scaleAxis(), frame);
    final lo = bounds.lo;
    final hi = bounds.hi;
    var bar:Null<materia.cad.parametric.Feature> = null;
    b.group("Stock", () -> {
      final length = b.length("bar.length", hi[0] - lo[0]).derivedBy("scale housing length plus its end lands");
      final width = b.length("bar.width", hi[1] - lo[1]).fixedBy("ground flat bar width");
      final thickness = b.length("bar.thickness", hi[2] - lo[2]).fixedBy("ground flat bar thickness");
      bar = b.label(b.block(length, width, thickness), "Ground bar");
    });
    final housing = F.transformPoint(F.inverse(frame), housingFrame(scaleAxis()).x, housingFrame(scaleAxis()).y,
      housingFrame(scaleAxis()).z);
    b.datum("housing", Plane(Vector(housing.x, housing.y, housing.z), Vector.X(), Vector.Z()));
    if (bar == null) throw "Scale seat stock was not created";
    return b.label(b.holes(bar, housingHoles()), "Housing holes");
  }
  function scaleAxis():HobberScaleAxis return designId == "GE-X-scale-seat"
    ? HobberScales.x(skeleton) : HobberScales.z(skeleton);
  override public function machinable():Bool return false;
  /** The hole table: the recorded housing holes. */
  override public function holes():Array<materia.machine.component.ManufacturingRoute.RouteHole> return [for (hole in housingHoles())
    {
      final name = hole.name;
      if (name == null) throw "Scale seat hole has no name";
      RouteHoles.route(hole, name);
    }];
  override public function manufacturingRoute():Null<ManufacturingRoute> return route(skeleton);

  static function route(skeleton:HobberSkeleton):ManufacturingRoute return {
  // Ground bar: the housing's mounting face parallelism comes from the datasheet (0.1 over the length), the grinding gives 0.01.
  ManufacturingRoute.groundStock(GroundStock.bar(HobberScales.SEAT_BAR_WIDTH, HobberScales.SEAT_BAR),
    [{
      name: "housing seat, tapped holes (ground after cutting)",
      tolerance: HobberScales.x(skeleton).housing.mounting().housingParallelism,
      roughnessRa: null
    }]);
  };
  override public function fasteningFaces():Array<BoltedFace> {
    final faces:Array<BoltedFace>= [];
    faces.push(HobberScales.seatFace(scaleAxis(), [0.0, 0, 0], HobberScales.SEAT_BAR).at(recordedDatum("housing")));
    return faces;
  }
}
