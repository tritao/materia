package materia.robot.simulation;

import NativeKitSim;
import std.Int64;

/** Physical attachment and poses sampled together on the simulation clock. */
typedef RobotMountObservation = {
  var mounted:Bool;
  var parentRobotIndex:Null<Int>;
  var rootLinkIndex:Int;
  var joint:nksim_joint;
  var parentBody:nksim_body;
  var parentPose:{position:Array<Float>, rotation:Array<Float>};
  var rootPose:{position:Array<Float>, rotation:Array<Float>};
  var simulationTime:Float;
  var stepIndex:Int64;
}
