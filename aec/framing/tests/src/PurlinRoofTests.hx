import materia.arch.Plan;
import materia.building.HousingCost;
import materia.building.HousingCost.HousingPrices;
import materia.building.delivery.HousingTakeoff;
import materia.framing.PurlinRoof;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.document.DocumentVariant;
import std.test.Expect;

final shared = Embed.text("../../examples/housing-z-roof.hxon");
final change = Embed.text("../../examples/housing-t2-z-roof.hxon");

function stack(file:String, ?overrides:Map<String, String>):Result<Null<DocumentVariant>, String> {
  final files:Map<String, String> = overrides?.copy() ?? [];
  if (!files.exists("z-roof.hxon")) files.set("z-roof.hxon", change);
  if (!files.exists("panels.hxon")) files.set("panels.hxon", panels);
  return DocumentVariant.load(file, path -> HouseFiles.read(path, files));
}

function open(file:String, settings:String, roof:String):Result<Plan, String> {
  final stacked = try stack(file, ["housing-z-roof.hxon" => settings, "z-roof.hxon" => roof]);
  return stacked == null
    ? Err("Expected a variant") : FramingPipeline.load(stacked.source, extensions: MepAuthoring.extensions());
}

function house():Result<Plan, String> return open("z-roof.hxon", shared, change);

function rejects(from:String, to:String, reason:String):Void {
  Expect.that(shared.contains(from) || change.contains(from), 'Missing "$from"');
  switch open("z-roof.hxon", shared.replace(from, to), change.replace(from, to)) {
    case Ok(_): Expect.that(false, 'Expected error containing "$reason"');
    case Err(error): Expect.that(error.contains(reason), 'Got "$error", expected "$reason"');
  }
}

@:test function variantSwapsOnlyTheRoofSteel():Void {
  final before = HousingTakeoff.read(HouseFiles.load("housing-t2.hxon")).unwrap();
  final plan = house().unwrap();
  final after = HousingTakeoff.read(plan).unwrap();
  Expect.equal(plan.label, "Casa Pátio T2 · Z purlin roof");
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
  ]) {
    Expect.that(Math.abs(after.get(key) - before.get(key)) < 1e-6, '$key differed');
  }
  Expect.equal(after.get("roof_kg"), 0.0);
  final prices = HousingPrices.parse(HousingPrices.defaults()).unwrap();
  final beforeCost = HousingCost(before, prices);
  final afterCost = HousingCost(after, prices);
  Expect.that(afterCost.get("self_house") < beforeCost.get("self_house"));
  Expect.that(afterCost.get("hired_house") < beforeCost.get("hired_house"));
}

@:test function purlinsRestOnWallsAndBeams():Void {
  final steel = PurlinRoof.resolve(house().unwrap().building)[0];
  Expect.that(Math.abs(steel.bay - 3600) < 1e-6);
  function count(role:String):Int return steel.parts.count(p -> p.role == role);
  // The south eave line stops at both beam ends. The other five lines are whole.
  Expect.equal(count("purlin"), 8);
  Expect.equal(count("girder"), 2);
  // Two posts on each beam and one on each wall. The ridge lines share theirs.
  Expect.equal(count("post"), 6);
  for (p in steel.parts) {
    if (p.role == "girder" || p.role == "post") {
      // Beams stand on the 3000 mm wall head. Posts stand there or on a beam.
      Expect.that(p.origin.z == 3000 || (p.role == "post" && p.origin.z == 3160));
      if (p.role == "post") Expect.that(p.origin.y >= -50 && (p.origin.z == 3000 || p.origin.y + 160 <= 4300));
    }
  }
  // Beam ends stay below the panel, whose underside is one purlin depth above the roof plane.
  final beam = steel.parts.find(p -> p.role == "girder") ?? throw Exception("Missing beam");
  final face = steel.faces[0];
  final c = face.normal.z;
  final panel = face.origin.z + (beam.origin.y - face.origin.y) * face.y.z / c + 150 / c;
  Expect.that(beam.origin.z + 160 < panel);
}

@:test function beamsAndHangersFollowTheWalls():Void {
  final plan = house().unwrap().setLength("a2", "width", 3500).unwrap();
  final steel = PurlinRoof.resolve(plan.building)[0];
  Expect.equal([for (p in steel.parts) if (p.role == "girder") p.origin.x].join(" "), "3500 7100");
  Expect.equal(steel.parts.count(p -> p.role == "carrier" && p.id.endsWith("/1")), 6);
  final clashes =
    [for (c in materia.arch.ServiceReview.clashes(plan).unwrap()) '${c.run}[${c.segment}]:${c.other}'].join("; ");
  Expect.equal(clashes, "");
}

