import materia.cad.sheetmetal.SheetDiagnosis;
import materia.cad.sheetmetal.SheetMaterialCatalog;
import materia.cad.sheetmetal.SheetMaterialCatalog.SheetMaterialDefaults;
import materia.cam.MachiningMaterialCatalog;
import materia.material.MaterialLibrary;
import materia.toolpath.router.RouterMaterialCatalog;

/** The process-material sidecar catalogs: every entry names a library material and passes its validation. */
class ProcessMaterialCatalogTests {
  static var assertions = 0;

  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }

  static function rejects(action:() -> Void, message:String):Void {
    var rejected = false;
    try {
      action();
    } catch (_:Exception) rejected = true;
    check(rejected, message);
  }

  static function sheetRefusal(defaults:SheetMaterialDefaults, code:String):Void {
    var found = "";
    try {
      SheetMaterialCatalog.validate(defaults);
    } catch (failure:SheetDiagnosis) found = failure.code;
    check(found == code, 'expected $code, got "$found"');
  }

  public static function run():Int {
    assertions = 0;
    sheet();
    machining();
    router();
    return assertions;
  }

  static function sheet():Void {
    check(SheetMaterialCatalog.ids().join(" ") == "mild-steel aluminium-5052-h32", "sheet grades");
    for (id in SheetMaterialCatalog.ids()) {
      check(MaterialLibrary.get(id) != null, 'sheet material $id is in the library');
      final defaults = SheetMaterialCatalog.get(id);
      if (defaults == null) throw 'missing sheet defaults for $id';
      SheetMaterialCatalog.validate(defaults);
      check(defaults.grain, '$id needs a rolling direction');
    }
    check(SheetMaterialCatalog.materials().length == 2, "sheet grade materials");
    check(SheetMaterialCatalog.get("painted") == null, "visual steel is not a sheet grade");
    final changed = SheetMaterialCatalog.get("mild-steel");
    if (changed == null) throw "missing mild steel";
    changed.kFactorTable[1].k = 0;
    final again = SheetMaterialCatalog.get("mild-steel");
    check(again != null && again.kFactorTable[1].k == 0.38, "lookups return copies");
    sheetRefusal({
      kFactorTable: [{ratio: 1, k: 0.4}, {ratio: 1, k: 0.4}],
      defaultRadiusRatio: 1,
      minRadiusRatio: 0.5,
      grain: false
    }, "sheet.invalid-k-table");
    sheetRefusal({kFactorTable: [{ratio: 0, k: 0.6}], defaultRadiusRatio: 1, minRadiusRatio: 0.5, grain: false},
      "sheet.invalid-k-table");
    sheetRefusal({kFactorTable: [], defaultRadiusRatio: 1, minRadiusRatio: 0.5, grain: false}, "sheet.invalid-k-table");
    sheetRefusal({kFactorTable: [{ratio: 0, k: 0.4}], defaultRadiusRatio: 1, minRadiusRatio: 2, grain: false},
      "sheet.invalid-material-radius");
  }

  static function machining():Void {
    check(MachiningMaterialCatalog.ids().length > 0, "machining catalog has entries");
    for (id in MachiningMaterialCatalog.ids()) check(MaterialLibrary.get(id) != null, 'machining material $id exists');
    check(MachiningMaterialCatalog.get("aluminium")?.specificCuttingForce == 800,
      "6061 carries its assumed specific cutting force");
    check(MachiningMaterialCatalog.get("painted") == null, "no machining data is assumed");
    for (force in [-1.0, 0.0, Math.NaN, Math.POSITIVE_INFINITY])
      rejects(() -> MachiningMaterialCatalog.validate({specificCuttingForce: force}), 'cutting force $force');
  }

  static function router():Void {
    check(RouterMaterialCatalog.ids().join(" ") == "plywood-birch mdf acrylic", "router materials");
    for (id in RouterMaterialCatalog.ids()) {
      check(MaterialLibrary.get(id) != null, 'router material $id is in the library');
      final data = RouterMaterialCatalog.get(id);
      if (data == null) throw 'missing router data for $id';
      RouterMaterialCatalog.validate(data);
      check(data.assumed && data.chipLoads.length == 2, '$id has two assumed bands');
    }
    check(RouterMaterialCatalog.get("mild-steel") == null, "no router data is assumed");
    rejects(() -> RouterMaterialCatalog.validate({assumed: true, specificEnergyJPerMm3: 0, chipLoads: []}),
      "router data without energy or bands");
    rejects(() -> RouterMaterialCatalog.validate({
      assumed: true,
      specificEnergyJPerMm3: 0.1,
      chipLoads: [{minDiameterMm: 3, maxDiameterMm: 6, minChipMm: 0.2, nominalChipMm: 0.1, maxChipMm: 0.3}]
    }),
      "unordered chip load");
  }
}
