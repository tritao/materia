package app;

import TendingCell;
import TendingControllers;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PreparedSceneCaches;
import materia.project.scene.ProjectLoadControl;
import std.bytes.Bytes;

/** In-process machine-tending scene fixtures preserving exact dynamic-part lists from the retired manifests. */
class MachineTendingSceneFixture {
  static final DYNAMIC_PARTS:Array<String> = [
    "infeed/blank-0-0",
    "infeed/blank-0-1",
    "infeed/blank-0-2",
    "infeed/blank-1-0",
    "infeed/blank-1-1",
    "infeed/blank-1-2"
  ];

  static function loadWithDynamicParts(bytes:Bytes, ?control:ProjectLoadControl):MachineScene {
    final generated = MachineArtifacts.artifactLoader(SkipExtensions, PreparedSceneCaches.current()).load(bytes,
      control);
    for (part in DYNAMIC_PARTS) {
      final expected = "project:" + part;
      var found = false;
      for (record in generated.objects) {
        if (record.id == expected) {
          record.dynamicBody = true;
          found = true;
        }
      }
      if (!found) throw 'Machine-tending fixture is missing dynamic part "$part"';
    }
    return generated;
  }

  public static function loadControllers(?control:ProjectLoadControl):MachineScene
    return loadWithDynamicParts(TendingControllers.preview(), control);

  public static function loadCell(?variant:String, ?control:ProjectLoadControl):MachineScene {
    final bytes = switch (variant) {
      case null | "production": TendingCell.preview();
      case "offset-trays": TendingCell.offsetTraysPreview();
      default: throw 'Unknown machine-tending variant "$variant"';
    };
    return loadWithDynamicParts(bytes, control);
  }
}
