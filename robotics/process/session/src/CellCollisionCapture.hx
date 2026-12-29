package materia.process.session;

import materia.robot.collision.CollisionSceneBuilder;
import materia.robot.collision.CollisionSceneBuilder.CollisionOwner;
import materia.robot.manipulation.KinematicGroup;
import materia.robot.model.RobotModel;
import materia.robot.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape;
import materia.spatial.Transform3;

/**
 * The cell's collision geometry as a mission captures it for planning: the controller's own
 * mechanism, other mechanisms at their live poses, loose and held objects and fixed fixtures.
 * The application supplies it over the CAD bridge's cell snapshot.
 */
interface CellCollisionCapture {
  /** A mechanism at its current link poses; the capturing controller's own one carries its tools. */
  function mechanism(owner:String,
      model:RobotModel,
      geometry:Array<RobotRuntimeLinkShape>,
      poses:Array<Transform3>,
      ?toolMembers:Array<String>,
      ?state:materia.kinematics.KinematicState):Void;

  /** Whether object `id` is already part of the capture. */
  function includes(id:String):Bool;

  /** A loose or physically carried object, with its observed ownership. */
  function object(id:String, pieces:Array<Array<Float>>, worldPose:Transform3, carrier:Null<String>,
      kind:CollisionOwner):Void;

  /** Fixed installed geometry at its world pose. */
  function fixture(id:String, vertices:Array<Float>, worldPose:Transform3):Void;

  /** The collision scene in the arm's cell frame. */
  function describe(arm:KinematicGroup, reference:Array<Float>, margin:Float):CollisionSceneBuilder;
}
