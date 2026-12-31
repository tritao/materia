package materia.machine.ui;

import app.core.ui.SceneEditSurface;
import app.core.workbench.Workbench.WorkbenchHost;
import materia.machine.sim.ui.MachineSimulationHostService;
import materia.machine.sim.ui.MachineSimulationHostService.MachineSimulationServices;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import materia.cad.ui.CadFeatureEditing.CadSceneSurfaces;
import materia.cam.commands.CamJobAuthoring;
import materia.cam.commands.CamJobVerifier;
import materia.jobs.MachiningJobExtension.MachiningJobAttachment;
import materia.machine.process.cnc.StockSimulationSession;
import materia.machine.stock.ui.StockSimulationKind;
import materia.machine.stock.ui.StockSimulationKind.StockSimulationStore;
import materia.project.FileAccess;
import std.bytes.Bytes;
import std.fs.Path;

/** The CNC workbench's commands: stock to cut, and the project's machining job to simulate and add to. */
class MachiningCommands {
  public static function register(commands:CommandRegistry, host:WorkbenchHost):Void {
    // Asked again each time: a new document replaces the scene and keeps the commands.
    function stockScene():Null<SceneEditSurface> return host.sceneSurface as? SceneEditSurface;
    if (stockScene() != null) {
      commands.register(Command("scene.create-stock-simulation", "Add stock simulation", () -> {
        host.runSceneEdit("Could not add stock simulation", () -> {
          final scene = stockScene();
          return scene != null && StockSimulationKind.createStockSimulation(scene);
        });
      }, null, () -> host.canEditObjects() && stockScene()?.canCreate() == true));
    }
    final machine = host.extensions.get(MachineSimulationServices.HOST);
    if (machine != null && stockScene() != null) registerJobCommands(commands, host, machine);
  }

  /**
   * Cutting the project's machining job in a stock simulation, and adding an operation on the picked face to its file.
   * The job's file is read each time, so both follow what was last written to it.
   */
  static function registerJobCommands(commands:CommandRegistry, host:WorkbenchHost,
      machine:MachineSimulationHostService):Void {
    function stockScene():Null<SceneEditSurface> return host.sceneSurface as? SceneEditSurface;
    function jobPath():Null<String> {
      for (payload in machine.machineDocument.attachedPayloads()) {
        final job = payload as? MachiningJobAttachment;
        if (job != null) return job.path;
      }
      return null;
    }
    function pickedFace():Null<String> {
      final scene = CadSceneSurfaces.of(host.sceneSurface);
      final index = scene?.pickedFaceInfo()?.index;
      return index == null ? null : scene?.activePart()?.faceName(index);
    }
    commands.register(Command("cam.load-job-simulation", "CAM: Simulate the machining job", () -> {
      final path = jobPath();
      final scene = stockScene();
      if (path == null || scene == null) return;
      host.runSceneEdit("Could not simulate the job", () -> {
        final session = switch StockSimulationSession.fromAttachment(readJob(path, FileAccess.readText(path)),
          {baseDir: directoryOf(path)}) {
            case Ok(loaded): loaded;
            case Err(reason): throw reason;
          };
        // The new object takes the session by its job path, which is saved with the scene.
        final store = scene.extensions.getOrCreate(StockSimulationStore.SCENE_KEY, () -> StockSimulationStore());
        store.offer(path, session);
        defer store.withdraw(path);
        return StockSimulationKind.createStockSimulation(scene, path);
      });
      host.invalidateView();
    }, null, () -> jobPath() != null && host.canEditObjects()
      && stockScene()?.canCreate() == true));

    commands.register(Command("cam.add-face-operation", "CAM: Add a pocket on the picked face to the job", () -> {
      final path = jobPath();
      final face = pickedFace();
      if (path == null || face == null) return;
      try {
        host.log(addPocket(path, face));
      } catch (error:Exception) {
        host.reportFailure("CAM: " + error.message);
      }
      host.invalidateView();
    }, null, () -> !host.isDocumentBlocked() && jobPath() != null && pickedFace() != null));
  }

  /**
   * Appends a pocket on `face` to the job file at `path`, cut with the first tool no drilling uses, and says what was
   * added. The file is left alone when the job would no longer compile.
   */
  static function addPocket(path:String, face:String):String {
    final source = FileAccess.readText(path);
    final job = readJob(path, source);
    final tool = job.tools.find(t -> !job.operations.exists(op -> op.kind == "drill" && op.toolId == t.id));
    if (tool == null) throw "The job has no milling tool for a pocket";
    var number = 1;
    while (job.operations.exists(op -> op.id == 'op_face_$number')) number++;
    final added = switch CamJobAuthoring.appendFaceOperation(source,
      {id: 'op_face_$number', label: 'Face $number', kind: "pocket", toolId: tool.id, faceName: face}) {
        case Ok(text): text;
        case Err(reason): throw reason;
      };
    if (CamJobVerifier.plan(readJob(path, added), {baseDir: directoryOf(path)}) is Err(reason)) throw reason;
    FileAccess.writeAtomic(path, Bytes.ofString(added));
    return 'Added operation "Face $number" on $face with tool #${tool.id} to $path';
  }

  static function readJob(path:String, source:String):MachiningJobAttachment return switch CamJobVerifier.parseJob(path,
    source) {
      case Ok(job): job;
      case Err(reason): throw reason;
    };

  static function directoryOf(path:String):String return Path.of(path).parent()?.toString() ?? ".";
}