@:test function oneBedroomHouseNeedsOneBeam():Void {
  final plan = HouseFiles.load("housing-t1-z-roof.hxon");
  Expect.equal(plan.label, "Casa Pátio T1 · Z purlin roof");
  final steel = PurlinRoof.resolve(plan.building)[0];
  function count(role:String):Int return steel.parts.count(p -> p.role == role);
  Expect.equal(count("girder"), 1);
  Expect.equal(count("post"), 3);
  Expect.that(Math.abs(steel.bay - 3600) < 1e-6);
  Expect.equal(materia.arch.ServiceReview.clashes(plan).unwrap().length, 0);
}

@:test function purlinsRejectMissingSupport():Void {
  rejects("endOverhang = 100mm", "endOverhang = -700mm", "must end on two steel walls");
  rejects("line = #zb_e1", "line = #zb_n1", "#zb_n1 is not a steel wall across the ridge");
  rejects("end = #zb_n1", "end = #zb_e2", "#zb_e2 is not a steel wall along the ridge");
  rejects("walls = [#zb_e2, #zb_e4]", "walls = [#zb_e2]", "mm bay exceeds Z150-2.0");
  rejects("walls = [#zb_e2, #zb_e4]", "walls = [#zb_e2, #zb_n1]", "not a steel wall across the ridge");
  rejects("thickness = 150mm", "thickness = 300mm", "purlin depth");
  rejects('cassettePattern = ""', 'cassettePattern = "WARREN"', "no cassettePattern");
  rejects('profile = "IPE160"', 'profile = "IPE999"', "Unknown roof section");
}

/** The shop builds the terrace wall as two panels, and the west bedroom wall as two. */
final panels =
  'variant "Workshop panels" {
  base = "housing-t2.hxon"
  add "w_south" { panelBreak "Terrace panel" #ee1 { along = 6300mm } }
  add "g_b1_w" { panelBreak "Bedroom panel" #ee2 { along = 2400mm } }
}
';

@:test function roofAndWorkshopPanelsCombine():Void {
  final both = stack("both.hxon", ["both.hxon"
    => 'variant "Shop-built, Z roof" {
    base = "housing-t2.hxon"
    overlays = ["z-roof.hxon", "panels.hxon"]
  }'])
    .unwrap() ?? throw Exception("Expected a variant");
  Expect.equal(both.summary(),
    "Casa Pátio T2 + Shared Z roof settings + Z purlin roof + Workshop panels + Shop-built, Z roof");
  final plan = FramingPipeline.load(both.source, extensions: MepAuthoring.extensions()).unwrap();
  final document = plan.binding.document;
  Expect.equal(PurlinRoof.resolve(plan.building).length, 1);
  for (wall => part in ["w_south" => "ee1", "g_b1_w" => "ee2"])
    Expect.that(document.byId(wall)?.children?.exists(child -> child.id == part) == true);
  // The panels change neither the roof steel nor the service routes.
  final roofOnly = house().unwrap();
  Expect.equal(materia.arch.ServiceLayout.csv(plan), materia.arch.ServiceLayout.csv(roofOnly));
  Expect.equal(PurlinRoof.resolve(plan.building)[0].parts.length,
    PurlinRoof.resolve(roofOnly.building)[0].parts.length);
  // One option can also build on the other.
  final chained = stack("chain.hxon", ["chain.hxon" => panels.replace("housing-t2.hxon", "z-roof.hxon")]).unwrap();
  Expect.equal(materia.arch.ServiceLayout.csv(FramingPipeline.load(chained?.source ?? "",
    extensions: MepAuthoring.extensions()).unwrap()),
    materia.arch.ServiceLayout.csv(plan));
}

@:test function roofOptionsMustAgree():Void {
  final files = [
    "both.hxon" => 'variant "Both" { base = "housing-t2.hxon" overlays = ["z-roof.hxon", "thin.hxon"] }',
    "thin.hxon" => 'variant "Thin roof" { base = "housing-t2.hxon" set "f9" { thickness = 200mm } }'
  ];
  switch stack("both.hxon", files) {
    case Ok(_): Expect.that(false);
    case Err(reason):
      for (part in ["z-roof.hxon", "thin.hxon", "f9", "thickness"]) Expect.that(reason.contains(part));
  }
  // The combining variant decides.
  files.set("both.hxon", (files.get("both.hxon") ?? "").replace(" }", ' set "f9" { thickness = 150mm } }'));
  Expect.that(FramingPipeline.load(stack("both.hxon", files).unwrap()?.source ?? "",
    extensions: MepAuthoring.extensions()).isOk());
}

@:test function serviceClashesAreScreened():Void
  Expect.equal(materia.arch.ServiceReview.clashes(house().unwrap()).unwrap().length, 0);
