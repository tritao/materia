package materia.human.ui;

import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import materia.human.ui.HumanWorkerKind.WorkerSceneSurface;

/** Worker authoring commands registered by the simulation workbench. */
class HumanWorkerCommands {
  public static function register(commands:CommandRegistry, host:WorkbenchHost):Void {
    if (!(host.sceneSurface is WorkerSceneSurface)) return;
    // Asked again each time: a new document replaces the scene and keeps the commands.
    function workerScene():Null<WorkerSceneSurface> return host.sceneSurface as? WorkerSceneSurface;
    commands.register(Command("scene.create-worker", "Add worker", () -> {
      host.runSceneEdit("Could not add worker", () -> workerScene()?.createWorker() == true);
    }, null, () -> host.canEditObjects() && workerScene()?.canCreate() == true));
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
      }, () -> host.runSceneEdit("Could not edit worker job",
        () -> HumanWorkerKind.command(host.sceneSurface, selected)), null, () -> {
          final scene = host.sceneSurface;
          final selectedObject = scene.sceneObject(scene.selectedId);
          return host.canEditObjects() && selectedObject != null && selectedObject.kind == HumanWorkerKind.KIND;
        }));
    }
  }
}
