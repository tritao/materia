import deliverykit.HousingCost;
import deliverykit.HousingCost.HousingPrices;
import deliverykit.HousingMeasures;
import archkit.Plan;
import framingkit.PurlinRoof;
import projectkit.authoring.DocumentVariant;
import std.test.Expect;
import framingkit.authoring.FramingPipeline;

final base = Embed.text("../../examples/housing-t2-m3.hxon");
/** What the houses share, then what the T2 adds. */
final shared = Embed.text("../../examples/housing-z-roof.hxon");
final change = Embed.text("../../examples/housing-t2-m3-z-roof.hxon");

function open(file:String, settings:String, roof:String):Result<Plan, String> {
  final stacked = try stack(file, ["housing-z-roof.hxon" => settings, "z-roof.hxon" => roof]);
  return stacked == null ? Err("Expected a variant") : FramingPipeline.load(stacked.source);
}

function house():Result<Plan, String> return open("z-roof.hxon", shared, change);

function rejects(from:String, to:String, reason:String):Void {
  Expect.that(shared.contains(from) || change.contains(from));
  switch open("z-roof.hxon", shared.replace(from, to), change.replace(from, to)) {
    case Ok(_): Expect.that(false);
    case Err(error): Expect.that(error.contains(reason));
  }
}

@:test function variantSwapsOnlyTheRoofSteel():Void {
  final before = HousingMeasures.read(FramingPipeline.load(base).unwrap()).unwrap();
  final plan = house().unwrap(), after = HousingMeasures.read(plan).unwrap();
  Expect.equal(plan.label, "Casa Pátio T2 M3 coordinated services · Z purlin roof");
  for (key in [
    "wall_kg",
    "roof_m2",
    "panel_order_m2",
    "ridge_m",
    "rake_m",
    "gutter_m",
    "ceiling_m2",
    "waste_m",
    "electrical_terminals"
  ])
    Expect.that(Math.abs(after.get(key) - before.get(key)) < 1e-6);
  Expect.equal(after.get("roof_kg"), 0.0);
  final prices = HousingPrices.parse(HousingPrices.defaults()).unwrap();
  Expect.equal(new HousingCost(before, prices).get("self_house"), 133012.16);
  Expect.equal(new HousingCost(after, prices).get("self_house"), 130881.86);
  Expect.equal(new HousingCost(after, prices).get("hired_house"), 130254.15);
}

@:test function purlinsRestOnWallsAndBeams():Void {
  final steel = PurlinRoof.resolve(house().unwrap().building)[0];
  Expect.that(Math.abs(steel.bay - 3600) < 1e-6);
  function count(role:String):Int return steel.parts.filter(p -> p.role == role).length;
  // The south eave line stops at both beam ends. The other five lines are whole.
  Expect.equal(count("purlin"), 8);
  Expect.equal(count("girder"), 2);
  // Two posts on each beam and one on each wall. The ridge lines share theirs.
  Expect.equal(count("post"), 6);
  for (p in steel.parts) if (p.role == "girder" || p.role == "post") {
    // Beams stand on the 3000 mm wall head. Posts stand there or on a beam.
    Expect.that(p.origin.z == 3000 || (p.role == "post" && p.origin.z == 3160));
    if (p.role == "post") Expect.that(p.origin.y >= -50 && (p.origin.z == 3000 || p.origin.y + 160 <= 4300));
  }
  // Beam ends stay below the panel, whose underside is one purlin depth above the roof plane.
  final beam = steel.parts.find(p -> p.role == "girder") ?? throw new Exception("Missing beam");
  final face = steel.faces[0], c = face.normal.z;
  final panel = face.origin.z + (beam.origin.y - face.origin.y) * face.y.z / c + 150 / c;
  Expect.that(beam.origin.z + 160 < panel);
}

@:test function beamsAndHangersFollowTheWalls():Void {
  final plan = house().unwrap().setLength("a2", "width", 3300).unwrap();
  final steel = PurlinRoof.resolve(plan.building)[0];
  Expect.equal([for (p in steel.parts) if (p.role == "girder") p.origin.x].join(" "), "3300 6900");
  Expect.equal([for (p in steel.parts) if (p.role == "carrier" && p.id.endsWith("/1")) p.origin.x].join(" "),
    "1100 2200 4500 5700 8100 9300");
  Expect.equal(archkit.ServiceReview.clashes(plan).unwrap().length, 0);
}

@:test function oneBedroomHouseNeedsOneBeam():Void {
  final plan = open("housing-t1-z-roof.hxon", shared, change).unwrap();
  Expect.equal(plan.label, "Casa Pátio T1 · Z purlin roof");
  final steel = PurlinRoof.resolve(plan.building)[0];
  function count(role:String):Int return steel.parts.filter(p -> p.role == role).length;
  Expect.equal(count("girder"), 1);
  Expect.equal(count("post"), 3);
  Expect.that(Math.abs(steel.bay - 3600) < 1e-6);
  Expect.equal(archkit.ServiceReview.clashes(plan).unwrap().length, 0);
}

