package materia.building;

import materia.arch.BoardSchedule;
import materia.arch.FramingExtension;
import materia.arch.Plan;
import materia.arch.ServiceLayout;
import materia.bim.core.Opening;
import std.collections.ReadonlyArray;
import std.regex.Regex;
import materia.supply.SupplyBudget;
import materia.supply.SupplyBudget.AllowanceComparison;
import materia.supply.SupplyBudget.AllowanceTarget;
import materia.supply.SupplyPlan;
import materia.supply.SupplyPlan.SupplyMeasures;

/** What a house needs to buy: its cost measures, and counts of openings, fixtures, devices and rooms from the model. */
class HousingSupplies implements SupplyMeasures {
  static final counts:ReadonlyArray<String> = [
    "wall_base_m",
    "wall_height_mm",
    "fixture_sink",
    "fixture_hob",
    "fixture_dishwasher",
    "fixture_fridge",
    "fixture_shower",
    "fixture_wc",
    "fixture_basin",
    "fixture_washer",
    "fixture_water_heater",
    "device_board",
    "device_socket",
    "device_switch",
    "device_appliance",
    "device_cabinet",
    "device_outlet",
    "device_outdoor_unit",
    "device_spare",
    "light_inside",
    "light_outside",
    "wall_boxes",
    "residual_switches",
    "water_outlets",
    "water_tees",
    "extract_runs",
    "room_living",
    "room_bedroom",
    "room_bath"
  ];
  static final purchases:ReadonlyArray<String> = [
    "window_",
    "door_",
    "internal_door_",
    "fixture_",
    "device_",
    "light_",
    "run_",
    "cable_",
    "breaker_",
    "rcbo_",
    "residual_"
  ];
  /** Measures with a size in their name, so that a size this design lacks counts as none. */
  static final sizedPattern =
    "^((window_(fixed|sliding|casement|tilt_and_turn)|(internal_)?door_(single|double|sliding))_[0-9]+x[0-9]+"
    + "|run_(water|waste|rain|extract|refrigerant|condensate|electrical|telecom)_[0-9]+_m|cable_[0-9]+(_[0-9]+)?_m|(breaker|rcbo)_[0-9]+a)$";

  final values:Map<String, Float> = [for (key in counts) key => 0];

  function new(public final cost:HousingCost, final sizedKey:Regex) {}

  public static function fromPlan(plan:Plan, domains:BuildingDomains,
      ?prices:HousingCost.HousingPrices):Result<HousingSupplies, String> {
    final resolvedPrices = prices ?? try HousingCost.HousingPrices.parse(HousingCost.HousingPrices.defaults());
    final steel = domains.steel;
    if (steel == null) return Err("Housing supplies need structural framing");
    final measures = (try steel.takeoff(plan)).measures;
    return read(plan, HousingCost(measures, resolvedPrices), domains);
  }

  public static function read(plan:Plan, cost:HousingCost,
      ?domains:BuildingDomains):Result<HousingSupplies, String> {
    final house = HousingSupplies(cost, try Regex.compile(sizedPattern).mapErr(error -> '$error'));
    for (level in plan.building.storeys) {
      house.values.set("wall_height_mm", Math.max(house.values.get("wall_height_mm") ?? 0, level.clearHeight));
      for (wall in level.walls) {
        house.add("wall_base_m", wall.length / 1000);
        for (opening in wall.openings) house.add(openingName(opening, wall.neighbor != ""));
      }
      for (room in level.spaces) house.add("room_" + room.use);
    }
    for (fixture in HousingFitout(plan.building).fixtures) {
      switch fixture.role {
        case "storage", "corner", "pantry":
        case role: house.add("fixture_" + role.replace("-", "_"));
      }
    }
    try house.countServices(plan, domains?.framing);
    return Ok(house);
  }

