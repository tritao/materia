package app;

import sys.FileSystem;

/** Full-size geometry through the same editor adapter and the unchanged physical
 * cube oracle. Input assumptions have zero elapsed time and are reported. */
@:access(app.EditorScene)
@:access(app.PrintingStock)
@:access(app.StockMeshes)
class KinematicCubeAcceptanceTests {
  public static function run(root:String):Void {
    var manifest=FileSystem.fullPath(root+"/machinekit/examples/printer/cube/materia.project.json");
    var generated=MateriaProjectRunner.loadProject(manifest);
    var project=new ProjectDocumentSession(null,false);
    project.openGeneratedProject(generated,manifest);
    var preview=new ProjectKinematicPreview(project,project.scene,0.01,0.00005);
    try {
      var chunked=Sys.getEnv("KINEMATIC_CUBE_CHUNKED")=="1";
      var started=Sys.time(),deadline=started+1800,assumptions=0,lastReport=started;
      while (!preview.cursor.completed && preview.cursor.failure==null && Sys.time()<deadline) {
        var before=preview.cursor.time;
        preview.cursor.pump();
        if (chunked) preview.present();
        switch preview.cursor.barrier {
          case WaitInput(_,_,_): preview.cursor.assumeInput(); assumptions++;
          case _:
        }
        if (preview.cursor.time==before) Sys.sleep(0.001);
        if (Sys.time()-lastReport>30) {
          Sys.println('Kinematic cube: ${preview.cursor.time} s planned, ${Sys.time()-started} s wall'); lastReport=Sys.time();
        }
      }
      if (!preview.cursor.completed || preview.cursor.failure!=null)
        throw 'Kinematic cube did not complete: ${preview.cursor.status()}';
      var replaySeconds=Sys.time()-started,stock=preview.stock,job=project.printJob;
      if (stock==null || job==null) throw "Kinematic cube has no material/job";
      var measured=ProjectSourceTests.checkPrintedCubeGeometry(stock,job,20.0,false,true);
      var beforeMesh=Sys.time(),vertices=0,chunks=0,stockMeshBytes=0.0;
      if (chunked) {
        while (preview.needsFrame() && Sys.time()<deadline) { preview.present(); Sys.sleep(0.001); }
        if (preview.needsFrame()) throw "Kinematic cube contour publication did not complete";
        for (parts in project.scene.runtimeParts) for (_ in parts.geometries) chunks++;
        if (chunks==0) throw "Kinematic cube has no published material chunks";
        for (mesh in stock.meshes.chunkMeshes) if (mesh!=null) {
          vertices+=mesh.vertexCount;
          stockMeshBytes+=mesh.positions.length+mesh.normals.length+mesh.colors.length+mesh.indices.length+mesh.triangleSources.length;
        }
      } else {
        var mesh=stock.geometry(); vertices=mesh.vertexCount();
        if (vertices==0) throw "Kinematic cube has no renderable material";
      }
      Sys.println("KINEMATIC_CUBE_ACCEPTANCE "+haxe.Json.stringify({level:"Kinematic",plannedSeconds:preview.cursor.time,plannedNs:haxe.Int64.toStr(preview.cursor.timeNs()),
        replayWallSeconds:replaySeconds,meshWallSeconds:Sys.time()-beforeMesh,wallSeconds:Sys.time()-started,
        renderMode:chunked?"live-editor-chunks":"joined-export",chunks:chunks,assumptions:assumptions,assumedWaitSeconds:0,beads:stock.beads,volume:measured.cube.volume,
        fed:measured.fed,deposited:stock.deposited,low:measured.cube.low,high:measured.cube.high,
        holeDiameter:measured.holeDiameter,holeOffCentre:measured.holeOffCentre,vertices:vertices,stockMeshBytes:stockMeshBytes}));
    } catch (error:Dynamic) { preview.dispose(); project.dispose(); throw error; }
    preview.dispose(); project.dispose();
  }
}
