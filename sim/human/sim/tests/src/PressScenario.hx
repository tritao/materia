import haxeon.animation.AnimationAsset;
import haxeon.animation.rig.HumanoidRig;
import materia.human.HumanBodyProxy;
import materia.human.HumanCharacter;
import materia.human.HumanDescription;
import materia.human.HumanLimb;
import materia.human.job.HumanJobSpec;
import materia.human.sim.HumanWorker;
import materia.spatial.Transform3;
import nativekit.scene.Scene;
import nativekit.sim.MotionType;
import nativekit.sim.MujocoSimWorld;
import nativekit.sim.SimSession;
import nativekit.sim.SimShape;

/** A wall panel at a height, turned about the worker, pressed with one hand. */
class PressScenario {
  /** The point on the panel's near face that the press is aimed at, in the world. */
  public final pressPoint:Array<Float>;

  function new(public final session:SimSession, final world:MujocoSimWorld, public final worker:HumanWorker,
      pressPoint:Array<Float>, public final hand:HumanLimb) {
    this.pressPoint = pressPoint;
  }

  /** `yaw` turns the panel about the worker's start, which faces +X; `height` is the panel centre's height in metres. */
  public static function build(hand:String, height:Float, yaw:Float):PressScenario {
    final asset = AnimationAsset.load("../../../anim/assets/quaternius/worker-ual.glb");
    final scene = Scene.create();
    final world = MujocoSimWorld.create(scene, {timestep: 1.0 / 60.0, physicsSubsteps: 4, gravity: [0.0, 0.0, -9.81]});
    final session = SimSession(scene, world.nativeHandle());
    final human = HumanCharacter(scene, asset, HumanoidRig.detect(asset), null, "presser");
    human.advance(0.0);
    final proxy = HumanBodyProxy.standard(human.pose, HumanDescription.measure(human.pose, human.height()));
    final worker = HumanWorker(session, human, proxy, Transform3(0, 0, 0));
    final halfThickness = 0.02;
    final distance = 1.5;
    final cosine = Math.cos(yaw);
    final sine = Math.sin(yaw);
    final center = [distance * cosine, distance * sine, height];
    session.createObject(MotionType.Static,
      SimShape.box(halfThickness, 0.12, 0.08),
      Transform3(center[0], center[1], center[2], 0.0, 0.0, Math.sin(yaw * 0.5), Math.cos(yaw * 0.5)));
    session.createObject(MotionType.Static, SimShape.box(6, 6, 0.1), Transform3(0, 0, -0.05));
    final targets = JobTargets();
    targets.boxes.set("panel", {center: center, halfExtents: [halfThickness, 0.12, 0.08], yaw: yaw});
    worker.runSpec(HumanJobSpec.parse('{"version":1,"loop":false,"steps":[{"action":"press","target":{"object":"panel","anchor":"front"},"hand":"'
      + hand + '"}]}'),
      targets,
      Map());
    // The near face, toward the worker, where the press lands.
    final face = [center[0] - halfThickness * cosine, center[1] - halfThickness * sine, height];
    return PressScenario(session, world, worker, face, hand == "left" ? ArmL : ArmR);
  }

  public function tick():Void {
    worker.advance();
    session.step();
  }
}
