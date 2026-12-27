package humankit.ui;

import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import humankit.ui.HumanWorkerKind.WorkerSceneSurface;

/** Optional host callbacks decoupling `HumanWorkerCommands` from concrete editor application types. */
typedef HumanWorkerCommandOptions = {
  ?canEditObjects:() -> Bool,
  ?canCreate:() -> Bool,
  ?createWorker:() -> Bool,
  ?runSceneEdit:(String, () -> Bool) -> Void
}

/** Worker authoring commands registered by the simulation workbench. */
class HumanWorkerCommands {
  public static function register(commands:CommandRegistry, host:WorkbenchHost,
      ?options:HumanWorkerCommandOptions):Void {
    final createWorker = options?.createWorker;
    if (createWorker == null && !(host.sceneSurface is WorkerSceneSurface)) return;
    final canEditObjects = options?.canEditObjects ?? host.canEditObjects;
    final canCreate = options?.canCreate ?? (() -> true);
    final runSceneEdit = options?.runSceneEdit ?? host.runSceneEdit;
    final scene = host.sceneSurface;
    if (createWorker != null) {
      commands.register(Command("scene.create-worker", "Add worker", () -> {
        runSceneEdit("Could not add worker", createWorker);
      }, null, () -> canEditObjects() && canCreate()));
    }
    for (command in [
      "scene.worker-add-step",
      "scene.worker-remove-step",
      "scene.worker-step-up",
      "scene.worker-step-down"
    ]) {
      final selected = command;
      commands.register(Command(selected, switch selected {
        case "scene.worker-add-step":
          "Add job step";
        case "scene.worker-remove-step":
          "Remove job step";
        case "scene.worker-step-up":
          "Move job step up";
        default:
          "Move job step down";
      }, () -> runSceneEdit("Could not edit worker job",
        () -> HumanWorkerKind.command(scene, selected)), null, () -> {
          final selectedObject = scene.sceneObject(scene.selectedId);
          return canEditObjects() && selectedObject != null && selectedObject.kind == HumanWorkerKind.KIND;
        }));
    }
  }
}
