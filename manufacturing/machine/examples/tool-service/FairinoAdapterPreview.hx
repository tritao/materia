import materia.assembly.AssemblyFrames;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.robotics.FairinoDualToolAdapter;
import materia.project.SceneArtifact;

class FairinoAdapterPreview {
  static function check(ok:Bool, label:String):Void {
    if (!ok) throw label;
  }
  public static function main():Void {
    var root = std.fs.Files.canonical(std.fs.Files.workingDirectory().toString()).unwrap().toString();
    while (!std.fs.Files.metadata(root + "/manufacturing/machine/examples/tool-service/haxeon.toml").isOk()) {
      final parent = ({final _p = std.fs.Path.of(root).parent();
      _p?.toString() ?? "";
      });
      if (parent == root || parent == "") throw "Cannot locate Materia repository";
      root = parent;
    }
    final dir = root + "/manufacturing/machine/examples/tool-service/build/fairino-adapters";
    std.fs.Files.createDirectory(dir).unwrap();
    final assembly = MachineAssembly();
    assembly.group("Tool adapters");
    final records:Array<{
      variant:String,
      manufacturer:String,
      manufacturerPartNumber:String,
      supplier:String,
      supplierPartNumber:String,
      sourceUrl:String,
      externalPower:Bool,
      geometryStatus:String,
      pinoutVerified:Bool,
      currentRatingA:Null<Float>
    }> = [];
    for (variant in ["Standard", "Expert"]) {
      final adapter = FairinoDualToolAdapter(variant);
      final restored = cast(FairinoDualToolAdapter.recipeType().create(adapter.values()), FairinoDualToolAdapter);
      check(restored.designation == adapter.designation && restored.externalPower == adapter.externalPower,
        "Recipe round trip");
      check(!adapter.codeOnly && adapter.bom.typeId != null, "Purchased registered BOM component");
      check(adapter.hasPort("powerIn") && adapter.bridges().length == 0, "Unverified wiring must not become a circuit");
      check(adapter.port("powerIn").connector == (adapter.externalPower ? "externalPower" : "robot"),
        "Power source distinction");
      final part = adapter.geometry();
      check(part.valid() && part.volume() > 0, "Invalid adapter CAD");
      part.exportStep(dir + "/" + variant.toLowerCase() + ".step");
      part.close();
      final single = MachineAssembly();
      single.group("Tool adapters");
      single.addComponent("adapter", adapter);
      single.exposePort("robotSignal", "adapter", "robotSignal");
      single.exposePort("powerIn", "adapter", "powerIn");
      std.fs.Files.write(dir + "/" + variant.toLowerCase() + ".mtrg",
        SceneArtifact.encode(AssemblyPreview.scene(single, "Fairino " + variant + " estimated layout"))).unwrap();
      assembly.addComponent(variant, adapter, AssemblyFrames.translation(variant == "Expert" ? 100 : 0, 0, 0));
      records.push({
        variant: variant,
        manufacturer: "Fairino",
        manufacturerPartNumber: adapter.manufacturerPartNumber,
        supplier: "Welectron",
        supplierPartNumber: adapter.supplierPartNumber,
        sourceUrl: adapter.sourceUrl,
        externalPower: adapter.externalPower,
        geometryStatus: adapter.geometryStatus,
        pinoutVerified: adapter.pinoutVerified,
        currentRatingA: adapter.currentRatingA
      });
    }
    // Repeated purchased units aggregate; Standard and Expert remain separate lines.
    assembly.addComponent("Standard-spare", FairinoDualToolAdapter(), AssemblyFrames.translation(-100, 0, 0));
    final selected = MachineAssembly();
    selected.group("Tool adapters");
    materia.machine.robotics.DhDualGripperServices.addPurchases(selected);
    final selectedBom = selected.billOfMaterials();
    check(selectedBom.lines().length == 1
      && selectedBom.quantity("ICACX1500GSCEXP") == 1 && selectedBom.quantity("ICACX1500GSCSTA") == 0,
      "Dual PGC selection must purchase one Expert");
    std.fs.Files.writeText(dir + "/selected-dual-gripper-bom.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(selectedBom.lines()), "  ")).unwrap();
    final bom = assembly.billOfMaterials();
    check(bom.lines().length == 2 && bom.quantity("ICACX1500GSCSTA") == 2 && bom.quantity("ICACX1500GSCEXP") == 1,
      "Assembly BOM aggregation");
    std.fs.Files.writeText(dir + "/bom-check.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(bom.lines()), "  ")).unwrap();
    std.fs.Files.writeText(dir + "/products.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(records), "  ")).unwrap();
    println("Both adapter CAD exports, recipe round trips, power endpoints and assembly BOM aggregation passed: "
      + dir);
  }
}
