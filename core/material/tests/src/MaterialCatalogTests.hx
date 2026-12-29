import materia.material.MaterialCatalogOverlay;
import materia.material.MaterialDef;
import materia.material.MaterialLibrary;
import std.schema.Schema;
import std.test.Expect;
import std.wire.JsonWire;

/** One material of an overlay: complete, with `density` and `more` fields as given. */
function overlay(id:String, density:String, more:String = ""):String
  return 'materials {
  material "$id" {
    name = "Supplier lot"
    spec = "lot 42"
    density = $density
    baseColor = [0.5, 0.6, 0.7]
    metallic = 1
    roughness = 0.4
    $more
  }
}';

function refused(source:String, message:String):Void {
  switch MaterialLibrary.parseOverlay(source) {
    case Ok(_): Expect.that(false, 'Accepted an overlay that should fail with "$message"');
    case Err(error): Expect.that(error.contains(message), '"$error" does not mention "$message"');
  }
}

/** The records the library returned before the catalog moved to HXON, one a line. */
@:test function builtInsAreExact():Void {
  final golden = Embed.text("../golden/builtin-materials.jsonl").trim().split("\n");
  final items = MaterialLibrary.all();
  Expect.equal(items.length, golden.length);
  for (i in 0...golden.length) {
    final expected = JsonWire.decode<MaterialDef>(golden[i]).unwrap();
    Expect.equal(JsonWire.encode(items[i]), JsonWire.encode(expected));
    Expect.equal(JsonWire.encode(MaterialLibrary.require(expected.id)), JsonWire.encode(expected));
    Expect.equal(MaterialLibrary.densityKgPerM3(expected.id), expected.physical.density);
  }
}

@:test function everyAliasResolves():Void {
  final aliases = [
    "aluminium" => "aluminium-6061 aluminium-6061-t6 6061 6061-t6",
    "aluminium-6063" => "aluminium-6063-t5 aluminium-6063-t6 6063 6063-t5 6063-t6",
    "aluminium-7075" => "aluminium-7075-t6 7075 7075-t6",
    "aluminium-a356" => "cast-aluminium-a356 a356",
    "steel-1018" => "1018 aisi-1018",
    "steel-a36" => "a36 astm-a36",
    "steel-s355" => "s355 s355jr s355j2",
    "steel-4130" => "4130 aisi-4130",
    "steel-4140" => "4140 aisi-4140 42crmo4 steel-42crmo4",
    "bearing-steel" => "52100 steel-52100",
    "mild-steel" => "steel-mild steel-sheet steel-galvanized",
    "stainless-304" => "304 aisi-304 steel-304 stainless stainless-steel",
    "stainless-316" => "316 316l aisi-316 steel-316 stainless-316l",
    "cast-iron" => "gg25 cast-iron-gg25",
    "brass" => "c360 brass-c360",
    "copper" => "c110 copper-c110",
    "titanium-6al4v" => "titanium ti-6al-4v ti6al4v titanium-grade-5",
    "delrin-pom" => "delrin pom acetal",
    "carbon-fiber" => "carbon-fibre cfrp",
    "mineral-cast" => "epoxy-granite",
    "abs-black" => "abs abs-esd-black",
    "eps" => "eps-foam eps-foam-20",
    "polycarbonate" => "polycarbonate-clear",
    "nitrile-rubber" => "nbr nbr-rubber",
    "pa12-nylon" => "nylon pa12"
  ];
  for (id => names in aliases) {
    for (name in names.split(" ")) Expect.equal(MaterialLibrary.resolve(name)?.id ?? 'none for $name', id);
  }
}

@:test function changingADefinitionLeavesTheLibraryAlone():Void {
  final item = MaterialLibrary.require("mild-steel");
  item.visual.baseColor[0] = 0;
  item.physical.density = 1;
  final sheet = item.sheet;
  if (sheet != null) sheet.kFactorTable[1].k = 0;
  final again = MaterialLibrary.require("mild-steel");
  Expect.equal(again.visual.baseColor[0], 0.77);
  Expect.equal(again.physical.density, 7850.0);
  final rows = again.sheet?.kFactorTable ?? [];
  Expect.equal(rows[1].k, 0.38);
}

