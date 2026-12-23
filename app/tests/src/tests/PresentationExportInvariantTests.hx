package tests;

import app.Present;
import cadkit.modeling.AssemblyState;
import cadkit.modeling.Part;
import machinekit.assembly.PosedParts;

/** Compare actual CAD/BOM outputs with fixed export metadata, without normalizing output bytes. */
class PresentationExportInvariantTests {
  public static function run(session:app.ProjectDocumentSession,
      assembly:machinekit.assembly.MachineAssembly,
      viewport:app.EditorPerspectiveViewport,
      directory:String):Void {
    var controller = viewport.presentation;
    if (controller == null) throw "Missing export-test presentation";
    var stepPath = directory + "/engineering.step", bomPath = directory + "/engineering-bom.json";
    var checks = 0;
    function check(ok:Bool, message:String):Void {
      checks++;
      if (!ok) throw message;
    }
    function exportStep():std.bytes.Bytes {
      var definition = session.projectAssemblyDefinition, state = session.projectAssemblyState;
      if (definition == null || state == null) throw "Missing engineering export state";
      var runtime = new AssemblyState(definition, state), parts:Array<Part> = [];
      try {
        for (row in assembly.components()) {
          var local = row.component.geometry();
          try {
            parts.push(PosedParts.moved(local, runtime.worldPose(row.id)));
            local.close();
          } catch (error:Exception) {
            local.close();
            throw error;
          }
        }
        var shape = cadkit.Shape.compound([for (part in parts) part.shape]);
        try {
          shape.exportStep(stepPath);
          shape.close();
        } catch (error:Exception) {
          shape.close();
          throw error;
        }
        for (part in parts) part.close();
        return std.fs.Files.read(stepPath).unwrap();
      } catch (error:Exception) {
        for (part in parts) part.close();
        throw error;
      }
    }
    function exportBom():String {
      std.fs.Files.writeText(bomPath, materia.project.CanonicalJson.write(assembly.billOfMaterials().lines())).unwrap();
      return std.fs.Files.readText(bomPath).unwrap();
    }
    var oldEpoch = std.process.Environment.variable("SOURCE_DATE_EPOCH");
    std.process.Environment.setVariable("SOURCE_DATE_EPOCH", "0");
    function restore():Void if (oldEpoch == null) std.process.Environment.removeVariable("SOURCE_DATE_EPOCH")
      else std.process.Environment.setVariable("SOURCE_DATE_EPOCH", Present.of(oldEpoch));
    try {
      viewport.resetPresentation();
      var baseline = exportStep(), bom = exportBom();
      std.fs.Files.write(directory + "/baseline.step", baseline).unwrap();
      var imported = cadkit.Shape.importStep(stepPath);
      var volume = imported.volume();
      imported.close();
      check(Math.abs(volume - 2000) < 1e-6, "Reproducible STEP retains both engineering solids");
      check(baseline.toString().indexOf("1970-01-01T00:00:00") >= 0, "STEP export honors the fixed creation timestamp");
      function unchanged():Void {
        viewport.presentationFrame();
        check(exportStep().compare(baseline) == 0,
          "Complete exported STEP bytes are identical across presentation changes");
        check(exportBom() == bom, "Complete exported BOM bytes are identical across presentation changes");
      }
      for (view in controller.record.views) for (amount in [0.0, 1.0]) {
        viewport.selectPresentationView(view.id);
        viewport.setPresentationExplode(amount);
        unchanged();
      }
      for (procedure in controller.record.procedures) {
        viewport.selectPresentationProcedure(procedure.id);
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
