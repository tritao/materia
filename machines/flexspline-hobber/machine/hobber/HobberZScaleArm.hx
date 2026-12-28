package hobber;

import machinekit.component.BoltedFace;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.ManufacturingRoute;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/**
 * GE-Z-scale-arm; owns its stock, interfaces and manufacturing route.
 * The milled arm that carries the Z scale head off the Z saddle's back face: a bridge over the scale housing, a running gap
 * above its carrier plane, stepping down to a pad under the head. Recorded in its own frame, the head's seat (`frameFor`).
 */
class HobberZScaleArm extends HobberMadePart {
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final armRecipe = machinekit.cache.Once<ComponentType>();

  /** Its own recipe: the arm follows from the scale layout, so it has no inputs. */
  public static function armType():ComponentType return armRecipe.get(() -> ComponentType("machinekit.hobbing.z-scale-arm",
    [],
    _ -> HobberZScaleArm(HobberSkeleton.reference()), false,
    {materialEditable: false}).versioned(1).numbered(_ -> "HOBBER-GE-Z-SCALE-ARM")
    .procured(_ -> Make("steel fabrication and machining"))
    .requiring(_ -> route(HobberSkeleton.reference()).requirements()));

  /** The head's seat face in the Z saddle's native frame (the frame the arm used to be authored in). */
  static function headSeat(skeleton:HobberSkeleton):BoltedFace return HobberScales.carrierFace(HobberScales.z(skeleton),
    [
      0.0,
      0,
      HobberZSaddle.zSaddleOriginZ(skeleton)
    ],
    HobberScales.Z_ARM_THICKNESS - 1, HobberScales.Z_ARM_THICKNESS + HobberScales.RUNNING_CLEARANCE);

  /** The arm's own frame in the Z saddle's native frame: the head's seat, +Z into the arm. */
  public static function frameFor(skeleton:HobberSkeleton):AssemblyFrame return headSeat(skeleton).frame;

  /** The layout this arm is made for. */
  public final skeleton:HobberSkeleton;
  public function new(skeleton:HobberSkeleton) {
    super("GE-Z-scale-arm", ComponentValues());
    this.skeleton = skeleton;
    finish(true);
  }
  override public function componentType():Null<ComponentType> return armType();

  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    // From the Z saddle's back face (x 148) into the column channel; the housing stands beside the head with its free face in
    // the head's carrier plane, so the arm bridges over it a running gap above that plane and steps down to it only at the head.
    final z = HobberScales.z(skeleton);
    final face = HobberScales.headFace(z);
    final hb = HobberScales.carrierBox(z, HobberScales.HEAD_CARRIER_MARGIN);
    final toward = -HobberScales.zWallSign(skeleton);
    final toOwn = F.inverse(frameFor(skeleton));
    final gap = b.length("arm.gap",
      HobberScales.RUNNING_CLEARANCE).fixedBy("scale running clearance (HobberScales)").value;
    final thick = b.length("arm.thickness",
      HobberScales.Z_ARM_THICKNESS).fixedBy("arm section the scale layout gives (HobberScales)").value;
    function band(from:Float, to:Float):Array<Float> return toward > 0 ? [face[1] + from, face[1] + to] : [
      face[1] - to,
      face[1] - from
    ];
    final bridge = band(gap, gap + thick);
    final pad = band(0, gap + thick);
    final zr = [
      hb[4] - HobberZSaddle.zSaddleOriginZ(skeleton),
      hb[5] - HobberZSaddle.zSaddleOriginZ(skeleton)
    ];
    final over = b.label(HobberRecording.box(b, toOwn, {
      x0: 148,
      x1: hb[1],
      y0: bridge[0],
      y1: bridge[1],
      z0: zr[0],
      z1: zr[1]
    }), "Bridge");
    final under = b.label(HobberRecording.box(b, toOwn, {
      x0: hb[0],
      x1: hb[1],
      y0: pad[0],
      y1: pad[1],
      z0: zr[0],
      z1: zr[1]
    }), "Head pad");
    final arm = b.label(b.unionAll([over, under]), "Arm");
    HobberRecording.datum(b, "head", F.identity());
    return arm;
  }
  override public function machinable():Bool return true;
  override public function holes():Array<machinekit.component.ManufacturingRoute.RouteHole> return {derivedRouteHoles();
  };
  override public function manufacturingRoute():Null<ManufacturingRoute> return route(skeleton);

  static function route(skeleton:HobberSkeleton):ManufacturingRoute return {ManufacturingRoute.milled(1, "fine", [{
    name: "scale head seat, face",
    tolerance: HobberScales.z(skeleton).head.mounting().headParallelism,
    roughnessRa: 1.6
  }], 230);
  };
  override public function fasteningFaces():Array<BoltedFace> {
    final faces:Array<BoltedFace>= [];
    // The Z scale head's two M4 thread into the arm (10 thick) from the seat side.
    faces.push(headSeat(skeleton).at(recordedDatum("head")));
    return faces;
  }
}