@:test function purlinsRejectMissingSupport():Void {
  rejects("endOverhang = 100mm", "endOverhang = -700mm", "must end on two steel walls");
  rejects('line = "b13"', 'line = "b10"', "#b10 is not a steel wall across the ridge");
  rejects('end = "b10"', 'end = "b14"', "#b14 is not a steel wall along the ridge");
  rejects('walls = ["b14", "b16"]', 'walls = ["b14"]', "mm bay exceeds Z150-2.0");
  rejects('walls = ["b14", "b16"]', 'walls = ["b14", "b10"]', "not a steel wall across the ridge");
  rejects("thickness = 150mm", "thickness = 300mm", "purlin depth");
  rejects('cassettePattern = ""', 'cassettePattern = "WARREN"', "no cassettePattern");
  rejects('profile = "IPE160"', 'profile = "IPE999"', "Unknown roof section");
}

/** The shop builds the terrace wall as two panels, and the west bedroom wall as two. */
final panels =
  'variant "Workshop panels" {
  base = "housing-t2-m3.hxon"
  add "b1" { panelBreak "Terrace panel" #ee1 { along = 6300mm } }
  add "b4" { panelBreak "Bedroom panel" #ee2 { along = 2400mm } }
}
';

function stack(file:String, files:Map<String, String>):Result<Null<DocumentVariant>, String> {
  files.set("housing-t2-m3.hxon", base);
  if (!files.exists("housing-z-roof.hxon")) files.set("housing-z-roof.hxon", shared);
  if (!files.exists("z-roof.hxon")) files.set("z-roof.hxon", change);
  files.set("housing-t1.hxon", Embed.text("../../examples/housing-t1.hxon"));
  files.set("housing-t1-z-roof.hxon", Embed.text("../../examples/housing-t1-z-roof.hxon"));
  files.set("panels.hxon", panels);
  return DocumentVariant.load(file, path -> {
    final text = files.get(path);
    return text == null ? Err('Missing $path') : Ok(text);
  });
}

@:test function roofAndWorkshopPanelsCombine():Void {
  final both = stack("both.hxon", ["both.hxon"
    => 'variant "Shop-built, Z roof" {
    base = "housing-t2-m3.hxon"
    overlays = ["z-roof.hxon", "panels.hxon"]
  }'])
    .unwrap() ?? throw new Exception("Expected a variant");
  Expect.equal(both.summary(),
    "Casa Pátio T2 M3 coordinated services + Shared Z roof settings + Z purlin roof + Workshop panels + Shop-built, Z roof");
  final plan = FramingPipeline.load(both.source).unwrap(), document = plan.binding.document;
  Expect.equal(PurlinRoof.resolve(plan.building).length, 1);
  for (wall => part in ["b1" => "ee1", "b4" => "ee2"])
    Expect.that(document.byId(wall)?.children?.exists(child -> child.id == part) == true);
  // The panels change neither the roof steel nor the service routes that the roof moved.
  final roofOnly = house().unwrap();
  Expect.equal(archkit.ServiceLayout.csv(plan), archkit.ServiceLayout.csv(roofOnly));
  Expect.equal(PurlinRoof.resolve(plan.building)[0].parts.length,
    PurlinRoof.resolve(roofOnly.building)[0].parts.length);
  // One option can also build on the other.
  final chained = stack("chain.hxon", ["chain.hxon" => panels.replace("housing-t2-m3.hxon", "z-roof.hxon")]).unwrap();
  Expect.equal(archkit.ServiceLayout.csv(FramingPipeline.load(chained?.source ?? "").unwrap()),
    archkit.ServiceLayout.csv(plan));
}

@:test function roofOptionsMustAgree():Void {
  final files = [
    "both.hxon" => 'variant "Both" { base = "housing-t2-m3.hxon" overlays = ["z-roof.hxon", "thin.hxon"] }',
    "thin.hxon" => 'variant "Thin roof" { base = "housing-t2-m3.hxon" set "f9" { thickness = 200mm } }'
  ];
  switch stack("both.hxon", files) {
    case Ok(_): Expect.that(false);
    case Err(reason):
      for (part in ["z-roof.hxon", "thin.hxon", "f9", "thickness"]) Expect.that(reason.contains(part));
  }
  // The combining variant decides.
  files.set("both.hxon", (files.get("both.hxon") ?? "").replace(" }", ' set "f9" { thickness = 150mm } }'));
  Expect.that(FramingPipeline.load(stack("both.hxon", files).unwrap()?.source ?? "").isOk());
}

@:test function serviceClashesAreScreened():Void
  Expect.equal(archkit.ServiceReview.clashes(house().unwrap()).unwrap().length, 0);
