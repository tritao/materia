import cadkit.modeling.AssemblyModel;
import cadkit.modeling.AssemblyState;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact.SceneArtifactData;
import machinekit.assembly.AssemblyStaging;

/** Detaching a parent must preserve the world poses of the roots it creates. */
class AssemblyStagingChecks {
  public static function run():Void {
    for (freed in ["parent","middle"]) {
      var model=new AssemblyModel("mm");
      for (id in ["parent","middle","leaf"]) {
        model.add(id);
        model.connector(id,"in",AssemblyFrames.identity());
        model.connector(id,"out",AssemblyFrames.translation(13,7,19));
      }
      model.mate("first","fixed","parent","out","middle","in");
      model.mate("second","fixed","middle","out","leaf","in");
      var definition=model.definition(),before=new AssemblyState(definition);
      var root=AssemblyFrames.turnY(0.7);root.x=100;root.y=-80;root.z=35;
      before.setRootPose("parent",root);
      var scene:SceneArtifactData={metresPerUnit:0.001,parts:[],assemblyDefinition:definition,assemblyState:before.record()};
      AssemblyStaging.freeAtCurrentPose(scene,[freed]);
      var after=new AssemblyState(scene.assemblyDefinition,scene.assemblyState);
      for (id in ["parent","middle","leaf"]) {
        var a=before.worldPose(id),b=after.worldPose(id);
        for (delta in [a.x-b.x,a.y-b.y,a.z-b.z,a.qx-b.qx,a.qy-b.qy,a.qz-b.qz,a.qw-b.qw])
          if (Math.abs(delta)>1e-10) throw 'Staging "$freed" moved "$id"';
      }
      var record=scene.assemblyState;
      var refused=false;
      try AssemblyStaging.freeAtCurrentPose(scene,["missing"]) catch (_:Dynamic) refused=true;
      if (!refused || scene.assemblyState!=record) throw "Invalid staging must refuse without changing the scene";
      refused=false;
      try AssemblyStaging.freeAtCurrentPose(scene,[freed,freed]) catch (_:Dynamic) refused=true;
      if (!refused || scene.assemblyState!=record) throw "Duplicate staging must refuse without changing the scene";
    }
    var moving=new AssemblyModel("mm");
    for (id in ["base","slider"]) {moving.add(id);moving.connector(id,"mount",AssemblyFrames.identity());}
    moving.mate("slide","prismatic","base","mount","slider","mount",3);
    var scene:SceneArtifactData={metresPerUnit:0.001,parts:[],assemblyDefinition:moving.definition(),assemblyState:moving.initialState().record()};
    var refused=false;
    try AssemblyStaging.freeAtCurrentPose(scene,["slider"]) catch (_:Dynamic) refused=true;
    if (!refused) throw "Staging must preserve moving-joint ownership";
    Sys.println("Assembly staging: released parent/child world poses and invalid/moving ownership checks passed.");
  }
}
