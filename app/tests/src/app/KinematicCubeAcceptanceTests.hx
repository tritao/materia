package app;

import materia.project.CanonicalJson;
import std.Int64;

/** Full-size geometry through the same editor adapter and the unchanged physical
 * cube oracle. Input assumptions have zero elapsed time and are reported. */
@:access(app.EditorScene)
@:access(toolpathkit.motion.PrintingStock)
@:access(toolpathkit.motion.StockMeshes)
class KinematicCubeAcceptanceTests {
  public static function run(root:String):Void {
    var manifest =
      std.fs.Files.canonical(root + "/manufacturing/machinekit/examples/printer/cube/materia.project.toml").unwrap()
      .toString();
    var generated = MateriaProjectRunner.loadProject(manifest);
    var project = new ProjectDocumentSession(null, false);
    project.openGeneratedProject(generated, manifest);
    var preview = new ProjectKinematicPreview(project, project.scene, 0.01, 0.00005);
    try {
      var chunked = std.process.Environment.variable("KINEMATIC_CUBE_CHUNKED") == "1";
      var started = std.time.Clock.unixTime(),
        deadline = started + 1800.0,
        assumptions = 0,
        lastReport = started;
      while (!preview.cursor.completed && preview.cursor.failure == null && std.time.Clock.unixTime() < deadline) {
        var before = preview.cursor.time;
        preview.cursor.pump();
        if (chunked) preview.present();
        switch preview.cursor.barrier {
          case WaitInput(_, _, _):
            preview.cursor.assumeInput();
            assumptions++;
          case _:
        }
        if (preview.cursor.time == before) std.time.Clock.sleep(0.001);
        if (std.time.Clock.unixTime() - lastReport > 30.0) {
          println('Kinematic cube: ${preview.cursor.time} s planned, ${std.time.Clock.unixTime() - started} s wall');
          lastReport = std.time.Clock.unixTime();
        }
      }
      if (!preview.cursor.completed || preview.cursor.failure != null)
        throw 'Kinematic cube did not complete: ${preview.cursor.status()}';
      var replaySeconds = std.time.Clock.unixTime() - started, stock = preview.stock, job = project.printJob;
      if (stock == null || job == null) throw "Kinematic cube has no material/job";
      var measured = PrinterProjectTests.checkPrintedCubeGeometry(stock, job, 20.0, false, true);
      var beforeMesh = std.time.Clock.unixTime(), vertices = 0, chunks = 0, stockMeshBytes = 0.0;
      if (chunked) {
        while (preview.needsFrame() && std.time.Clock.unixTime() < deadline) {
          preview.present();
          std.time.Clock.sleep(0.001);
        }
        if (preview.needsFrame()) throw "Kinematic cube contour publication did not complete";
        for (parts in project.scene.runtimeParts) for (_ in parts.geometries) chunks++;
        if (chunks == 0) throw "Kinematic cube has no published material chunks";
        for (mesh in stock.meshes.chunkMeshes) if (mesh != null) {
          vertices += mesh.vertexCount;
          stockMeshBytes += mesh.positions.length + mesh.normals.length + mesh.colors.length + mesh.indices.length
            + mesh.triangleSources.length;
        }
      } else {
        var mesh = stock.geometry();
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
    } catch (error:Exception) {
      preview.dispose();
      project.dispose();
      throw error;
    }
    preview.dispose();
    project.dispose();
  }
}
