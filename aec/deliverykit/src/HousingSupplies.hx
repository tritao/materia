package deliverykit;

import archkit.BoardSchedule;
import archkit.Plan;
import archkit.ServiceLayout;
import bimkit.core.Opening;
import std.regex.Regex;
import std.text.Numbers;
import supplykit.SupplyPlan;
import supplykit.SupplyPlan.PartSupply;
import supplykit.SupplyPlan.SupplyMeasures;

/** Material cost of one part from one market. `total` leaves out the `missing` items. */
struct MarketCost {
  public final total:Float;
  public final missing:Array<String>;
  public final old:Bool;
}

struct AllowanceComparison {
  public final supply:PartSupply;
  public final quantity:Float;
  public final unit:String;
  public final allowance:Float;
  public final labour:Float;
  public final sundries:Float;
  public final contracted:Float;
  public final local:MarketCost;
  public final imported:MarketCost;

  public function materials():Float return allowance - labour - sundries;
}

/** What a house needs to buy: its cost measures, and counts of openings, fixtures, devices and rooms from the model. */
class HousingSupplies implements SupplyMeasures {
  static final counts = [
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
  static final purchases = [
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

  public final cost:HousingCost;
  final sizedKey:Regex;
  final values:Map<String, Float> = [for (key in counts) key => 0];

  function new(cost:HousingCost, sizedKey:Regex) {
    this.cost = cost;
    this.sizedKey = sizedKey;
  }

  public static function read(plan:Plan, cost:HousingCost):Result<HousingSupplies, String> {
    final house = new HousingSupplies(cost, try Regex.compile(sizedPattern).mapErr(error -> '$error'));
    for (level in plan.building.storeys) {
      house.values.set("wall_height_mm", Math.max(house.values.get("wall_height_mm") ?? 0, level.clearHeight));
      for (wall in level.walls) {
        house.add("wall_base_m", wall.length / 1000);
        for (opening in wall.openings) house.add(openingName(opening, wall.neighbor != ""));
      }
      for (room in level.spaces) house.add("room_" + room.use);
    }
    for (fixture in new HousingFitout(plan.building).fixtures) switch fixture.role {
      case "storage", "corner", "pantry":
      case role: house.add("fixture_" + role.replace("-", "_"));
    }
    try house.countServices(plan);
    return Ok(house);
  }

  /** The size is in the name because every size is another product. */
  static function openingName(opening:Opening, internal:Bool):String {
    final name = '${opening.kind}_${opening.operation.replace("-", "_")}_${opening.width}x${opening.height}';
    return internal ? "internal_" + name : name;
  }

  function countServices(plan:Plan):Result<Void, String> {
    final routes = try ServiceLayout.routes(plan);
    final heaters = new HousingFitout(plan.building).fixtures.filter(fixture -> fixture.role == "water-heater")
      .map(fixture -> fixture.bounds.id);
    final outlets:Array<String> = [], extracts:Array<String> = [];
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
        if (["socket", "switch", "appliance", "outlet"].contains(device)) add("wall_boxes");
      }
    }
    for (segment in routes.segments) if (!ServiceLayout.inSkirting(plan.building, segment)) {
      final system = segment.system == "cold" || segment.system == "hot" ? "water" : segment.system;
      add('run_${system}_${segment.diameter}_m', segment.length() / 1000);
    }
    for (segment in routes.segments) switch segment.system {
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
    for (count in ends) if (count > 2) add("water_tees");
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

  public function allowances(plan:SupplyPlan):Result<Array<AllowanceComparison>, String> {
    final result:Array<AllowanceComparison> = [];
    for (row in plan.parts) {
      final part = row.part;
      if (part.cost == "") continue;
      final price = cost.prices.rows.find(entry -> entry.id == part.cost);
      if (price == null) return Err('Unknown cost line ${part.cost}');
      if (part.labour + part.sundries > price.rate)
        return Err('${part.cost} splits more than its ${price.rate} allowance');
      final quantity = price.quantity(cost.measures), allowance = price.amount(cost.measures);
      final labour = HousingCost.money(quantity * part.labour);
      final sundries = HousingCost.money(quantity * part.sundries);
      final materials = allowance - labour - sundries, settings = plan.catalog.input;
      final contracted = part.contract ? materials * (100 + settings.contractVat) / (100 + settings.vat) : materials;
      result.push(new AllowanceComparison(row, quantity, price.unit, allowance, labour, sundries, contracted,
        market(row, true), market(row, false)));
    }
    return Ok(result);
  }

  static function market(row:PartSupply, local:Bool):MarketCost {
    var total = 0.0, old = false;
    final missing:Array<String> = [];
    for (entry in row.items) {
      final best = entry.supply.best(local);
      if (best == null) missing.push(entry.item.name());
      else {
        total += best.unit() * entry.need;
        if (best.old) old = true;
      }
    }
    return new MarketCost(HousingCost.money(total), missing, old);
  }

  static function marketCell(cost:MarketCost, items:Int):String {
    final priced = items - cost.missing.length;
    if (priced == 0) return "–";
    final note = cost.old ? " · old price" : "", total = SupplyPlan.euros(cost.total);
    return priced == items ? total + note : '$total for $priced of $items$note';
  }

  /** The materials in each allowance against the best offers from both markets. */
  public function comparison(plan:SupplyPlan):Result<String, String> {
    final settings = plan.catalog.input, rows = try allowances(plan), euros = SupplyPlan.euros;
    final out = [
      '# Allowances and offers · ${SupplyPlan.cell(settings.header.labels[0])}',
      "",
      'Compared on ${plan.day()}. Prices older than ${settings.maxAgeDays} days or without a date are old. '
        + 'All amounts include ${settings.vat}% VAT except the contracted column.',
      "",
      '| Part | Quantity | Allowance | Labour | Sundries | Materials | Contracted at ${settings.contractVat}% | Best PT/ES | Best import |',
      "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |"
    ];
    for (row in rows) {
      final part = row.supply.part, items = row.supply.items.length;
      final contracted = part.contract ? euros(row.contracted) : "–";
      out.push('| ${part.cost} ${SupplyPlan.cell(part.name())} | ${Numbers.fixed(row.quantity, 2)} ${row.unit} | '
        + '${euros(row.allowance)} | ${euros(row.labour)} | ${euros(row.sundries)} | ${euros(row.materials())} | '
        + '$contracted | ${marketCell(row.local, items)} | ${marketCell(row.imported, items)} |');
    }
    out.push("");
    out.push("## Where each split comes from");
    out.push("");
    for (row in rows) out.push('- **${row.supply.part.cost}.** ${row.supply.part.basis}');
    return Ok(out.join("\n") + "\n");
  }
}
