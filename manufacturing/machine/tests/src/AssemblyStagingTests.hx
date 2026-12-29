import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.AssemblyStaging;
import materia.project.SceneArtifact.SceneArtifactData;

/** Detaching a parent or staging presenter screws must preserve world poses and coupled observations. */
class AssemblyStagingTests {
  public static function run():Void {
    freeAtCurrentPose();
    screwStaging();
  }

  static function freeAtCurrentPose():Void {
    for (freed in ["parent", "middle"]) {
      final model = AssemblyModel("mm");
      for (id in ["parent", "middle", "leaf"]) {
        model.add(id);
        model.connector(id, "in", AssemblyFrames.identity());
        model.connector(id, "out", AssemblyFrames.translation(13, 7, 19));
      }
      model.mate("first", "fixed", "parent", "out", "middle", "in");
      model.mate("second", "fixed", "middle", "out", "leaf", "in");
      final definition = model.definition();
      final before = AssemblyState(definition);
      final baseRoot = AssemblyFrames.turnY(0.7);
      final root = AssemblyFrame(100.0, -80.0, 35.0, baseRoot.qx, baseRoot.qy, baseRoot.qz, baseRoot.qw);
      before.setRootPose("parent", root);
      var scene:SceneArtifactData = {
        metresPerUnit: 0.001,
        parts: [],
        assemblyDefinition: definition,
        assemblyState: before.record()
      };
      scene = AssemblyStaging.freeAtCurrentPose(scene, [freed]);
      final stagedDef = scene.assemblyDefinition;
      if (stagedDef == null) throw "Staged scene lost its assembly definition";
      final after = AssemblyState(stagedDef, scene.assemblyState);
      for (id in ["parent", "middle", "leaf"]) {
        final a = before.worldPose(id);
        final b = after.worldPose(id);
        for (delta in [a.x - b.x, a.y - b.y, a.z - b.z, a.qx - b.qx, a.qy - b.qy, a.qz - b.qz, a.qw - b.qw]) {
          if (Math.abs(delta) > 1e-10) throw 'Staging "$freed" moved "$id"';
        }
      }
      final record = scene.assemblyState;
      var refused = false;
      try AssemblyStaging.freeAtCurrentPose(scene, ["missing"]) catch (_:Exception) refused = true;
      if (!refused || scene.assemblyState != record) throw "Invalid staging must refuse without changing the scene";
      refused = false;
      try AssemblyStaging.freeAtCurrentPose(scene, [freed, freed]) catch (_:Exception) refused = true;
      if (!refused || scene.assemblyState != record) throw "Duplicate staging must refuse without changing the scene";
    }
    final moving = AssemblyModel("mm");
    for (id in ["base", "slider"]) {
      moving.add(id);
      moving.connector(id, "mount", AssemblyFrames.identity());
    }
    moving.mate("slide", "prismatic", "base", "mount", "slider", "mount", 3);
    final scene:SceneArtifactData = {
      metresPerUnit: 0.001,
      parts: [],
      assemblyDefinition: moving.definition(),
      assemblyState: moving.initialState().record()
    };
    var refused = false;
    try AssemblyStaging.freeAtCurrentPose(scene, ["slider"]) catch (_:Exception) refused = true;
    if (!refused) throw "Staging must preserve moving-joint ownership";
    println("Assembly staging: released parent/child world poses and invalid/moving ownership checks passed.");
  }

  static function screwStaging():Void {
    for (example in [false, true]) {
      final model = AssemblyModel("mm");
      for (id in ["base", "leader", "follower", "screw", "template"]) {
        model.add(id);
        model.connector(id, "mount", AssemblyFrames.identity());
      }
      model.mate("leader-slide", "prismatic", "base", "mount", "leader", "mount", 3);
      model.mate("follower-slide", "prismatic", "base", "mount", "follower", "mount", 6);
      model.couple("follow", "leader-slide", "follower-slide", -1, 2);
      final before = model.initialState();
      before.setJoint("leader-slide", 4);
      before.setRootPose("template", AssemblyFrames.translation(100, 80, 60));
      var scene:SceneArtifactData = {
        metresPerUnit: 0.001,
        parts: [],
        assemblyDefinition: model.definition(),
        assemblyState: before.record()
      };
      final supplies = [{body: "screw", template: "template", like: "screw"}];
      if (example) scene = materia.machine.testing.ScrewdrivingExecutionFixture.stage(scene, supplies);
      else scene = materia.machine.process.screwdriving.ScrewdrivingScene.stage(scene, supplies);
      final stagedDef = scene.assemblyDefinition;
      if (stagedDef == null) throw "Staged screw scene lost its assembly definition";
      final after = AssemblyState(stagedDef, scene.assemblyState);
      for (id in ["leader-slide", "follower-slide"]) {
        if (after.joint(id) != before.joint(id))
          throw "Screw staging changed a coupled observed coordinate";
      }
      final expected = before.worldPose("template");
      final actual = after.worldPose("screw");
      if (Math.abs(expected.x - actual.x) + Math.abs(expected.y - actual.y) + Math.abs(expected.z - actual.z) > 1e-10)
        throw "Screw staging lost its named presenter pose";
    }
    println("Screw staging: coupled follower observations and identified presenter poses preserved.");
  }
}
