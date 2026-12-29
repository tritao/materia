import EnclosureKitPreview;
import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Location;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.machine.component.Bom;
import materia.machine.enclosure.EnclosureFrame;
import materia.machine.enclosure.EnclosurePanel;
import materia.project.SceneArtifact;

class EnclosureGeometryChecks {
  static function posed(assembly:materia.machine.assembly.MachineAssembly,
      state:materia.cad.modeling.AssemblyState, id:String):Part {
    final pose = state.worldPose(id);
    final x = AssemblyFrames.transformVector(pose, 1, 0, 0);
    final z = AssemblyFrames.transformVector(pose, 0, 0, 1);
    for (entry in assembly.components()) {
      if (entry.id == id) {
        final local = entry.component.geometry();
        final result = local.placed(Location(Plane(Vector(pose.x, pose.y, pose.z),
          Vector(x.x, x.y, x.z),
          Vector(z.x, z.y, z.z))));
        local.close();
        return result;
      }
    }
    throw 'Missing $id';
  }
  public static function main():Void {
    final panel = EnclosurePanel(1000, 800, "stainless-faced-acm");
    final solid = panel.geometry();
    if (Math.abs(solid.volume() - 1000 * 800 * 4.7) > 0.01) throw "Panel geometry lost layer thickness";
    solid.close();
    if (Math.abs(panel.massProperties().mass - 0.8 * 11.39) > 1e-9) throw "Panel mass used only core density";
    final rebuilt = EnclosurePanel.recipeType().create(panel.values());
    if (rebuilt.bom.valuesKey != panel.bom.valuesKey || Math.abs(rebuilt.massProperties().mass
      - panel.massProperties().mass) > 1e-9) {
      throw "Panel recipe did not reproduce construction";
    }
    final bom = Bom();
    bom.addComponent(panel, 2);
    final lines = bom.lines();
    final metadata:Null<materia.machine.component.BomItem.BomProperties> = lines[0].properties;
    if (lines[0].quantity != 2 || metadata == null
      || metadata.construction.layers.length != 3) {
      throw "Aggregate BOM lost layer metadata or quantity";
    }
    final frame = EnclosureFrame(1000, 600, 800);
    final frameProblems = frame.validate();
    if (frameProblems.length != 0 || frame.components().length != 12)
      throw 'Frame members/mates invalid (${frame.components().length} members): ${frameProblems.join("; ")}';
    final assembly = EnclosureKitPreview.assembly();
    if (assembly.validate().length != 0) throw "Enclosure assembly invalid";
    final restored = materia.machine.assembly.MachineAssembly.decode(assembly.encode(),
      materia.machine.enclosure.EnclosureComponents.registry());
    if (restored.components().length != assembly.components().length) throw "Enclosure recipe round trip lost parts";
    final saved:materia.machine.assembly.MachineAssemblyDescription.SavedBomItem = {
      partNumber: panel.bom.partNumber,
      description: panel.bom.description,
      quantity: 1,
      material: panel.bom.material,
      properties: metadata
    };
    final savedAgain:materia.machine.assembly.MachineAssemblyDescription.SavedBomItem =
      std.wire.JsonWire
      .decode<materia.machine.assembly.MachineAssemblyDescription.SavedBomItem>(std.wire.JsonWire.encode(saved))
      .unwrap();
    final savedMetadata:Null<materia.machine.component.BomItem.BomProperties> = savedAgain.properties;
    if (savedMetadata == null
      || savedMetadata.construction.layers.length != 3) {
      throw "Saved BOM lost construction metadata";
    }
    final model = materia.cad.modeling.AssemblyModel("mm");
    assembly.addTo(model, "");
    final state = materia.cad.modeling.AssemblyState(model.definition("enclosure-kit"));
    final start = state.worldPose("door/leaf").x;
    for (step in 0...11) {
      state.setJoint("door/slide", 510 * step / 10);
      final leaf = posed(assembly, state, "door/leaf");
      for (entry in assembly.components()) {
        if (entry.id != "door/leaf") {
          final fixed = posed(assembly, state, entry.id);
          final common = leaf.intersect(fixed);
          final volume = common.volume();
          common.close();
          fixed.close();
          if (volume > 0.001) throw 'Door intersects ${entry.id} at $step';
        }
      }
      leaf.close();
    }
    if (Math.abs(state.worldPose("door/leaf").x - start - 510) > 1e-6) throw "Door stroke or mount moved incorrectly";
    final scene = SceneArtifact.decode(EnclosureKitPreview.preview());
    if (scene.assemblyDefinition == null || scene.parts.length == 0) throw "Scene lost enclosure geometry";
    EnclosureKitPreview.main();
    println("Enclosure panel, recipe, BOM, frame, door sweep and scene checks passed");
  }
}