@:test function schemaMatchesTheCheckedInContract():Void
  Expect.equal(Schema.exportHxon(MaterialCatalogOverlay.schema().unwrap()), Embed.text("../../material.schema.hxon"));

@:test function theBuiltInCatalogIsAValidOverlay():Void {
  // Aliases are the one thing only the built-in catalog may have.
  final source = [
    for (line in Embed.text("../../materials.hxon").split("\n")) if (!line.trim().startsWith("aliases =")) line
  ].join("\n");
  final read = MaterialLibrary.parseOverlay(source).unwrap();
  final built = MaterialLibrary.all();
  Expect.equal(read.length, built.length);
  for (i in 0...built.length) Expect.equal(JsonWire.encode(read[i]), JsonWire.encode(built[i]));
}

@:test function overlaysAddAndReplaceMaterials():Void {
  final custom = MaterialLibrary.parseOverlay(overlay("al-5052-h32", "2.68g/cm3",
    "mechanical = {uts = 228MPa, yield = 193MPa, youngs = 70GPa}")).unwrap();
  Expect.equal(custom.length, 1);
  Expect.that(Math.abs(custom[0].physical.density - 2680) < 1e-9);
  Expect.equal(custom[0].mechanical?.youngs ?? 0.0, 70000.0);
  Expect.that(custom[0].sheet == null && custom[0].physical.conductive == null);
  MaterialLibrary.validateCustom(custom);

  final lot = MaterialLibrary.parseOverlay(overlay("aluminium", "2712kg/m3")).unwrap();
  final base = MaterialLibrary.all();
  final merged = MaterialLibrary.merge(MaterialLibrary.merge(base, custom), lot);
  Expect.equal(merged.length, base.length + 1);
  Expect.equal(merged[base.length].id, "al-5052-h32");
  final place = base.findIndex(item -> item.id == "aluminium");
  Expect.equal(merged[place].id, "aluminium");
  Expect.equal(merged[place].physical.density, 2712.0);
  Expect.equal(MaterialLibrary.requireIn("aluminium", merged).physical.density, 2712.0);
  // Neither the inputs nor the library change.
  Expect.equal(base[place].physical.density, 2700.0);
  Expect.equal(MaterialLibrary.densityKgPerM3("aluminium"), 2700.0);
}

@:test function invalidOverlaysAreErrors():Void {
  refused("materials {", "Unclosed");
  refused("parts {}", "Expected one materials root");
  refused("materials { material \"x\" { name = \"X\" } }", "Missing");
  refused(overlay("x", "2700"), "Expected quantity:density");
  refused(overlay("x", "2700kg"), "Expected quantity:density");
  refused(overlay("x", "2700kg/m2"), "m2");
  refused(overlay("x", "0kg/m3"), "Material \"x\"");
  refused(overlay("x", "-5kg/m3"), "density");
  refused(overlay(" ", "2700kg/m3"), "Invalid custom material");
  refused(overlay("x", "2700kg/m3", "colour = 1"), "colour");
  refused(overlay("x", "2700kg/m3", "alpha = 2"), "alpha");
  refused(overlay("x", "2700kg/m3", "friction = 0"), "friction");
  refused(overlay("x", "2700kg/m3", "emissive = [1, 1]"), "emissive");
  refused(overlay("x", "2700kg/m3", "aliases = [\"y\"]"), "aliases");
  refused(overlay("x", "2700kg/m3", "machining = {specificCuttingForce = 800MPa, speed = 1}"), "speed");
  refused(overlay("x", "2700kg/m3",
    "sheet = {kFactorTable = [{ratio = 0, k = 0.3}], defaultRadiusRatio = 1, minRadiusRatio = 2, grain = true}"),
    "Radius ratios");
  final one = overlay("x", "2700kg/m3").split("\n");
  final block = one.slice(1, one.length - 1).join("\n");
  refused('materials {\n$block\n$block\n}', "Duplicate material \"x\"");
}
