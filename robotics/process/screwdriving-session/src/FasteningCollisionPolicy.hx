package materia.process.screwdriving.session;

import materia.motion.planner.MotionPlanner;
import materia.process.screwdriving.SceneScrewDefinition.SceneScrew;
import materia.process.screwdriving.SceneScrewInvocation;
import materia.process.screwdriving.ScrewCollisionPolicy;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.process.session.MissionProcessSkill.MissionCollisionPolicy;
import materia.process.session.MissionProcessSkill.MissionPlanningContext;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.robot.collision.CollisionClearance;
import materia.robot.collision.CollisionSceneBuilder;

/** A screw that was lost and what the spindle may still touch while it withdraws from it. */
typedef ScrewEscape = {
  var screw:String;
  var link:String;
  var contacts:Array<String>;
}

/**
 * The screw contacts of a fastening mission's planned motions. `contactScrew` may touch the screwdriver's bit; `escape`
 * plans away from a screw that was lost.
 */
class FasteningCollisionPolicy implements MissionCollisionPolicy {
  public function new(final mission:SceneArtifactMission,
      final ownTools:Array<SceneArtifactRobotTool>,
      final contactScrew:Null<String> = null,
      final escape:Null<ScrewEscape> = null) {}

  public function apply(scene:CollisionSceneBuilder):Void {
    final screwConnections = fasteningCollisionConnections();
    final active = contactScrew;
    if (screwConnections.length == 0 && active == null) return;
    var bitMember:Null<String> = null;
    if (active != null) {
      final driverTools = [for (tool in ownTools) if (tool.kind == "screwdriver") tool];
      final driver = driverTools.length == 1 ? ScrewdrivingArtifact.screwdriver(driverTools[0]) : null;
      if (driver == null) {
        throw 'Fastening collision for "$active" needs exactly one screwdriver with CAD bit identity';
      }
      bitMember = driver.bitMember;
    }
    ScrewCollisionPolicy.apply(scene, screwConnections, active, bitMember, CollisionClearance.MARGIN);
  }

  // The CAD-seated spindle envelope can start close to the active screw;
  // refine its remaining checked contacts to prove approach and retreat.
  public function depthLimit():Null<Int> {
    if (escape != null) return 20;
    return contactScrew != null ? 16 : null;
  }

  public function planner(context:MissionPlanningContext):Null<MotionPlanner> {
    final lost = escape;
    if (lost == null) return null;
    final scene = context.scene;
    final build = context.build;
    final space = context.space;
    final reference = context.reference;
    final world = context.world;
    final modelLink = scene.bodies.model.bodyIndex(lost.link);
    if (modelLink < 0) throw 'Lost-screw escape has no spindle link "${lost.link}"';
    // Each physical member on the link is its own described body following it.
    final spindleObjects = [for (i in 0...scene.description.objects.length) if (scene.description.objects[i].body >= 0
      && scene.bodies.carrier(scene.description.objects[i].body) == modelLink) i];
    final screwObjects = [for (name in scene.contacts([lost.screw])) scene.object(name)];
    if (spindleObjects.length
      == 0) {
      throw 'Lost-screw escape has no collision geometry on spindle link "${lost.link}"';
    }
    if (screwObjects.length == 0) throw 'Lost-screw escape has no observed geometry for screw "${lost.screw}"';

    // The transition may start with the loose screw inside the usual margin.
    // Measure only the identified screw/spindle pairs and retain half of each
    // positive gap, capped at the normal contact margin.
    final pairs:Array<materia.collision.CollisionPair> = [];
    final pairIndices:Array<{first:Int, second:Int}> = [];
    final pairKeys = Map<String, Bool>();
    function addPairs(objects:Array<Int>):Void {
      for (first in spindleObjects) {
        for (second in objects) {
          if (first == second
            || scene.description.objects[first].body == scene.description.objects[second].body) {
            continue;
          }
          var a = first;
          var b = second;
          if (a > b) {
            final swap = a;
            a = b;
            b = swap;
          }
          final key = '$a\n$b';
          if (pairKeys.exists(key)) continue;
          pairKeys.set(key, true);
          pairIndices.push({first: a, second: b});
          final firstObject = scene.description.objects[a];
          final secondObject = scene.description.objects[b];
          pairs.push(materia.collision.CollisionPair(build.objects[a],
            build.objects[b],
            build.bodies[firstObject.body],
            build.bodies[secondObject.body]));
        }
      }
    }
    addPairs(screwObjects);
    final screwPairCount = pairs.length;
    final fixtureObjects = [for (name in scene.contacts(lost.contacts)) scene.object(name)];
    if (fixtureObjects.length == 0) throw "Lost-screw escape has no observed contact fixtures";
    addPairs(fixtureObjects);
    if (pairs.length == 0) throw "Lost-screw escape has no identified spindle contact pairs";

    // Pose the model at the measured start before querying the exact pairs.
    final _ = space.violation(reference);
    final distances = build.world.pairDistances(pairs);
    if (distances.length != pairs.length) throw "Lost-screw escape could not measure every named contact pair";
    final escapeMargins:Array<{first:Int, second:Int, margin:Float, air:Float, contact:Float}> = [];
    for (i in 0...pairIndices.length) {
      final pair = pairIndices[i];
      var margin = CollisionClearance.CONTACT_MARGIN;
      if (i < screwPairCount && distances[i].distance > 0) margin = Math.min(margin, distances[i].distance / 2);
      escapeMargins.push({
        first: build.objects[pair.first],
        second: build.objects[pair.second],
        margin: margin,
        air: scene.description.marginBetweenObjects(pair.first, pair.second),
        contact: scene.description.marginBetweenObjects(pair.first, pair.second, true)
      });
    }
    return ScrewEscapePlanner(space, space, context.kinematics, world, escapeMargins);
  }

  /** Rebuild exact screw/clamp and screw/thread pairs carried by CAD-derived fastening jobs. */
  function fasteningCollisionConnections():Array<{screw:String, member:String}> {
    final result:Array<{screw:String, member:String}> = [];
    final keys = Map<String, Bool>();
    function add(screw:String, member:String):Void {
      final key = '${screw.byteLength()}:$screw${member.byteLength()}:$member';
      if (keys.exists(key)) return;
      keys.set(key, true);
      result.push({screw: screw, member: member});
    }
    final jobs:Array<SceneScrew> = [], seenJobs = Map<String, Bool>();
    for (step in mission.steps) {
      if (ScrewdrivingArtifact.invocation(step) != null) {
        final job = SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(step),
          mission.steps);
        if (job != null && !seenJobs.exists(job.fastening)) {
          seenJobs.set(job.fastening, true);
          jobs.push(job);
        }
      }
    }
    if (jobs.length == 0) return result;
    for (job in jobs) {
      final replacement = job.recovery?.replacement?.screw;
      for (screw in [job.screw, replacement]) {
        if (screw != null) {
          add(screw, job.clamped);
          add(screw, job.frame);
        }
      }
    }
    return result;
  }
}
