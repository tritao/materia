import materia.building.HousingCost;
import materia.building.HousingCost.HousingPrices;
import materia.building.HousingSupplies;
import materia.building.delivery.HousingTakeoff;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import materia.supply.SupplyCatalog;
import materia.supply.SupplyPlan;
import std.test.Expect;
import std.time.DateTime;

function supplies(from:String = "", to:String = ""):SupplyCatalog {
  final main = Embed.text("../../../../core/supply/examples/supplies.hxon");
  Expect.that(main.contains(from), from);
  return SupplyCatalog.load(from == "" ? main : main.replace(from, to), path -> switch path {
    case "suppliers.hxon": Ok(Embed.text("../../../../core/supply/examples/suppliers.hxon"));
    case "materials.hxon": Ok(Embed.text("../../../../core/supply/examples/materials.hxon"));
    default: Err('No file $path');
  }).unwrap();
}

function house(source:String):HousingSupplies {
  final plan = FramingPipeline.load(source, extensions: MepAuthoring.extensions()).unwrap();
  final cost = HousingCost(HousingTakeoff.read(plan).unwrap(),
    HousingPrices.parse(HousingPrices.defaults()).unwrap());
  return HousingSupplies.read(plan, cost).unwrap();
}

function near(actual:Float, expected:Float):Void Expect.that((actual - expected).abs() < 0.0001,
  '$actual, not $expected');

@:test function houseCountsWhatItNeedsToBuy():Void {
  final source = HouseFiles.source("housing-t2.hxon");
  final t2 = house(source);
  final expected = [
    "window_tilt_and_turn_1200x1200" => 3,
    "window_tilt_and_turn_1200x1400" => 2,
    "wall_height_mm" => 3000,
    "window_tilt_and_turn_600x600" => 1,
    "door_single_1000x2100" => 1,
    "door_sliding_1800x2100" => 1,
    "internal_door_single_900x2100" => 4,
    "fixture_shower" => 1,
    "fixture_water_heater" => 1,
    "device_cabinet" => 1,
    "device_outdoor_unit" => 1,
    "room_bedroom" => 2,
    "room_bath" => 1
  ];
  for (key => count in expected) Expect.that(t2.find(key) == count, '$key is ${t2.find(key)}, not $count');

  // Pipes and conduit by diameter add up to the lengths in the budget.
  function sum(prefix:String, sizes:Array<String>):Float {
    var total = 0.0;
    for (size in sizes) total += t2.find('${prefix}_${size}_m') ?? Math.NaN;
    return total;
  }
  near(sum("run_water", ["16", "20", "25"]), t2.find("water_m") ?? 0);
  near(sum("run_waste", ["40", "50", "110"]), t2.find("waste_m") ?? 0);
  near(sum("run_electrical", ["20", "25", "32"]), t2.find("electrical_m") ?? 0);

  // A size the house does not have is none. A name no house has is a mistake.
  Expect.that(t2.find("window_fixed_900x600") == 0 && t2.find("run_waste_75_m") == 0);
  Expect.that(t2.find("window_1200") == null && t2.find("fixture_shwr") == null);

  // Fixtures count by role, so another one needs no special ID.
  final wardrobe = 'furniture "Wardrobe 1" #f_w1 {';
  Expect.that(source.contains(wardrobe));
  Expect.that(house(source.replace(wardrobe, wardrobe + '\n        role = "shower"')).find("fixture_shower") == 2);
}

@:test function offersCompareWithTheAllowances():Void {
  final today = DateTime.parseIso("2026-12-24").unwrap();
  final t2 = house(HouseFiles.source("housing-t2.hxon"));
  final plan = SupplyPlan.read(supplies(), t2, today).unwrap();
  final rows = t2.allowances(plan).unwrap();

  // The allowance still matches the cost catalogue and splits without a remainder.
  final lining = rows[0];
  near(lining.allowance, 7439.46);
  near(lining.labour + lining.materials(), lining.allowance);
  near(lining.contracted, lining.materials() * 1.06 / 1.23);
  Expect.that(!lining.local.old && lining.local.missing.length == 0);
  Expect.equal(lining.imported.missing.length, 2);

  final openings = rows[1];
  near(openings.materials(), 8.04 * 400);
  near(openings.local.total, 836.4);
  near(openings.imported.total, 1082.4);
  // The offers only cover one window size.
  Expect.that(plan.uncovered.contains("1 × window_tilt_and_turn_600x600"));
  Expect.that(plan.uncovered.contains("2 × window_tilt_and_turn_1200x1400"));

  function fails(from:String, to:String):Void
    Expect.that(t2.allowances(SupplyPlan.read(supplies(from, to), t2, today).unwrap()).isErr(), to);
  fails('cost = "PT22"', 'cost = "PT99"');
  fails("labour = 100", "labour = 501");
}
