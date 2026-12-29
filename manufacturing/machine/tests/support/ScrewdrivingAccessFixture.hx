package materia.machine.testing;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.PosedParts;
import materia.machine.process.screwdriving.ScrewdrivingMission.ScrewAccess;
import materia.machine.screwdriving.Fastening;
import materia.machine.standard.ScrewFastener;
import materia.process.screwdriving.SceneScrewDefinition.SceneScrew;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.project.SceneArtifact.SceneArtifactRobotTool;

private typedef AccessPose = {
  var label:String;
  var member:String;
  var frame:AssemblyFrame;
  var feed:Float;
  var held:Bool;
  var threaded:Bool;
  var template:String;
};

/** Checks actual CAD arm/tool solids and identified supplies at qualified contact and retreat poses. */
class ScrewdrivingAccessFixture implements ScrewAccess {
  final feed:String;
  final tcpMember:String;
  final tcpConnector:String;
  final joints:Array<String>;
  final limits:Array<{lower:Float, upper:Float}>;
  final moving:Array<String>;
  final fixed:Array<String>;
  final carrierGroup:Int;
  final bodyGroups:Array<Int>;
  final allowed:Map<String, Bool> = [];

  public function new(final cell:ScrewdrivingCellFixture,
      final state:AssemblyState,
      final jobs:Array<SceneScrew>,
      final supplies:Array<ScrewdrivingExecutionFixture.ScrewStaging>,
      final parts:PosedParts,
      final metres:Float,
      tool:SceneArtifactRobotTool) {
    final capacity = ScrewdrivingArtifact.screwdriver(tool);
    if (capacity == null) throw "Access needs a declared screwdriver capability";
    feed = capacity.feedJoint;
    tcpMember = tool.contact.occurrence;
    tcpConnector = tool.contact.connector;
    final spindle = capacity.spindleJoint;
    joints = [for (i in 1...7) 'arm/j$i'];
    limits = [for (spec in cell.arm.specs) {
      lower: spec.lower, upper: spec.upper
    }];
    moving = [for (item in cell.components()) if (item.id.startsWith("arm/")) item.id];
    fixed = [for (item in cell.components()) if (!item.id.startsWith("arm/")) item.id];
    final model = state.model.kinematics.model;
    bodyGroups = materia.kinematics.KinematicBodyPairs.rigidGroups(model);
    final identified = [for (joint in state.definition.joints) if (joint.id == spindle) joint];
    if (identified.length != 1) throw "Access needs its identified spindle joint";
    final carrier = model.bodyIndex(identified[0].child);
    if (carrier < 0) throw "Access lost its spindle carrier body";
    carrierGroup = bodyGroups[carrier];
    for (id in moving) {
      if (model.bodyIndex(id) < 0) throw 'Access model has no CAD member "$id"';
    }
    for (pair in materia.kinematics.KinematicBodyPairs.of(model)) {
      allowed.set('${pair.a}:${pair.b}', true);
      allowed.set('${pair.b}:${pair.a}', true);
    }
  }

  public function problem(fastening:Fastening):Null<String> {
    final selected = [for (job in jobs) if (job.fastening == fastening.name()) job];
    if (selected.length != 1) return "access has no unique qualified job";
    final saved = [for (joint in joints) state.joint(joint)];
    final savedFeed = state.joint(feed);
    var result:Null<String> = null;
    try result = check(selected[0]) catch (error:Exception) result = '$error';
    for (i in 0...joints.length) state.setJoint(joints[i], saved[i]);
    state.setJoint(feed, savedFeed);
    return result;
  }

  function template(body:String):String {
    final found = [for (supply in supplies) if (supply.body == body) supply];
    if (found.length != 1) throw 'Supply "$body" has no unique presenter template';
    return found[0].template;
  }

  function world(member:String, frame:AssemblyFrame):AssemblyFrame {
    final local = AssemblyFrame(frame.x / metres, frame.y / metres, frame.z / metres, frame.qx, frame.qy, frame.qz,
      frame.qw);
    return AssemblyFrames.compose(state.worldPose(member), local);
  }

