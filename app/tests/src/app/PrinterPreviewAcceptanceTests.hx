package app;

import nativekit.sim.SimulationFidelity;
import app.Main.ReferenceEditorApp;
import sys.FileSystem;

/** Real generated CAD/model adapter, viewport presentation and Play admission. */
@:access(app.Main.ReferenceEditorApp)
class PrinterPreviewAcceptanceTests {
  static function check(ok:Bool,message:String):Void { if (!ok) throw message; }
  static function scrub(preview:ProjectKinematicPreview,seconds:Float):Void {
    preview.cursor.seek(seconds);
    var deadline=Sys.time()+30;
    while (preview.cursor.playing && Sys.time()<deadline) { preview.cursor.pump(); Sys.sleep(0.001); }
    check(preview.cursor.failure==null,'geometry preview failed: ${preview.cursor.failure}');
    check(!preview.cursor.playing && Math.abs(preview.cursor.time-seconds)<1e-9,"geometry seek reaches its exact plan time");
  }
  public static function run(root:String):Void {
    var manifest=FileSystem.fullPath(root+"/machinekit/examples/printer/materia.project.json");
    var generated=MateriaProjectRunner.loadProject(manifest);
    var job=generated.printJob;
    if (job==null) throw "Printer fixture has no print job";
    // A short test program, preserving the generated machine/drive data.
    job.source="G21\nG90\nM82\nG92 E0\nG1 X115 Y110 Z0.6 F3000\n;LAYER_CHANGE\n;Z:0.6\n;HEIGHT:0.2\n;TYPE:External perimeter\nG1 X120 Y110 E0.2 F1200\n";
    FileSystem.createDirectory(root+"/build/sf5");
    var editor=new ReferenceEditorApp(null,root+"/build/sf5/preview-workspace.json");
    try {
      editor.session.openGeneratedProject(generated,manifest); editor.documentChanged();
      editor.previewFidelity=SimulationFidelity.Kinematic;
      check(editor.commands.execute("sim.preview"),"the editor exposes the preview command");
      var preview=editor.kinematicPreview;
      if (preview==null) throw 'Preview did not open: ${editor.logLines.join(" | ")}';
      check(!editor.simulation.isActive() && editor.simulation.activeSession()==null,
        "geometry preview creates no application physics/device session");
      var initial=haxe.Json.stringify(preview.poses());
      scrub(preview,0.05); var posed=haxe.Json.stringify(preview.poses());
      check(posed!=initial,"CAD poses follow the certified motion");
      scrub(preview,0); check(haxe.Json.stringify(preview.poses())==initial,"backward scrub restores all CAD part poses");
      scrub(preview,0.05); check(haxe.Json.stringify(preview.poses())==posed,"CAD replay is bit-identical after a backward seek");
      preview.cursor.resume();
      var materialDeadline=Sys.time()+30;
      while (!preview.cursor.completed && Sys.time()<materialDeadline) { preview.cursor.pump(); preview.present(); Sys.sleep(0.001); }
      check(preview.cursor.completed && preview.cursor.failure==null,"the deposition fixture completes");
      var material=preview.stock;
      if (material==null) throw "Preview did not create material stock";
      var volume=material.stock.volume(),endTime=preview.cursor.time,beads=material.beads;
      check(material.beads>0 && volume>0,"planned filament creates deposited material");
      var mesh=material.geometry();
      check(mesh.vertexCount()>0,"preview material has a visible contour mesh");
      scrub(preview,0);
      var empty=preview.stock;
      if (empty==null) throw "Rewind did not reset material stock";
      check(empty.stock.volume()==0 && empty.beads==0,"rewind removes material from the future");
      // Non-grid forward stops must not change the stock at the same final clock.
      scrub(preview,0.011); scrub(preview,0.037); scrub(preview,endTime);
      var rebuilt=preview.stock;
      if (rebuilt==null) throw "Replay lost its material stock";
      check(rebuilt.stock.volume()==volume && rebuilt.beads==beads,
        "material volume and bead count are identical after rewind and irregular forward scrubs");
      materialDeadline=Sys.time()+30;
      while (preview.needsFrame() && Sys.time()<materialDeadline) { preview.present(); Sys.sleep(0.001); }
      check(!preview.needsFrame(),"current material meshes finish publishing after a scrub");
      var snapshot=new ApplicationPresentationSnapshot(null,[],preview.poses(),SimulationFidelity.Kinematic,0,
        preview.cursor.time,preview.cursor.revision);
      check(snapshot.fidelity==SimulationFidelity.Kinematic && snapshot.simulationTime==preview.cursor.time,
        "the viewport snapshot carries geometry fidelity and its plan clock");
      editor.simulation.setBackend(ApplicationSimulation.MUJOCO);
      editor.simulation.setFidelity(SimulationFidelity.Ideal);
      check(editor.commands.execute("sim.play"),"Play remains a distinct command");
      check(editor.kinematicPreview==null && editor.simulation.fidelity==SimulationFidelity.Physical,
        "Play closes geometry preview and requests Physical regardless of preview selection");
      var deadline=Sys.time()+90;
      while (editor.simulationBuild!=null && Sys.time()<deadline) { editor.tick(); Sys.sleep(0.001); }
      check(editor.simulation.isActive(),'physical preparation succeeds: ${editor.logLines.join(" | ")}');
      var active=editor.simulation.activeSession();
      if (active==null) throw "Play installed no simulation session";
      active.acceptance("editor Physical Play",SimulationFidelity.Physical).check(
        active.fidelity==SimulationFidelity.Physical,"Play installs an actual Physical session");
      editor.stopSimulation();
      deadline=Sys.time()+60;
      while (editor.simulationStop!=null && Sys.time()<deadline) { editor.tick(); Sys.sleep(0.001); }
      check(!editor.simulation.isActive() && editor.simulationStop==null,"Stop retires the physical session");
    } catch (error:Dynamic) { editor.dispose(); throw error; }
    editor.dispose(); Sys.println("Printer editor fidelity acceptance passed");
  }
}
