package materia.process.screwdriving;

import materia.kinematics.KinematicSnapshot;
import materia.kinematics.KinematicState;
import materia.robot.kinematics.RobotKinematics;
import materia.robot.manipulation.KinematicGroup;
import materia.robot.manipulation.Manipulator;
import materia.robot.model.Frame;
import materia.robot.model.FrameId;
import materia.robot.model.Joint;
import materia.robot.model.JointId;
import materia.robot.model.JointType;
import materia.robot.model.LinkId;
import materia.robot.model.RobotModel;

/** The arm plans the free bit position without commanding the process-owned slide or spindle. */
class ScrewdriverArmKinematics {
  public static function create(model:RobotModel,
      root:LinkId, tcp:FrameId, feedId:JointId, spindleId:JointId):Manipulator {
    var feed:Null<Joint> = null;
    var spindle:Null<Joint> = null;
    var tip:Null<Frame> = null;
    for (joint in model.joints) {
      if (joint.id == feedId) feed = joint;
      if (joint.id == spindleId) spindle = joint;
    }
    for (frame in model.frames) {
      if (frame.id == tcp) tip = frame;
    }
    if (feed == null
      || spindle == null || tip == null) {
      throw "Screwdriver arm needs its declared feed, spindle and TCP";
    }
    if (feed.type != JointType.Prismatic
      || spindle.type != JointType.Continuous) {
      throw "Screwdriver arm needs a prismatic feed and continuous spindle";
    }
    final path = KinematicGroup.walk(model, feed.parent.id, tip.link.id);
    final movable = [for (joint in path) if (joint.type != JointType.Fixed) joint];
    if (movable.length != 2 || movable[0] != feed
      || movable[1] != spindle) {
      throw "Screwdriver TCP chain must contain only its declared feed then spindle";
    }
    final id:FrameId = '$tcp' + ":uncompressed";
    for (frame in model.frames) {
      if (frame.id == id) throw 'Screwdriver planning frame "$id" already exists';
    }
    final compiled = RobotKinematics.compile(model);
    final zero = KinematicSnapshot.of(KinematicState(compiled));
    final parent = zero.bodyPose(compiled.bodyIndex(feed.parent.id));
    final tipPose = zero.framePose(compiled.frameIndex(tcp));
    final mount = parent.inverse().compose(tipPose);
    final fixedTip = Frame('$id', feed.parent, id) {
      position = mount.translation().toArray(),
      rotation = [mount.rotation().x, mount.rotation().y, mount.rotation().z, mount.rotation().w]
    };
    model.addFrame(fixedTip);
    return Manipulator(model, root, fixedTip.id);
  }
  /**
   * The unit direction, in the uncompressed planning frame, in which the bit tip moves per positive metre of feed: the
   * measured tip is that frame plus this axis times the measured feed position.
   */
  public static function feedAxisAtTip(model:RobotModel, tcp:FrameId, feedId:JointId):materia.spatial.Vec3 {
    final compiled = RobotKinematics.compile(model);
    function tip(feed:Float):materia.spatial.Transform3 {
      final state = KinematicState(compiled);
      state.q[compiled.dofIndex('$feedId')] = feed;
      return KinematicSnapshot.of(state).framePose(compiled.frameIndex(tcp));
    }
    final rest = tip(0.0);
    final moved = tip(-0.001);
    final axis = rest.rotation().conjugate().rotate(rest.translation().sub(moved.translation()));
    if (!(axis.norm() > 1e-6)) throw "Screwdriver feed does not move its bit tip";
    return axis.normalized();
  }

  /** Rebuild the free-bit planning frame at the measured shaft phase, without commanding either process coordinate. */
  public static function atSpindle(model:RobotModel,
      root:LinkId,
      tcp:FrameId,
      feedId:JointId,
      spindleId:JointId,
      shaft:Float):Manipulator {
    if (!Math.isFinite(shaft)) throw "Screwdriver planning needs a finite measured spindle position";
    final feeds = [for (joint in model.joints) if (joint.id == feedId) joint];
    final frames = [for (frame in model.frames) if (frame.id == '$tcp' + ":uncompressed") frame];
    if (feeds.length != 1 || frames.length != 1) throw "Screwdriver planning lost its declared feed or planning frame";
    final compiled = RobotKinematics.compile(model);
    final state = KinematicState(compiled);
    state.q[compiled.dofIndex('$feedId')] = 0;
    state.q[compiled.dofIndex('$spindleId')] = shaft;
    final snapshot = KinematicSnapshot.of(state);
    final parent = snapshot.bodyPose(compiled.bodyIndex(feeds[0].parent.id));
    final tip = snapshot.framePose(compiled.frameIndex(tcp));
    final mount = parent.inverse().compose(tip);
    final fixedTip = frames[0];
    fixedTip.position = mount.translation().toArray();
    fixedTip.rotation = [mount.rotation().x, mount.rotation().y, mount.rotation().z, mount.rotation().w];
    return Manipulator(model, root, fixedTip.id);
  }

}
