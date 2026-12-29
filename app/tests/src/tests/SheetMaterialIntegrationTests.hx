package tests;

import app.persistence.SceneCodec;
import app.scene.EditorScene;
import materia.cad.sheetmetal.BendDimensions;
import materia.cad.sheetmetal.SheetDiagnosis;
import materia.cad.sheetmetal.SheetMaterial;
import materia.cad.sheetmetal.SheetMaterialCatalog;
import materia.cad.ui.SheetMetalAuthoring;
import materia.material.MaterialDef;
import materia.material.MaterialLibrary;
import std.wire.JsonWire;

/** Library-to-stock ownership and current scene persistence retain typed sheet-grade data. */
class SheetMaterialIntegrationTests {
  static function check(value:Bool, label:String):Void {
    if (!value) throw label;
  }
  static function near(actual:Float, expected:Float, label:String):Void {
    check(Math.isFinite(actual) && Math.abs(actual - expected) < 1e-9, label);
  }
  static function diagnosis(code:String, action:() -> Void):Void {
    try {
      action();
    } catch (failure:SheetDiagnosis) {
      if (failure.code == code) return;
      throw failure;
    }
    throw "Expected " + code;
  }
  public static function run():Void {
    final definition = MaterialLibrary.require("mild-steel");
    final stock = SheetMaterial.fromDefinition(definition, 1.5, Math.PI / 3);
    diagnosis("sheet.no-grain-direction", () -> {
      SheetMaterial.fromDefinition(definition, 1.5);
    });
    diagnosis("sheet.not-sheet-material", () -> {
      SheetMaterial.fromDefinition(MaterialLibrary.require("painted"), 1.5);
    });
    near(stock.defaultRadius(Math.PI / 2), 1.5, "library radius scales with stock thickness");
    near(BendDimensions.allowance(stock, 1.5, Math.PI / 2), Math.PI / 2 * 2.07, "library K table drives development");
    final mechanical = stock.mechanical;
    if (mechanical == null) throw "missing stock properties";
    near(mechanical.uts, 400, "library strength copied to stock");
    final defaults = SheetMaterialCatalog.get(definition.id);
    if (defaults == null) throw "missing sheet defaults";
    defaults.kFactorTable[1].k = 0;
    final libraryMechanical = definition.mechanical;
    if (libraryMechanical == null) throw "missing library properties";
    definition.mechanical = {uts: 500, yield: libraryMechanical.yield, youngs: libraryMechanical.youngs};
    near(mechanical.uts, 400, "stock isolates mutable library properties");
    near(BendDimensions.allowance(stock,
      1.5, Math.PI / 2), Math.PI / 2 * 2.07, "stock isolates mutable library K rows");
    final form = SheetMetalAuthoring {materialId = "aluminium-5052-h32", thickness = "1", grainDegrees = "30"};
    final aluminium = form.stock();
    final aluminiumMechanical = aluminium.mechanical;
    if (aluminiumMechanical == null) throw "missing aluminium properties";
    near(aluminiumMechanical.youngs, 70000, "editor grade supplies mechanical properties");
    final grain = aluminium.grainAngle;
    if (grain == null) throw "missing authored grain";
    near(grain, Math.PI / 6, "editor rolling direction uses root-frame radians");
    near(BendDimensions.allowance(aluminium, 1, 1), 1.4, "blank K field uses selected grade");
    form.kFactor = "0.35";
    near(BendDimensions.allowance(form.stock(), 1, 1), 1.35, "explicit K override keeps material properties");
    final custom:MaterialDef =
      JsonWire.decode<MaterialDef>(JsonWire.encode(MaterialLibrary.require("mild-steel"))).unwrap();
    custom.id = "custom-sheet-lot";
    custom.name = "Custom sheet lot";
    final scene = EditorScene([]);
    defer scene.dispose();
    final encoded = SceneCodec.encode(scene, null, {customMaterials: [custom]});
    final restored = SceneCodec.decodeCustomMaterialsRoot(SceneCodec.parse(encoded));
    check(restored.length == 1, "scene preserves custom material identity");
    // A custom lot carries universal properties only; sheet grades are the catalog's, so its K factor is authored.
    form.materialId = custom.id;
    form.kFactor = "0.35";
    form.thickness = "1.5";
    final restoredMechanical = form.stock(restored).mechanical;
    if (restoredMechanical == null) throw "missing persisted properties";
    near(restoredMechanical.uts, 400, "scene preserves strength");
    near(restoredMechanical.youngs, 205000, "scene preserves mechanical data");
    var rejected = false;
    try {
      SceneCodec.parse('{"format":"materia.scene","version":1,"objects":[]}');
    } catch (_:Exception) rejected = true;
    check(rejected, "old scene format is rejected");
  }
  static function main():Void {
    run();
    println("Sheet material integration tests passed");
  }
}
