import materia.material.MaterialLibrary;
import materia.material.MaterialProperties;
import std.test.Expect;

@:test function catalogIdentity():Void {
  final ids = Map<String, Bool>();
  for (item in MaterialLibrary.all()) {
    Expect.that(item.id != "" && !ids.exists(item.id));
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

@:test function resolvesAliasesSpecsAndCase():Void {
  final expected:Array<{query:String, id:String, density:Float}> = [
    {query: "aluminium-6061", id: "aluminium", density: 2700},
    {query: "Aluminum-6061", id: "aluminium", density: 2700},
    {query: " 6061-T6 ", id: "aluminium", density: 2700},
    {query: "aluminum-7075", id: "aluminium-7075", density: 2810},
    {query: "steel-1018", id: "steel-1018", density: 7870},
    {query: "STEEL C45", id: "steel-c45", density: 7850},
    {query: "steel 8.8", id: "steel-8-8", density: 7850},
    {query: "steel.mild", id: "mild-steel", density: 7850},
    {query: "stainless-304", id: "stainless-304", density: 8000},
    {query: "316L", id: "stainless-316", density: 8000},
    {query: "brass-c360", id: "brass", density: 8500},
    {query: "copper-c110", id: "copper", density: 8960},
    {query: "Ti-6Al-4V", id: "titanium-6al4v", density: 4430},
    {query: "delrin", id: "delrin-pom", density: 1410},
    {query: "pla", id: "pla", density: 1240},
    {query: "PETG", id: "petg", density: 1270},
    {query: "carbon_fiber", id: "carbon-fiber", density: 1600},
    {query: "cast-iron-gg25", id: "cast-iron", density: 7200}
  ];
  for (row in expected) {
    Expect.equal(MaterialLibrary.resolve(row.query)?.id ?? "none", row.id);
    Expect.equal(MaterialLibrary.densityKgPerM3(row.query), row.density);
  }
  // Every library entry is reachable by its own ID, so no alias shadows one.
  for (item in MaterialLibrary.all()) Expect.equal(MaterialLibrary.resolve(item.id)?.id ?? "none", item.id);
  Expect.that(MaterialLibrary.resolve("unobtainium") == null && MaterialLibrary.resolve("  ") == null);
  Expect.equal(MaterialLibrary.densityKgPerM3(null), 1000.0);
  Expect.equal(MaterialLibrary.densityKgPerM3("unobtainium", 2700.0), 2700.0);
}
