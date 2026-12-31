package materia.machine.process;

import materia.cadbridge.CellCollisionSnapshot;
import materia.process.ProbeMotionPlanner;
import materia.process.perception.ContactRegistrationSequence;
import materia.process.session.CellCollisionCapture;
import materia.process.session.MissionCellServices;
import materia.process.session.MissionCellServices.ContactSequenceFactory;
import materia.project.SceneContactRegistration.SceneContactWork;
import materia.robot.collision.CollisionSceneBuilder;
import materia.robot.collision.CollisionSceneBuilder.CollisionOwner;
import materia.robot.manipulation.KinematicGroup;
import materia.robot.model.RobotModel;
import materia.robot.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape;
import materia.spatial.Transform3;

/** The CAD bridge's cell snapshot, with the contact selection the application supplies, as missions use them. */
class MissionCellAdapters {
  public static function services(contactSequence:Null<ContactSequenceFactory>):MissionCellServices
    return {
      cellCollision: (controller, root,
        ignored) -> CellCollisionSnapshotCapture(CellCollisionSnapshot(controller, root, ignored)),
      contactSequence: contactSequence ?? missingContactSequence
    };

  static function missingContactSequence(job:SceneContactWork, planner:ProbeMotionPlanner,
      positions:() -> Array<Float>, toolOccurrence:Null<String>, toolMember:Null<String>,
      nominalRootWork:Transform3):ContactRegistrationSequence
    throw "No contact selection is installed for CAD work frames; the welding extension supplies it";
}

/** A `CellCollisionSnapshot` behind `CellCollisionCapture`; tests read the snapshot's hulls. */
class CellCollisionSnapshotCapture implements CellCollisionCapture {
  public final snapshot:CellCollisionSnapshot;

  public function new(snapshot:CellCollisionSnapshot) this.snapshot = snapshot;

  public function mechanism(owner:String, model:RobotModel, geometry:Array<RobotRuntimeLinkShape>,
      poses:Array<Transform3>, ?toolMembers:Array<String>, ?state:materia.kinematics.KinematicState):Void
    snapshot.mechanism(owner, model, geometry, poses, toolMembers, state);

  public function includes(id:String):Bool return snapshot.includes(id);

  public function object(id:String, pieces:Array<Array<Float>>, worldPose:Transform3, carrier:Null<String>,
      kind:CollisionOwner):Void snapshot.object(id, pieces, worldPose, carrier, kind);

  public function fixture(id:String, vertices:Array<Float>, worldPose:Transform3):Void
    snapshot.fixture(id, vertices, worldPose);

  public function describe(arm:KinematicGroup, reference:Array<Float>, margin:Float):CollisionSceneBuilder
    return snapshot.describe(arm, reference, margin);
}
