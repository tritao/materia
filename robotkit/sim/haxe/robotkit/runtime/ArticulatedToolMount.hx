package robotkit.runtime;

import NativeKitSim;
import nativekit.sim.BodyState;
import nativekit.sim.SimObject;
import nativekit.sim.SimPose;
import robotkit.spatial.Quat;
import robotkit.spatial.Vec3;

/** The physical parent and its mating frame, in that parent's body coordinates. */
enum ToolMountParent {
  RobotLink(robotIndex:Int, linkIndex:Int, mate:SimPose);
  Dock(object:SimObject, mate:SimPose);
}

/** Commissioned capture limits; SI units, with no assumed hardware defaults. */
class ToolMountLimits {
  public final positionM:Float;
  public final angleRad:Float;
  public final relativeLinearSpeedMps:Float;
  public final relativeAngularSpeedRadps:Float;
  public function new(positionM:Float, angleRad:Float,
      relativeLinearSpeedMps:Float, relativeAngularSpeedRadps:Float) {
    for (value in [positionM,angleRad,relativeLinearSpeedMps,relativeAngularSpeedRadps])
      if (!Math.isFinite(value) || value<=0) throw "Tool mount limits must be finite and positive";
    if (angleRad>Math.PI) throw "Tool mount angle limit must be at most pi";
    this.positionM=positionM;this.angleRad=angleRad;
    this.relativeLinearSpeedMps=relativeLinearSpeedMps;
    this.relativeAngularSpeedRadps=relativeAngularSpeedRadps;
  }
}

typedef ToolMountObservation = {
  var timeSeconds:Float;
  var positionErrorM:Float;
  var angleErrorRad:Float;
  var relativeLinearSpeedMps:Float;
  var relativeAngularSpeedRadps:Float;
}

/** One owner of a floating articulated tool's removable physical mount.
 *
 * The session owner calls transfer between ticks, after its process owner has
 * safed the tool. Motion, lock feedback and runtime selection remain owned by
 * the existing tool-change transaction. This class only transfers the actual
 * tool between qualified mating frames; it never places or resets the tool.
 * Dispose before disposing the simulation.
 */
class ArticulatedToolMount {
  final simulation:Simulation;
  final childRobot:Int;
  final childRoot:Int;
  final childMate:SimPose;
  final limits:ToolMountLimits;
  var joint:Null<nksim_joint>;
  var disposed=false;
  public var parent(default,null):Null<ToolMountParent>;

  public function new(simulation:Simulation, childRobot:Int, childRoot:Int,
      childMate:SimPose, limits:ToolMountLimits) {
    if (simulation==null || limits==null || childRobot<0 || childRoot<0)
      throw "Articulated tool mount needs its simulation, child and limits";
    validatePose(childMate);
    this.simulation=simulation;this.childRobot=childRobot;this.childRoot=childRoot;
    this.childMate=childMate;this.limits=limits;
  }

  /** Captures both bodies from one immutable frame, without changing topology. */
  public function observe(destination:ToolMountParent):ToolMountObservation {
    ensureLive();
    var site=site(destination),child=simulation.linkBody(childRobot,childRoot);
    if (site.body==child) throw "A tool cannot mount to itself";
    var frame=simulation.captureFrame();
    try {
      var tool=frame.bodyState(child),support=frame.bodyState(site.body);
      var toolFrame=mateState(tool,childMate),supportFrame=mateState(support,site.mate);
      var reading:ToolMountObservation={timeSeconds:frame.simulationTime(),
        positionErrorM:toolFrame.position.sub(supportFrame.position).norm(),
        angleErrorRad:toolFrame.rotation.angularDistance(supportFrame.rotation),
        relativeLinearSpeedMps:toolFrame.velocity.sub(supportFrame.velocity).norm(),
        relativeAngularSpeedRadps:toolFrame.angular.sub(supportFrame.angular).norm()};
      frame.dispose();return reading;
    } catch (error:Dynamic) {frame.dispose();throw error;}
  }

