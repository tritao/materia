package app;

import app.Present;
import app.project.ProjectDocumentSession;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.printing.ui.PrintJobCapability;
import materia.machine.process.printing.ProjectKinematicPreview;
import materia.machine.sim.ui.EditorMachineDocument;
import materia.machine.testing.CoreXyPrinterPreviewFixture;
import materia.project.CanonicalJson;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.sim.ui.EditorSceneSimulationHost;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import std.Int64;

/** Full-size geometry through the same editor adapter and the unchanged physical
 * cube oracle. Input assumptions have zero elapsed time and are reported. */
@:access(app.scene.EditorScene)
@:access(materia.machine.process.printing.PrintingStock)
@:access(materia.toolpath.motion.StockMeshes)
class KinematicCubeAcceptanceTests {
  public static function run(_root:String):Void {
    final generated = MachineArtifacts.artifactLoader(SkipExtensions).load(CoreXyPrinterPreviewFixture.cube());
    final project = ProjectDocumentSession(false);
    project.openGeneratedProject(generated, null);
    final preview = ProjectKinematicPreview(Present.of(project.extensions.get(SimulationHostServices.PROJECT)),
      EditorSceneSimulationHost.of(project.scene), 0.01, 0.00005);
    defer {
      preview.dispose();
      project.dispose();
    }
    final chunked = std.process.Environment.variable("KINEMATIC_CUBE_CHUNKED") == "1";
    final started = std.time.Clock.unixTime();
    final deadline = started + 1800.0;
    var assumptions = 0;
    var lastReport = started;
    while (!preview.cursor.completed && preview.cursor.failure == null && std.time.Clock.unixTime() < deadline) {
      final before = preview.cursor.time;
      preview.cursor.pump();
      if (chunked) preview.present();
      if (preview.cursor.barrier is WaitInput(_, _, _)) {
        preview.cursor.assumeInput();
        assumptions++;
      }
      if (preview.cursor.time == before) std.time.Clock.sleep(0.001);
      if (std.time.Clock.unixTime() - lastReport > 30.0) {
        println('Kinematic cube: ${preview.cursor.time} s planned, ${std.time.Clock.unixTime() - started} s wall');
        lastReport = std.time.Clock.unixTime();
      }
    }
    if (!preview.cursor.completed || preview.cursor.failure != null)
      throw 'Kinematic cube did not complete: ${preview.cursor.status()}';
    final replaySeconds = std.time.Clock.unixTime() - started;
    final stock = preview.stock;
    final job = PrintJobCapability.of(EditorMachineDocument.of(project));
    if (stock == null || job == null) throw "Kinematic cube has no material/job";
    final measured = PrinterProjectTests.checkPrintedCubeGeometry(stock, job, 20.0, false, true);
    final beforeMesh = std.time.Clock.unixTime();
    var vertices = 0;
    var chunks = 0;
    var stockMeshBytes = 0.0;
    if (chunked) {
      while (preview.needsFrame() && std.time.Clock.unixTime() < deadline) {
        preview.present();
        std.time.Clock.sleep(0.001);
      }
      if (preview.needsFrame()) throw "Kinematic cube contour publication did not complete";
      for (parts in project.scene.runtimeParts) {
        for (_ in parts.geometries) chunks++;
      }
      if (chunks == 0) throw "Kinematic cube has no published material chunks";
      for (mesh in stock.meshes.chunkMeshes) {
        if (mesh != null) {
          vertices += mesh.vertexCount;
          stockMeshBytes += mesh.positions.length + mesh.normals.length + mesh.colors.length + mesh.indices.length
            + mesh.triangleSources.length;
        }
      }
    } else {
      final mesh = stock.geometry();
      vertices = mesh.vertexCount();
      if (vertices == 0) throw "Kinematic cube has no renderable material";
    }
    println("KINEMATIC_CUBE_ACCEPTANCE " + CanonicalJson.write({
      level: "Kinematic",
      plannedSeconds: preview.cursor.time,
      plannedNs: Int64.toStr(preview.cursor.timeNs()),
      replayWallSeconds: replaySeconds,
      meshWallSeconds: std.time.Clock.unixTime() - beforeMesh,
      wallSeconds: std.time.Clock.unixTime() - started,
      renderMode: chunked ? "live-editor-chunks" : "joined-export",
      chunks: chunks,
      assumptions: assumptions,
      assumedWaitSeconds: 0,
      beads: stock.beads,
      volume: measured.cube.volume,
      fed: measured.fed,
      deposited: stock.deposited,
      low: measured.cube.low,
      high: measured.cube.high,
      holeDiameter: measured.holeDiameter,
      holeOffCentre: measured.holeOffCentre,
      vertices: vertices,
      stockMeshBytes: stockMeshBytes
    }));
  }
}
