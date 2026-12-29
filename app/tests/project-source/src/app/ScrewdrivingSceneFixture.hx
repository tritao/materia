package app;

import app.headless.GeneratedAssemblyScene;
import app.headless.ProjectArtifactLoader;
import materia.machine.testing.ScrewdrivingAssemblyPreviewFixture;
import materia.machine.testing.ScrewdrivingOnePreviewFixture;
import materia.machine.testing.ScrewdrivingPreviewFixture;
import materia.project.SceneArtifact;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PreparedSceneCaches;
import std.bytes.Bytes;

/** In-process screwdriving scene fixtures preserving exact dynamic-part lists from the retired manifests. */
class ScrewdrivingSceneFixture {
  static final ASSEMBLY_DYNAMIC_PARTS:Array<String> = [
    "work/flange/screw1",
    "work/flange/screw2",
    "work/flange/screw3",
    "work/flange/screw4",
    "replacement/screw1",
    "replacement/screw2",
    "replacement/screw3",
    "replacement/screw4"
  ];

  static function withPortableProject(bytes:Bytes, dynamicParts:Array<String>):Bytes {
    final scene = SceneArtifact.decode(bytes);
    scene.project = {dynamicParts: dynamicParts, motions: []};
    return SceneArtifact.encode(scene);
  }

  public static function loadWithDynamicParts(bytes:Bytes, dynamicParts:Array<String>):GeneratedAssemblyScene {
    final generated = ProjectArtifactLoader(SkipExtensions, PreparedSceneCaches.current()).load(bytes);
    for (part in dynamicParts) {
      final expected = "project:" + part;
      var found = false;
      for (record in generated.objects) {
        if (record.id == expected) {
          record.dynamicBody = true;
          found = true;
        }
      }
      if (!found) throw 'Screwdriving fixture is missing dynamic part "$part"';
    }
    return generated;
  }

  public static function loadEquipment():GeneratedAssemblyScene
    return ProjectArtifactLoader(SkipExtensions, PreparedSceneCaches.current()).load(ScrewdrivingPreviewFixture.cell());

  public static function loadOne():GeneratedAssemblyScene
    return loadWithDynamicParts(ScrewdrivingOnePreviewFixture.one(), ["work/flange/screw1"]);

  public static function loadAssembly():GeneratedAssemblyScene
    return loadWithDynamicParts(ScrewdrivingAssemblyPreviewFixture.assembly(), ASSEMBLY_DYNAMIC_PARTS);

  public static function loadStaged():GeneratedAssemblyScene
    return loadWithDynamicParts(ScrewdrivingAssemblyPreviewFixture.staged(), ASSEMBLY_DYNAMIC_PARTS);

  public static function loadFed():GeneratedAssemblyScene
    return loadWithDynamicParts(ScrewdrivingAssemblyPreviewFixture.fed(), ASSEMBLY_DYNAMIC_PARTS);

  public static function loadBlown():GeneratedAssemblyScene
    return loadWithDynamicParts(ScrewdrivingAssemblyPreviewFixture.blown(), ASSEMBLY_DYNAMIC_PARTS);

  public static function loadRegistered():GeneratedAssemblyScene
    return loadWithDynamicParts(ScrewdrivingAssemblyPreviewFixture.registered(), ASSEMBLY_DYNAMIC_PARTS);

  public static function loadForceSearch():GeneratedAssemblyScene
    return loadWithDynamicParts(ScrewdrivingAssemblyPreviewFixture.forceSearch(), ASSEMBLY_DYNAMIC_PARTS);

  public static function loadRegisteredForceSearch():GeneratedAssemblyScene
    return loadWithDynamicParts(ScrewdrivingAssemblyPreviewFixture.registeredForceSearch(), ASSEMBLY_DYNAMIC_PARTS);

  public static function exportOne():Bytes
    return withPortableProject(ScrewdrivingOnePreviewFixture.one(), ["work/flange/screw1"]);

  public static function exportAssembly():Bytes
    return withPortableProject(ScrewdrivingAssemblyPreviewFixture.assembly(), ASSEMBLY_DYNAMIC_PARTS);

  public static function exportStaged():Bytes
    return withPortableProject(ScrewdrivingAssemblyPreviewFixture.staged(), ASSEMBLY_DYNAMIC_PARTS);

  public static function exportFed():Bytes
    return withPortableProject(ScrewdrivingAssemblyPreviewFixture.fed(), ASSEMBLY_DYNAMIC_PARTS);

  public static function exportBlown():Bytes
    return withPortableProject(ScrewdrivingAssemblyPreviewFixture.blown(), ASSEMBLY_DYNAMIC_PARTS);
}