  /** Transfers at the measured pose; an unsuccessful destination creation
   * restores the previous physical mount before returning the error.
   */
  public function transfer(destination:ToolMountParent):ToolMountObservation {
    ensureLive();
    var next=site(destination);
    var previous=parent;
    if (previous!=null && site(previous).body==next.body)
      throw "Tool is already mounted to this parent";
    simulation.stopForTopologyChange();
    var reading=observe(destination);
    for (value in [reading.positionErrorM,reading.angleErrorRad,reading.relativeLinearSpeedMps,reading.relativeAngularSpeedRadps])
      if (!Math.isFinite(value)) throw "Tool mount observation is not finite";
    if (reading.positionErrorM>limits.positionM || reading.angleErrorRad>limits.angleRad ||
        reading.relativeLinearSpeedMps>limits.relativeLinearSpeedMps ||
        reading.relativeAngularSpeedRadps>limits.relativeAngularSpeedRadps)
      throw "Tool mating frames are outside the commissioned capture limits";
    var current=joint;
    if (current!=null) simulation.destroyRobotJoint(current);
    joint=null;parent=null;
    try joint=create(destination) catch (error:Dynamic) {
      if (previous!=null) {
        try {joint=create(previous);parent=previous;} catch (restoreError:Dynamic) {
          throw 'Tool mount failed ($error); restoring its previous mount also failed ($restoreError)';
        }
      }
      throw error;
    }
    parent=destination;return reading;
  }

  public function dispose():Void {
    if (disposed) return;
    simulation.stopForTopologyChange();
    var current=joint;
    if (current!=null) simulation.destroyRobotJoint(current);
    joint=null;parent=null;disposed=true;
  }

  function create(destination:ToolMountParent):nksim_joint return switch destination {
    case RobotLink(robot,link,_): simulation.createRobotFixedFollower(robot,link,childRobot,childRoot);
    case Dock(object,_): simulation.createRobotBodyFixedFollower(object,childRobot,childRoot);
  };

  function site(destination:ToolMountParent):{body:nksim_body,mate:SimPose} {
    if (destination==null) throw "Tool mount needs a destination";
    var result=switch destination {
      case RobotLink(robot,link,mate):
        if (robot<0 || link<0) throw "Tool parent indices must be non-negative";
        {body:simulation.linkBody(robot,link),mate:mate};
      case Dock(object,mate):
        if (object==null) throw "Tool dock needs a physical object";
        {body:object.nativeBody(),mate:mate};
    };
    validatePose(result.mate);return result;
  }

  static function mateState(body:BodyState,mate:SimPose):{position:Vec3,rotation:Quat,velocity:Vec3,angular:Vec3} {
    var rotation=new Quat(body.pose.qx,body.pose.qy,body.pose.qz,body.pose.qw);
    var offset=rotation.rotate(new Vec3(mate.x,mate.y,mate.z));
    var angular=new Vec3(body.angularVelocityX,body.angularVelocityY,body.angularVelocityZ);
    return {position:new Vec3(body.x,body.y,body.z).add(offset),
      rotation:rotation.multiply(new Quat(mate.qx,mate.qy,mate.qz,mate.qw)),
      velocity:new Vec3(body.linearVelocityX,body.linearVelocityY,body.linearVelocityZ).add(angular.cross(offset)),
      angular:angular};
  }

  static function validatePose(pose:SimPose):Void {
    if (pose==null) throw "Tool mating frame is missing";
    for (value in [pose.x,pose.y,pose.z,pose.qx,pose.qy,pose.qz,pose.qw])
      if (!Math.isFinite(value)) throw "Tool mating frame must be finite";
    var norm=pose.qx*pose.qx+pose.qy*pose.qy+pose.qz*pose.qz+pose.qw*pose.qw;
    if (Math.abs(norm-1)>1e-6) throw "Tool mating frame needs a unit quaternion";
  }
  function ensureLive():Void {if (disposed) throw "Articulated tool mount has been disposed";}
}