  function check(job:SceneScrew):Null<String> {
    final targets:Array<AccessPose> = [];
    final primary = template(job.screw);
    if (job.delivery.match(Presented)) {
      final pickup = job.pickup;
      if (pickup == null) return "Presented fastening lost its pickup frame";
      final presenter = job.presenter;
      if (presenter == null) return "Presented fastening lost its presenter";
      targets.push({
        label: "primary pickup",
        member: presenter,
        frame: pickup,
        feed: 0,
        held: false,
        threaded: false,
        template: primary
      });
      targets.push({
        label: "primary lift",
        member: presenter,
        frame: pickup,
        feed: 0,
        held: true,
        threaded: false,
        template: primary
      });
    }
    final recovery = job.recovery;
    if (recovery != null) {
      final spare = recovery.replacement;
      final spareTemplate = template(spare.screw);
      targets.push({
        label: "replacement pickup",
        member: spare.presenter,
        frame: spare.pickup,
        feed: 0,
        held: false,
        threaded: false,
        template: spareTemplate
      });
      targets.push({
        label: "replacement lift",
        member: spare.presenter,
        frame: spare.pickup,
        feed: 0,
        held: true,
        threaded: false,
        template: spareTemplate
      });
      targets.push({
        label: "reject",
        member: recovery.rejectMember,
        frame: recovery.reject,
        feed: 0,
        held: true,
        threaded: false,
        template: primary
      });
    }
    final stroke = (job.program.minimumStroke + job.program.maximumStroke) / 2;
    targets.push({
      label: "thread entry",
      member: job.frame,
      frame: job.entry,
      feed: -stroke,
      held: true,
      threaded: true,
      template: primary
    });
    targets.push({
      label: "head seat",
      member: job.frame,
      frame: job.seat,
      feed: -stroke,
      held: true,
      threaded: true,
      template: primary
    });
    final source = [for (item in cell.components()) if (item.id == job.screw) item.component];
    if (source.length != 1 || !(source[0] is ScrewFastener)) throw "Access lost its identified driven fastener";
    final screw = cast(source[0], ScrewFastener);
    var current = [for (joint in joints) state.joint(joint)];
    final distances = [0.0];
    final approach = job.approach / metres;
    for (i in 1...Math.ceil(approach / 10) + 1) distances.push(Math.min(i * 10.0, approach));
    for (target in targets) {
      for (out in distances) {
        var socket = world(target.member, target.frame);
        final direction = AssemblyFrames.transformVector(socket, 0, 0, 1);
        socket = AssemblyFrames.translated(socket, -direction.x * out, -direction.y * out, -direction.z * out);
        state.setJoint(feed, out == 0 ? target.feed : 0);
        if ((cell.tool is materia.machine.screwdriving.BlowFeedTool)) {
          final outlet = state.worldConnector("blowMeter",
            "outlet");
          final dx = socket.x - outlet.x;
          final dy = socket.y - outlet.y;
          final dz = socket.z - outlet.z;
          final tool = cast(cell.tool, materia.machine.screwdriving.BlowFeedTool);
          if (Math.sqrt(dx * dx + dy * dy + dz * dz) + 2 * Math.PI * tool.minimumBendRadius > tool.externalTubeLength)
            return "Blow-feed dress-pack tube length cannot cover the qualified approach and reserved bend";
        }
        final label = '${target.label} at $out mm out';
        var found = false;
        var collision:Null<String> = null;
        final seeds = [current, cell.readyPose()];
        for (shoulder in [0.4, 0.8, 1.2]) {
          for (elbow in [0.17, 0.67, 1.17]) {
            seeds.push([
              0.0,
              shoulder,
              elbow,
              0.0,
              Math.PI / 2 - shoulder + elbow,
              0.0
            ]);
          }
        }
        for (seed in seeds) {
          if (!found) {
            final q = materia.cadbridge.robot.ToolAxisReach.solveFrame(state,
              {joints: joints, limits: limits, occurrence: tcpMember, connector: tcpConnector},
              socket,
              seed,
              1e-6);
            if (q == null) continue;
            for (i in 0...joints.length) state.setJoint(joints[i], q[i]);
            final obstacles = [for (id in fixed) if (id != job.screw && (!target.held || id != target.template)) id];
            try {
              parts.checkClear(cell,
                state,
                "Screwdriving access",
                moving,
                obstacles,
                (a, b, volume) -> '$label: $a hits $b ($volume mm³)');
              for (tool in moving) {
                if (tool.startsWith("arm/tool/")) {
                  for (arm in moving) {
                    if (!arm.startsWith("arm/tool/")) {
                      final a = state.model.kinematics.model.bodyIndex(tool);
                      final b = state.model.kinematics.model.bodyIndex(arm);
                      if (allowed.exists('$a:$b')) continue;
                      final volume = parts.volume(cell, state, "Screwdriving access", tool, arm);
                      if (volume > 1e-3) throw '$label: $tool hits $arm ($volume mm³)';
                    }
                  }
                }
              }
              if (target.held) {
                final payload = parts.posed(source[0],
                  AssemblyFrames.compose(socket, AssemblyFrames.inverse(screw.driveFrame())));
                defer payload.close();
                final box = PosedParts.boxOf(payload);
                final others = obstacles.concat([for (id in moving)
                  if (bodyGroups[state.model.kinematics.model.bodyIndex(id)] != carrierGroup) id]);
                for (id in others) {
                  if (!target.threaded || id != job.frame) {
                    final obstacle = parts.member(cell, state, "Screwdriving access", id);
                    final volume = PosedParts.commonVolume(payload, box, obstacle, PosedParts.boxOf(obstacle));
                    obstacle.close();
                    if (volume > 1e-3) throw '$label: held ${job.screw} hits $id ($volume mm³)';
                  }
                }
              }
              current = q;
              found = true;
            } catch (error:Exception) if (collision == null) collision = '$error';
          }
        }
        if (!found) return collision ?? '$label: full socket orientation is unreachable';
      }
    }
    return null;
  }
}
