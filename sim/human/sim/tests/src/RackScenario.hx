import haxeon.animation.AnimationAsset;
import haxeon.animation.rig.HumanoidRig;
import materia.human.HumanBodyProxy;
import materia.human.HumanCharacter;
import materia.human.HumanDescription;
import materia.human.HumanLimb;
import materia.human.HumanTargetBox;
import materia.human.job.HumanJobSpec;
import materia.human.sim.HumanWorker;
import materia.spatial.Transform3;
import nativekit.scene.Scene;
import nativekit.sim.MotionType;
import nativekit.sim.MujocoSimWorld;
import nativekit.sim.SimSession;
import nativekit.sim.SimShape;

/** How the rack and table are laid out: which hand fetches, the surfaces' height, and the layout's turn about the worker. */
typedef RackLayout = {
  /** "right", "left" or "both"; the part sits on a single hand's side, or between both hands. */
  var hand:String;
  /** Height of the surfaces' tops, in metres. */
  var surface:Float;
  /** Turn of the whole layout about the worker's start, in radians. */
  var yaw:Float;
  /** Half the part's side, in metres; 0.04 when not given. */
  @:optional var partHalf:Float;
  /** Half the part's extents (x, y, z) when it is not a cube; overrides partHalf. */
  @:optional var partSize:Array<Float>;
  /** Half the rack's and table's side, in metres; 0.2 when not given. */
  @:optional var surfaceHalf:Float;
  /** The character's glTF, relative to the tests' folder; the bundled Quaternius worker when not given. */
  @:optional var character:String;
}

private typedef RackSceneObjects = {
  part:nativekit.sim.SimObject,
  partStart:Array<Float>,
  placePoint:Array<Float>,
  rack:HumanTargetBox,
  table:HumanTargetBox
}

/** The rack-to-table job on a bare session: a worker fetches a part from a pedestal and sets it on a table. */
class RackScenario {
  public final part:nativekit.sim.SimObject;
  public final partStart:Array<Float>;
  public final placePoint:Array<Float>;
  public final rack:HumanTargetBox;
  public final table:HumanTargetBox;

  function new(public final session:SimSession,
      final world:MujocoSimWorld,
      public final worker:HumanWorker,
      objects:RackSceneObjects,
      public final layout:RackLayout) {
    part = objects.part;
    partStart = objects.partStart;
    placePoint = objects.placePoint;
    rack = objects.rack;
    table = objects.table;
  }

  /** The limb of the hand that does the work. */
  public function limb():HumanLimb return layout.hand == "left" ? ArmL : ArmR;

  /** Every hand that does the work. */
  public function limbs():Array<HumanLimb> return layout.hand == "both" ? [ArmL, ArmR] : [limb()];

  static function yawPose(x:Float, y:Float, z:Float, yaw:Float):Transform3 return Transform3(x,
    y,
    z,
    0.0,
    0.0,
    Math.sin(yaw * 0.5),
    Math.cos(yaw * 0.5));

  public static function build(restingOn:Bool = true, ?layout:RackLayout):RackScenario {
    if (layout == null) layout = {hand: "right", surface: 1.06, yaw: 0.0};
    final asset = AnimationAsset.load("../../../anim/assets/" + (layout.character ?? "quaternius/worker-ual.glb"));
    final rig = HumanoidRig.detect(asset);
    final scene = Scene.create();
    final world = MujocoSimWorld.create(scene, {timestep: 0.01, physicsSubsteps: 4, gravity: [0.0, 0.0, -9.81]});
    final session = SimSession(scene, world.nativeHandle());
    final human = HumanCharacter(scene, asset, rig, null, "worker");
    human.advance(0.0);
    final proxy = HumanBodyProxy.standard(human.pose, HumanDescription.measure(human.pose, human.height()));
    final worker = HumanWorker(session, human, proxy, Transform3(0.0, 0.0, 0.0));
    final side0 = layout.partHalf ?? 0.04;
    final half:Array<Float> = layout.partSize ?? [side0, side0, side0];
    final partHalf = half[2];
    final surface = layout.surface;
    final top = layout.surfaceHalf ?? 0.2;
    // The layout is built facing +X with the part on the working hand's side, then turned about the start.
    final side = if (layout.hand == "left") 1.0 else if (layout.hand == "both") 0.0 else -1.0;
    final cosine = Math.cos(layout.yaw);
    final sine = Math.sin(layout.yaw);
    final turned = function(x:Float, y:Float):Array<Float> return [cosine * x - sine * y, sine * x + cosine * y];
    final rackXY = turned(0.9, side * 0.2);
    final tableXY = turned(1.9, side * 0.2);
    final partStart = [rackXY[0], rackXY[1], surface + partHalf];
    final part = session.createObject(MotionType.Dynamic,
      SimShape.box(half[0], half[1], half[2]),
      Transform3(partStart[0], partStart[1], partStart[2]),
      0.1);
    session.createObject(MotionType.Static,
      SimShape.box(top, top, 0.05),
      yawPose(partStart[0], partStart[1], surface - 0.05, layout.yaw));
    session.createObject(MotionType.Static, SimShape.box(4.0, 4.0, 0.1), Transform3(0.0, 0.0, -0.05));
    final placePoint = [tableXY[0], tableXY[1], surface + partHalf];
    final tableObject = session.createObject(MotionType.Static,
      SimShape.box(top, top, 0.05),
      yawPose(placePoint[0], placePoint[1], surface - 0.05, layout.yaw));
    final targets = JobTargets();
    final rackBox:HumanTargetBox = {
      center: [partStart[0], partStart[1], surface - 0.05],
      halfExtents: [top, top, 0.05],
      yaw: layout.yaw
    };
    final tableBox:HumanTargetBox = {
      center: [placePoint[0], placePoint[1], surface - 0.05],
      halfExtents: [top, top, 0.05],
      yaw: layout.yaw
    };
    targets.boxes.set("part", {center: partStart.copy(), halfExtents: half.copy(), yaw: layout.yaw});
    targets.boxes.set("table", tableBox);
    targets.boxes.set("rack", rackBox);
    final objects:Map<String, nativekit.sim.SimObject> = Map();
    objects.set("part", part);
    objects.set("table", tableObject);
    final hand = ',"hand":"' + layout.hand + '"';
    worker.runSpec(HumanJobSpec.parse('{"version":1,"loop":false,"steps":[{"action":"pick","object":"part"' + hand
      + (restingOn
      ? ',"from":"rack"' : '') + '},{"action":"place","onto":"table"' + hand + '}]}'),
      targets,
      objects);
    return RackScenario(session, world, worker, {
      part: part,
      partStart: partStart,
      placePoint: placePoint,
      rack: rackBox,
      table: tableBox
    }, layout);
  }

  /** Feeds the worker and runs one tick; returns where the part is afterwards. */
  public function tick():Array<Float> {
    worker.advance();
    session.stepPaced();
    final captured = session.capture();
    final pose = captured.objectPose(part);
    captured.dispose();
    return [pose.x, pose.y, pose.z];
  }

}
