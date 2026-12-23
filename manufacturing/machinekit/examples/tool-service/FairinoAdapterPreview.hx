import machinekit.assembly.AssemblyPreview;
import machinekit.assembly.MachineAssembly;
import machinekit.robotics.FairinoDualToolAdapter;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact;

class FairinoAdapterPreview {
  static function check(ok:Bool, label:String):Void {
    if (!ok) throw label;
  }
  public static function main():Void {
    var root = std.fs.Files.canonical(std.fs.Files.workingDirectory().toString()).unwrap().toString();
    while (!std.fs.Files.metadata(root + "/manufacturing/machinekit/examples/tool-service/haxeon.toml").isOk()) {
      var parent = ({var _p = std.fs.Path.of(root).parent();
      _p == null ? "" : _p.toString();
      });
      if (parent == root || parent == "") throw "Cannot locate Materia repository";
      root = parent;
    }
    var dir = root + "/manufacturing/machinekit/examples/tool-service/build/fairino-adapters";
    std.fs.Files.createDirectory(dir).unwrap();
    var assembly = new MachineAssembly();
    assembly.group("Tool adapters");
    var records:Array<{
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
      var adapter = new FairinoDualToolAdapter(variant);
      var restored = cast(FairinoDualToolAdapter.recipeType().create(adapter.values()), FairinoDualToolAdapter);
      check(restored.designation == adapter.designation && restored.externalPower == adapter.externalPower,
        "Recipe round trip");
      check(!adapter.codeOnly && adapter.bom.typeId != null, "Purchased registered BOM component");
      check(adapter.hasPort("powerIn") && adapter.bridges().length == 0, "Unverified wiring must not become a circuit");
      check(adapter.port("powerIn").connector == (adapter.externalPower ? "externalPower" : "robot"),
        "Power source distinction");
      var part = adapter.geometry();
      check(part.valid() && part.volume() > 0, "Invalid adapter CAD");
      part.exportStep(dir + "/" + variant.toLowerCase() + ".step");
      part.close();
      var single = new MachineAssembly();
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
    assembly.addComponent("Standard-spare", new FairinoDualToolAdapter(), AssemblyFrames.translation(-100, 0, 0));
    var selected = new MachineAssembly();
    selected.group("Tool adapters");
    machinekit.robotics.DhDualGripperServices.addPurchases(selected);
    var selectedBom = selected.billOfMaterials();
    check(selectedBom.lines().length == 1
      && selectedBom.quantity("ICACX1500GSCEXP") == 1 && selectedBom.quantity("ICACX1500GSCSTA") == 0,
      "Dual PGC selection must purchase one Expert");
    std.fs.Files.writeText(dir + "/selected-dual-gripper-bom.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(selectedBom.lines()), "  ")).unwrap();
    var bom = assembly.billOfMaterials();
    check(bom.lines().length == 2 && bom.quantity("ICACX1500GSCSTA") == 2 && bom.quantity("ICACX1500GSCEXP") == 1,
      "Assembly BOM aggregation");
    std.fs.Files.writeText(dir + "/bom-check.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(bom.lines()), "  ")).unwrap();
    std.fs.Files.writeText(dir + "/products.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(records), "  ")).unwrap();
    println("Both adapter CAD exports, recipe round trips, power endpoints and assembly BOM aggregation passed: "
      + dir);
  }
}
