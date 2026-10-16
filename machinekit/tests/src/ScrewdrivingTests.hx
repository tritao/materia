/** Focused shared screwdriver regressions, including controller ownership. */
class ScrewdrivingTests {
  public static function main():Void {
    staging();
    ScrewdriverProcessTests.run();ScrewdrivingMissionTests.run();
    ScrewFinalPassTests.run();ScrewRecoveryTests.run();
    ControllerWiringTests.run();FasteningTests.run();
    Sys.println("Shared screwdriver process, mission, final pass, recovery, wiring and fastening checks passed.");
  }
  static function staging():Void {
    for (example in [false,true]) {
      var model=new cadkit.modeling.AssemblyModel("mm");
      for (id in ["base","leader","follower","screw","template"]) {
        model.add(id);model.connector(id,"mount",materia.assembly.AssemblyFrames.identity());
      }
      model.mate("leader-slide","prismatic","base","mount","leader","mount",3);
      model.mate("follower-slide","prismatic","base","mount","follower","mount",6);
      model.couple("follow","leader-slide","follower-slide",-1,2);
      var before=model.initialState();before.setJoint("leader-slide",4);
      before.setRootPose("template",materia.assembly.AssemblyFrames.translation(100,80,60));
      var scene:materia.project.SceneArtifact.SceneArtifactData={metresPerUnit:0.001,parts:[],
        assemblyDefinition:model.definition(),assemblyState:before.record()};
      var supplies=[{body:"screw",template:"template",like:"screw"}];
      if (example) ScrewdrivingExecution.stage(scene,supplies);
      else machinekit.screwdriving.ScrewdrivingScene.stage(scene,supplies);
      var after=new cadkit.modeling.AssemblyState(scene.assemblyDefinition,scene.assemblyState);
      for (id in ["leader-slide","follower-slide"]) if (after.joint(id)!=before.joint(id))
        throw "Screw staging changed a coupled observed coordinate";
      var expected=before.worldPose("template"),actual=after.worldPose("screw");
      if (Math.abs(expected.x-actual.x)+Math.abs(expected.y-actual.y)+Math.abs(expected.z-actual.z)>1e-10)
        throw "Screw staging lost its named presenter pose";
    }
    Sys.println("Screw staging: coupled follower observations and identified presenter poses preserved.");
  }
}
