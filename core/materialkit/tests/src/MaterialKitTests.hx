import materialkit.MaterialLibrary;
import materialkit.MaterialProperties;
import std.test.Expect;

@:test function catalogIdentity():Void {
  final ids = new Map<String, Bool>();
  for (item in MaterialLibrary.all()) {
    Expect.that(item.id.length > 0 && !ids.exists(item.id));
    ids.set(item.id, true);
    Expect.that(Math.isFinite(item.physical.density) && item.physical.density > 0);
    MaterialLibrary.validateSheetProperties(item);
  }
  final sheet = MaterialLibrary.require("mild-steel");
  Expect.that(sheet.sheet != null && sheet.mechanical != null);
  Expect.that(MaterialLibrary.require("plywood-birch").routerCutting != null);
}

@:test function localRecord():Void {
  final item = MaterialProperties.basic("f1", "Oak", 0x017aff, 650.5).unwrap();
  MaterialLibrary.validateCustom([item]);
  Expect.equal(MaterialProperties.rgb(item), 0x017aff);
  Expect.equal(MaterialProperties.massKg(item, 500000000.0), 325.25);
  Expect.that(item.sheet == null && item.mechanical == null && item.routerCutting == null);
  Expect.that(MaterialProperties.basic("f1", "Oak", 0x1000000, 650).isErr());
  Expect.that(MaterialProperties.basic("f1", "Oak", 0, Math.NaN).isErr());
}
