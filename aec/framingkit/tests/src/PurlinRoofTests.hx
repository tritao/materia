import archkit.HousingCost;
import archkit.HousingCost.HousingPrices;
import archkit.HousingMeasures;
import archkit.Plan;
import framingkit.PurlinRoof;
import projectkit.authoring.DocumentVariant;
import std.test.Expect;

final base = Embed.text("../../examples/housing-t2-m3.hxon");
final change = Embed.text("../../examples/housing-t2-m3-z-roof.hxon");

function house(variant:String):Result<Plan, String> return Plan.load(DocumentVariant.compose(variant, base).unwrap());

function rejects(from:String, to:String, reason:String):Void {
  Expect.that(change.contains(from));
  switch house(change.replace(from, to)) {
    case Ok(_): Expect.that(false);
    case Err(error): Expect.that(error.contains(reason));
  }
}

@:test function variantSwapsOnlyTheRoofSteel():Void {
  final before = HousingMeasures.read(Plan.load(base).unwrap()).unwrap();
  final plan = house(change).unwrap(), after = HousingMeasures.read(plan).unwrap();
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
  Expect.equal(new HousingCost(before, prices).get("self_house"), 128723.08);
  Expect.equal(new HousingCost(after, prices).get("self_house"), 126593.98);
  Expect.equal(new HousingCost(after, prices).get("hired_house"), 125941.34);
}

@:test function purlinsRestOnWallsAndBeams():Void {
  final steel = PurlinRoof.resolve(house(change).unwrap().building)[0];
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

@:test function purlinsRejectMissingSupport():Void {
  rejects("end = 4300mm", "end = 3500mm", "must end on two steel walls");
  rejects('walls = ["b14", "b16"]', 'walls = ["b14"]', "mm bay exceeds Z150-2.0");
  rejects('walls = ["b14", "b16"]', 'walls = ["b14", "b10"]', "not a steel wall across the ridge");
  rejects("thickness = 150mm", "thickness = 300mm", "purlin depth");
  rejects('cassettePattern = ""', 'cassettePattern = "WARREN"', "no cassettePattern");
  rejects('profile = "IPE160"', 'profile = "IPE999"', "Unknown roof section");
}