  /** The size is in the name because every size is another product. */
  static function openingName(opening:Opening, internal:Bool):String {
    final name = '${opening.kind}_${opening.operation.replace("-", "_")}_${opening.width}x${opening.height}';
    return internal ? "internal_" + name : name;
  }

  function countServices(plan:Plan, framing:Null<FramingExtension>):Result<Void, String> {
    final routes = try ServiceLayout.routes(plan, plan.framing ?? framing);
    final heaters = HousingFitout(plan.building).fixtures.filter(fixture -> fixture.role == "water-heater")
      .map(fixture -> fixture.bounds.id);
    final outlets:Array<String> = [];
    final extracts:Array<String> = [];
    final ends:Map<String, Int> = [];
    for (point in routes.points) {
      if (point.device == "") continue;
      if (point.device == "light") {
        final inside = plan.building.storeys.exists(level -> level.id == point.level
          && level.spaces.exists(room -> room.parts.exists(part -> part.contains(point.x, point.y))));
        add(inside ? "light_inside" : "light_outside");
      } else {
        // The main outlets are bought like the others.
        final device = point.device == "main-outlet" ? "outlet" : point.device;
        add("device_" + device.replace("-", "_"));
        if ((switch device {
          case "socket" | "switch" | "appliance" | "outlet": true;
          default: false;
        })) {
          add("wall_boxes");
        }
      }
    }
    for (segment in routes.segments) {
      if (!ServiceLayout.inSkirting(plan.building, segment)) {
        final system = segment.system == "cold" || segment.system == "hot" ? "water" : segment.system;
        add('run_${system}_${segment.diameter}_m', segment.length() / 1000);
      }
    }
    for (segment in routes.segments) {
      switch segment.system {
        case "cold", "hot":
          for (point in [segment.a, segment.b]) {
            ends.set(point.id, (ends.get(point.id) ?? 0) + 1);
            final outlet = segment.system + "/" + point.fixture;
            if (point.fixture == "" || heaters.contains(point.fixture) || outlets.contains(outlet)) continue;
            outlets.push(outlet);
            add("water_outlets");
          }
        case "extract":
          if (!extracts.contains(segment.id)) {
            extracts.push(segment.id);
            add("extract_runs");
          }
        default:
      }
    }
    for (count in ends) {
      if (count > 2) add("water_tees");
    }
    final board = try BoardSchedule.resolve(plan);
    if (board == null) return Ok();
    add("residual_switches", board.groups.length);
    for (circuit in board.circuits) {
      // A circuit outside every group has a breaker that also detects residual current.
      add('${circuit.group == "" ? "rcbo" : "breaker"}_${circuit.type.breaker}a');
      add('cable_${'${circuit.type.cable}'.replace(".", "_")}_m', circuit.cable);
    }
    return Ok();
  }

  function add(key:String, amount:Float = 1):Void values.set(key, (values.get(key) ?? 0) + amount);

  public function find(key:String):Null<Float> {
    final value = values.get(key);
    if (value != null) return value;
    // A budget line names measures that a house without them does not have.
    final known = cost.measures.keys.contains(key) || cost.prices.rows.exists(row -> row.measure == key);
    if (known) return cost.measures.get(key);
    return sizedKey.isMatch(key) ? 0 : null;
  }

  public function counted():Array<String>
    return [for (key in values.keys()) key].filter(key -> purchases.exists(prefix -> key.startsWith(prefix)));

  public function allowances(plan:SupplyPlan):Result<Array<AllowanceComparison>, String>
    return SupplyBudget.compareAllowances(plan, id -> {
      final price = cost.prices.rows.find(entry -> entry.id == id);
      price == null ? null : AllowanceTarget(price.quantity(cost.measures), price.unit, price.rate,
        price.amount(cost.measures));
    });

  /** The materials in each allowance against the best offers from both markets. */
  public function comparison(plan:SupplyPlan):Result<String, String>
    return Ok(SupplyBudget.renderAllowances(plan, try allowances(plan)));
}
