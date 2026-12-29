package materia.human.sim;

import haxeon.animation.AnimationAsset;
import haxeon.animation.rig.HumanoidRig;
import materia.human.HumanBodyProxy;
import materia.human.HumanCharacter;
import materia.human.HumanDescription;
import materia.human.action.Wait;
import materia.human.job.HumanJob;
import materia.human.job.HumanJobSpec;
import materia.human.job.HumanJobTargets;
import materia.human.sim.WorkforceScene.WorkforceWorker;
import materia.process.session.SessionCapabilities.SessionOwnerThread;
import materia.process.session.SessionMember;
import materia.robot.model.RobotModel;
import materia.robot.simulation.Simulation;
import materia.spatial.Transform3;
import nativekit.scene.Transform;
import nativekit.sim.SimObject;
import nativekit.sim.SimSession;

/** Robot models and live simulation handle shared with a workforce for link clearance tracking. */
typedef WorkforceRobots = {
  ids:Array<String>,
  models:Array<RobotModel>,
  simulation:Simulation
}

/** One worker with the character and asset it animates; the worker is set once it is built. */
class WorkforceEntry {
  public var worker:Null<HumanWorker>;

  public function new(public final id:String, public final character:HumanCharacter,
      public final asset:AnimationAsset) {}
}

/**
 * Every authored worker of one simulation session: built from the document's
 * worker objects together with the session, fed before each tick, presented to
 * the scene once per frame, and reset with the session.
 */
class HumanWorkforce implements SessionMember implements SessionOwnerThread {
  /** Workers draw into the owner's scene, so a workforce with workers keeps playback on the owner's thread. */
  public function needsOwnerThread():Bool return ids().length > 0;

  /** One line per problem, tagged with its worker, for the simulation's warning list. */
  public final warnings:Array<String> = [];
  final entries:Array<WorkforceEntry> = [];
  final warningsById:Map<String, Array<String>> = Map();

  function new(public final scene:WorkforceScene) {}

  /**
   * Builds a worker for every worker object in the scene, placed in `session`
   * among the environment objects. Throws when a worker cannot be built; nothing
   * made for the workers outlives a throw.
   */
  public static function build(session:SimSession,
      scene:WorkforceScene,
      workers:Array<WorkforceWorker>,
      targets:HumanJobTargets,
      objectsById:Map<String, SimObject>,
      robots:WorkforceRobots):HumanWorkforce {
    final workforce = HumanWorkforce(scene);
    try workforce.populate(session,
      workers, targets, objectsById, robots) catch (failure:Exception) {
      workforce.dispose();
      throw failure;
    }
    return workforce;
  }

  function populate(session:SimSession,
      workers:Array<WorkforceWorker>,
      targets:HumanJobTargets,
      objectsById:Map<String, SimObject>,
      robots:WorkforceRobots):Void {
    for (record in workers) {
      final data = record;
      final asset = AnimationAsset.load(record.assetPath);
      var character:HumanCharacter;
      try {
        final rig = HumanoidRig.detect(asset);
        character = HumanCharacter(scene.runtimeContentScene(), asset, rig, null, record.id);
      } catch (error:Exception) {
        asset.dispose();
        throw error;
      }
      // Register before construction so a failure removes this worker's scene nodes.
      final entry = WorkforceEntry(record.id, character, asset);
      entries.push(entry);
      character.advance(0.0);
      character.publish();
      final proxy = HumanBodyProxy.standard(character.pose,
        HumanDescription.measure(character.pose, character.height()));
      final rotation = record.rotation ?? [0.0, 0.0, 0.0, 1.0];
      final worker = HumanWorker(session,
        character,
        proxy,
        Transform3(record.x, record.y, 0.0, rotation[0], rotation[1], rotation[2], rotation[3]));
      entry.worker = worker;
      for (zoneId in data.zones) {
        final box = targets.box(zoneId);
        if (box == null) {
          final warning = 'Missing zone "$zoneId"';
          warnings.push('Worker "${record.id}": $warning');
          var perWorker = warningsById.get(record.id);
          if (perWorker == null) {
            perWorker = [];
            warningsById.set(record.id, perWorker);
          }
          perWorker.push(warning);
          continue;
        }
        final c = Math.cos(box.yaw);
        final t = Math.sin(box.yaw);
        final polygon:Array<Array<Float>> = [];
        for (corner in [[-1.0, -1.0], [1.0, -1.0], [1.0, 1.0], [-1.0, 1.0]]) {
          final x = corner[0] * box.halfExtents[0];
          final y = corner[1] * box.halfExtents[1];
          polygon.push([box.center[0] + c * x - t * y, box.center[1] + t * x + c * y]);
        }
        worker.addZone(HumanZone(zoneId, polygon));
      }
      for (robotIndex in 0...robots.models.length) {
        for (bound in RobotLinkBounds.shapes(robots.models[robotIndex])) {
          final linkIndex = bound.link;
          final offset = bound.offset;
          final radius = bound.radius;
          worker.addRobotLinkPose(robots.ids[robotIndex], () -> {
            final link = robots.simulation.linkPose(robotIndex, linkIndex);
            return RobotLinkBounds.worldCenter(link.position, link.rotation, offset);
          }, radius);
        }
      }
      try worker.runSpec(HumanJobSpec.parse(data.job), targets, objectsById) catch (failure:Exception) {
        final failed = HumanJob().add(Wait(1.0));
        worker.run(failed);
        failed.abort('Invalid worker job: $failure');
      }
    }
  }

  public function ids():Array<String> return [for (entry in entries) entry.id];

  @:borrowed public function worker(id:String):Null<HumanWorker> {
    for (entry in entries) {
      if (entry.id == id) return entry.worker;
    }
    return null;
  }

  /** The worker's readings as of the last tick, taken when asked: the telemetry panel draws them, the job does not use them. */
  public function signals(id:String):Null<HumanWorkerSignals> {
    final found = worker(id);
    return found?.readSignals();
  }

  public function warningsFor(id:String):Array<String> {
    final found = warningsById.get(id);
    return found?.copy() ?? [];
  }

  public function feed():Void {
    for (entry in entries) {
      final worker = entry.worker;
      worker?.advance();
    }
  }

  public function beforeReset():Void {}

  public function reset():Void {
    for (entry in entries) {
      final worker = entry.worker;
      if (worker != null) {
        worker.reset();
        entry.character.publish();
      }
    }
  }

  public function present():Void {
    for (entry in entries) {
      final worker = entry.worker;
      if (worker == null) continue;
      entry.character.publish();
      final matrix = worker.body.rootTransform();
      final transform = Transform.identity();
      for (index in 0...16) transform.set(index, matrix[index]);
      final transaction = scene.runtimeContentScene().beginTransaction();
      defer transaction.dispose();
      transaction.setTransform(entry.character.root, transform);
      transaction.commit();
      scene.publishRuntimeNodes(entry.character.changedNodes());
    }
  }

  /** Releases every worker and removes its character from the scene. */
  public function dispose(?releases:Array<() -> Void>):Void {
    if (entries.length == 0) return;
    for (entry in entries) entry.worker?.dispose();
    final transaction = scene.runtimeContentScene().beginTransaction();
    defer transaction.dispose();
    for (entry in entries) {
      final nodes = entry.character.changedNodes();
      nodes.reverse();
      for (node in nodes) transaction.destroyNode(node);
    }
    transaction.commit();
    scene.publishRuntimeNodes([]);
    for (entry in entries) {
      entry.character.dispose();
      entry.asset.dispose();
    }
    entries.truncate(0);
  }
}
