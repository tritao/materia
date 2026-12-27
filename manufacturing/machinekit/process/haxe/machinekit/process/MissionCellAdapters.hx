package machinekit.process;

import cadbridge.CellCollisionSnapshot;
import machinekit.process.welding.WeldContactSelection;
import processkit.session.CellCollisionCapture;
import processkit.session.MissionCellServices;
import robotkit.collision.CollisionSceneBuilder;
import robotkit.collision.CollisionSceneBuilder.CollisionOwner;
import robotkit.manipulation.KinematicGroup;
import robotkit.model.RobotModel;
import robotkit.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape;
import spatialkit.Transform3;

/** The CAD bridge's cell snapshot and MachineKit's weld contact selection, as missions use them. */
class MissionCellAdapters {
  public static final services:MissionCellServices = {
    cellCollision: (controller, root,
      ignored) -> new CellCollisionSnapshotCapture(new CellCollisionSnapshot(controller, root, ignored)),
    contactSequence: (job, planner, positions, toolOccurrence, toolMember,
      nominalRootWork) -> new WeldContactSelection(job,
      planner, positions, toolOccurrence, toolMember).sequence(nominalRootWork)
  };
}

/** A `CellCollisionSnapshot` behind `CellCollisionCapture`; tests read the snapshot's hulls. */
class CellCollisionSnapshotCapture implements CellCollisionCapture {
  public final snapshot:CellCollisionSnapshot;

  public function new(snapshot:CellCollisionSnapshot) this.snapshot = snapshot;

  public function mechanism(owner:String, model:RobotModel, geometry:Array<RobotRuntimeLinkShape>,
      poses:Array<Transform3>, ?toolMembers:Array<String>, ?state:kinematicskit.KinematicState):Void
    snapshot.mechanism(owner, model, geometry, poses, toolMembers, state);

  public function includes(id:String):Bool return snapshot.includes(id);

  public function object(id:String, pieces:Array<Array<Float>>, worldPose:Transform3, carrier:Null<String>,
      kind:CollisionOwner):Void snapshot.object(id, pieces, worldPose, carrier, kind);

  public function fixture(id:String, vertices:Array<Float>, worldPose:Transform3):Void
    snapshot.fixture(id, vertices, worldPose);

  public function describe(arm:KinematicGroup, reference:Array<Float>, margin:Float):CollisionSceneBuilder
    return snapshot.describe(arm, reference, margin);
}
