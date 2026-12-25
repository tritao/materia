import archkit.HousingCost;
import archkit.HousingCost.HousingPrices;
import archkit.HousingMeasures;
import archkit.HousingSupplies;
import archkit.Plan;
import std.test.Expect;
import std.time.DateTime;
import supplykit.SupplyCatalog;
import supplykit.SupplyPlan;

function supplies(from:String = "", to:String = ""):SupplyCatalog {
  final main = Embed.text("../../../../core/supplykit/examples/supplies.hxon");
  Expect.that(main.contains(from), from);
  return SupplyCatalog.load(from == "" ? main : main.replace(from, to), path -> switch path {
    case "suppliers.hxon": Ok(Embed.text("../../../../core/supplykit/examples/suppliers.hxon"));
    case "materials.hxon": Ok(Embed.text("../../../../core/supplykit/examples/materials.hxon"));
    default: Err('No file $path');
  }).unwrap();
}

function house(source:String):HousingSupplies {
  final plan = Plan.load(source).unwrap();
  final cost = new HousingCost(HousingMeasures.read(plan).unwrap(),
    HousingPrices.parse(HousingPrices.defaults()).unwrap());
  return HousingSupplies.read(plan, cost).unwrap();
}

function near(actual:Float, expected:Float):Void Expect.that((actual - expected).abs() < 0.0001,
  '$actual, not $expected');

@:test function houseCountsWhatItNeedsToBuy():Void {
  final source = Embed.text("../../examples/housing-t2-m3.hxon"), m3 = house(source);
  final expected = [
    "window_tilt_and_turn_1200x1200" => 5,
    "window_tilt_and_turn_600x600" => 1,
    "door_single_1000x2100" => 1,
    "door_sliding_1800x2100" => 1,
    "internal_door_single_900x2100" => 4,
    "fixture_shower" => 1,
    "fixture_water_heater" => 1,
    "device_socket" => 15,
    "device_switch" => 7,
    "device_appliance" => 13,
    "device_outlet" => 7,
    "device_cabinet" => 1,
    "light_inside" => 8,
    "light_outside" => 2,
    "wall_boxes" => 42,
    "circuit_light" => 2,
    "circuit_socket" => 4,
    "circuit_appliance" => 10,
    "water_outlets" => 9,
    "water_tees" => 6,
    "extract_runs" => 3,
    "room_bedroom" => 2,
    "room_bath" => 1
  ];
  for (key => count in expected) Expect.that(m3.find(key) == count, '$key is ${m3.find(key)}, not $count');

  // A size the house does not have is none. A name no house has is a mistake.
  Expect.that(m3.find("window_fixed_900x600") == 0);
  Expect.that(m3.find("window_1200") == null && m3.find("fixture_shwr") == null);

  // Fixtures count by role, so another one needs no special ID.
  final bench = 'furniture "Desk" #f131 {';
  Expect.that(source.contains(bench));
  Expect.that(house(source.replace(bench, bench + ' role = "shower"')).find("fixture_shower") == 2);
}

@:test function offersCompareWithTheAllowances():Void {
  final today = DateTime.parseIso("2026-12-24").unwrap();
  final m3 = house(Embed.text("../../examples/housing-t2-m3.hxon"));
  final plan = SupplyPlan.read(supplies(), m3, today).unwrap();
  final rows = m3.allowances(plan).unwrap();

  // The allowance still matches the cost catalogue and splits without a remainder.
  final lining = rows[0];
  near(lining.allowance, 7456.05);
  near(lining.labour + lining.materials(), lining.allowance);
  near(lining.contracted, lining.materials() * 1.06 / 1.23);
  Expect.that(!lining.local.old && lining.local.missing.length == 0);
  Expect.equal(lining.imported.missing.length, 2);

  final openings = rows[1];
  near(openings.materials(), 7.56 * 400);
  near(openings.local.total, 1328.4);
  near(openings.imported.total, 1082.4);
  Expect.that(plan.uncovered.contains("1 × window_tilt_and_turn_600x600"));

  function fails(from:String, to:String):Void
    Expect.that(m3.allowances(SupplyPlan.read(supplies(from, to), m3, today).unwrap()).isErr(), to);
  fails('cost = "PT22"', 'cost = "PT99"');
  fails("labour = 100", "labour = 501");
}
