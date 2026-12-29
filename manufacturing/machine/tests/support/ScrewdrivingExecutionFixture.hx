package materia.machine.testing;

import materia.cad.modeling.AssemblyState;
import materia.project.SceneArtifact.SceneArtifactData;

/** Author initial alignment and stage identified bodies from their actual presenter templates. */
typedef ScrewStaging = materia.machine.process.screwdriving.ScrewStaging;

class ScrewdrivingExecutionFixture {
  public static function align(cell:ScrewdrivingCellFixture, state:AssemblyState, ?presented:String):Void {
    final initialJoints = [for (i in 1...7) 'arm/j$i'];
    if (presented == null) {
      final ready = cell.readyPose();
      for (i in 0...ready.length) state.setJoint(initialJoints[i], ready[i]);
      return;
    }
    final pick = state.worldPose(presented);
    final initialTarget = materia.assembly.AssemblyFrames.compose(pick, cell.presenter.screw.driveFrame());
    final initialDirection = materia.assembly.AssemblyFrames.transformVector(initialTarget, 0, 0, 1);
    final initialLimits = [for (spec in cell.arm.specs) {
      lower: spec.lower, upper: spec.upper
    }];
    final initial = materia.cadbridge.robot.ToolAxisReach.solve(state,
      {
        joints: initialJoints,
        limits: initialLimits,
        occurrence: "arm/tool/driver/carrier",
        connector: "tcp"
      },
      {
        position: {
          x: initialTarget.x - initialDirection.x * 40,
          y: initialTarget.y - initialDirection.y * 40,
          z: initialTarget.z - initialDirection.z * 40
        },
        direction: initialDirection
      },
      cell.readyPose());
    if (initial == null) throw "Drive-one presenter approach has no initial arm pose";
    for (i in 0...6) state.setJoint(initialJoints[i], initial[i]);
    final initialTcp = state.worldConnector("arm/tool/driver/carrier", "tcp");
    final initialX = materia.assembly.AssemblyFrames.transformVector(initialTcp, 1, 0, 0);
    final desiredX = materia.assembly.AssemblyFrames.transformVector(initialTarget, 1, 0, 0);
    final crossX = {
      x: initialX.y * desiredX.z - initialX.z * desiredX.y,
      y: initialX.z * desiredX.x - initialX.x * desiredX.z,
      z: initialX.x * desiredX.y - initialX.y * desiredX.x
    };
    final roll =
      Math.atan2(initialDirection.x * crossX.x + initialDirection.y * crossX.y + initialDirection.z * crossX.z,
      initialX.x * desiredX.x + initialX.y * desiredX.y + initialX.z * desiredX.z);
    state.setJoint(initialJoints[5], initial[5] + 0.001);
    final rotatedX = materia.assembly.AssemblyFrames.transformVector(state.worldConnector("arm/tool/driver/carrier",
      "tcp"),
      1,
      0,
      0);
    final sense = initialDirection.x
      * (initialX.y * rotatedX.z - initialX.z * rotatedX.y) + initialDirection.y * (initialX.z * rotatedX.x
      - initialX.x * rotatedX.z) + initialDirection.z * (initialX.x * rotatedX.y - initialX.y * rotatedX.x);
    state.setJoint(initialJoints[5], initial[5] + (sense > 0 ? roll : -roll));
  }

  public static function stage(scene:SceneArtifactData, supplies:Array<ScrewStaging>):SceneArtifactData
    return materia.machine.process.screwdriving.ScrewdrivingScene.stage(scene, supplies);
}
