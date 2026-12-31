package tests;

import app.Present;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Part;
import materia.machine.assembly.PosedParts;
import materia.sim.blueprint.presentation.ui.AssemblyPresentationHost;

/** Compare actual CAD/BOM outputs with fixed export metadata, without normalizing output bytes. */
class PresentationExportInvariantTests {
  public static function run(session:app.project.ProjectDocumentSession,
      assembly:materia.machine.assembly.MachineAssembly,
      viewport:app.viewport.EditorPerspectiveViewport,
      directory:String):Void {
    final vpHost = AssemblyPresentationHost.of(viewport.presentationHost);
    final controller = vpHost?.controller;
    if (vpHost == null || controller == null) throw "Missing export-test presentation";
    final stepPath = directory + "/engineering.step";
    final bomPath = directory + "/engineering-bom.json";
    var checks = 0;
    function check(ok:Bool, message:String):Void {
      checks++;
      if (!ok) throw message;
    }
    function exportStep():std.bytes.Bytes {
      final definition = session.projectAssemblyDefinition;
      final state = session.projectAssemblyState;
      if (definition == null || state == null) throw "Missing engineering export state";
      final runtime = AssemblyState(definition, state);
      final parts:Array<Part> = [];
      defer for (part in parts) part.close();
      for (row in assembly.components()) {
        final local = row.component.geometry();
        defer local.close();
        parts.push(PosedParts.moved(local, runtime.worldPose(row.id)));
      }
      final shape = materia.cad.Shape.compound([for (part in parts) part.shape]);
      {
        defer shape.close();
        shape.exportStep(stepPath);
      }
      return std.fs.Files.read(stepPath).unwrap();
    }
    function exportBom():String {
      std.fs.Files.writeText(bomPath, materia.project.CanonicalJson.write(assembly.billOfMaterials().lines())).unwrap();
      return std.fs.Files.readText(bomPath).unwrap();
    }
    final oldEpoch = std.process.Environment.variable("SOURCE_DATE_EPOCH");
    std.process.Environment.setVariable("SOURCE_DATE_EPOCH", "0");
    function restore():Void if (oldEpoch == null) std.process.Environment.removeVariable("SOURCE_DATE_EPOCH")
      else std.process.Environment.setVariable("SOURCE_DATE_EPOCH", Present.of(oldEpoch));
    try {
      viewport.resetPresentation();
      final baseline = exportStep();
      final bom = exportBom();
      std.fs.Files.write(directory + "/baseline.step", baseline).unwrap();
      final imported = materia.cad.Shape.importStep(stepPath);
      final volume = imported.volume();
      imported.close();
      check(Math.abs(volume - 2000) < 1e-6, "Reproducible STEP retains both engineering solids");
      check(baseline.toString().contains("1970-01-01T00:00:00"), "STEP export honors the fixed creation timestamp");
      function unchanged():Void {
        vpHost.frame();
        check(exportStep().compare(baseline) == 0,
          "Complete exported STEP bytes are identical across presentation changes");
        check(exportBom() == bom, "Complete exported BOM bytes are identical across presentation changes");
      }
      for (view in controller.record.views) {
        for (amount in [0.0, 1.0]) {
          vpHost.selectView(view.id, viewport);
          vpHost.setExplode(amount, viewport);
          unchanged();
        }
      }
      for (procedure in controller.record.procedures) {
        vpHost.selectProcedure(procedure.id, viewport);
        for (_ in 0...procedure.steps.length + 1) {
          unchanged();
          controller.next(false);
        }
      }
      std.process.Environment.setVariable("SOURCE_DATE_EPOCH", "invalid");
      var rejected = false;
      try exportStep() catch (_:Exception) rejected = true;
      check(rejected && std.fs.Files.read(stepPath).unwrap().compare(baseline) == 0,
        "An invalid timestamp is rejected before changing an existing export");
      restore();
      viewport.resetPresentation();
      println('Presentation exports: $checks checks passed');
    } catch (error:Exception) {
      restore();
      throw error;
    }
  }
}
