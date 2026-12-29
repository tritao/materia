package materia.building;

import materia.supply.SupplyAccounting.QuantityBasis;
import materia.supply.SupplyBudget;
import std.collections.ReadonlyArray;

struct PriceLine {
  public final id:String;
  public final group:String;
  public final label:String;
  public final unit:String;
  public final measure:String;
  public final factor:Float;
  public final rate:Float;
  public final basis:String;

  public function quantity(m:HousingMeasures):Float return measure == "fixed" ? factor : m.get(measure) * factor;
  public function amount(m:HousingMeasures):Float return SupplyBudget.money(quantity(m) * rate);
  public function quantityBasis():QuantityBasis return HousingMeasures.basis(measure);
  public function isLossAllowance():Bool return id == "PT04";
}

/** Keep the measurement contract stable across offers. Only factors, rates and provenance vary. */
class HousingPrices {
  public static function defaults():String return Embed.text("../catalogs/pataias-pt.tsv");
  public final rows:Array<PriceLine> = [];
  public final assumptions:Map<String, Float> = [];
  function new() {}

  static function number(value:String, id:String):Result<Float, String> {
    final parts = value.split(".");
    if (parts.length > 2 || parts.contains("")) return Err("Invalid price or factor at " + id);
    for (s in parts) {
      for (c in s.codePoints()) {
        if (c < "0".code || c > "9".code) return Err("Expected nonnegative decimal at " + id);
      }
    }
    final n = Float.parse(value).unwrapOr(Math.NaN);
    if (!n.isFinite() || n > 1e9) return Err("Value out of range at " + id);
    return Ok(n);
  }

  public static function parse(source:String):Result<HousingPrices, String> {
    final prices = HousingPrices();
    final schema = defaults().trim().split("\n");
    final lines = source.replace("\r", "").split("\n");
    if (lines.shift() != schema.shift()) return Err("Expected Pataias TSV header");
    final expected:Map<String, Array<String>> = [];
    for (line in schema) {
      final fields = line.split("\t");
      expected.set(fields[0], fields);
    }
    for (line in lines) {
      if (line.trim() == "") continue;
      final f = line.split("\t");
      final id = f[0];
      final spec = expected.get(id);
      if (spec == null || f.length != 8 || f[7].trim() == "") return Err("Invalid or duplicate price row " + id);
      for (i in 0...5) {
        if (f[i] != spec[i]) return Err("Changed price identity or unit at " + id);
      }
      expected.remove(id);
      final factor = try number(f[5], id);
      final rate = try number(f[6], id);
      if (f[1] == "input") {
        if (factor != 1) return Err("Assumptions require factor 1");
        prices.assumptions.set(id, rate);
      } else {
        prices.rows.push(PriceLine(id, f[1], f[2], f[3], f[4], factor, rate, f[7]));
      }
    }
    for (id in expected.keys()) return Err("Missing price " + id);
    return Ok(prices);
  }
}

class HousingCost {
  public final hours:Float;
  public final totals:Map<String, Float> = [];
  public static function money(n:Float):Float return SupplyBudget.money(n);
  public function get(key:String):Float return totals.get(key) ?? 0;
  public static final summary:ReadonlyArray<String> = [
    "roof_package",
    "wall_package",
    "foundation_package",
    "floor_package",
    "ground_package",
    "opening_package",
    "kitchen_bath_package",
    "services_package",
    "kit",
    "self_frame",
    "hired_frame",
    "self_shell",
    "hired_shell",
    "self_house",
    "hired_house",
    "self_per_grid_m2",
    "hired_per_grid_m2",
    "self_funding",
    "hired_funding",
    "unpaid_time",
    "net_self_saving"
  ];

  public function new(public final measures:HousingMeasures, public final prices:HousingPrices) {
    hours = (prices.assumptions.get("hours") ?? 0) * measures.get("member_ratio");
    for (line in prices.rows) totals.set(line.group, money(get(line.group) + line.amount(measures)));
    function packageCost(ids:Array<String>):Float {
      var total = 0.0;
      for (line in prices.rows) {
        if (ids.contains(line.id)) total += line.amount(measures);
      }
      return money(total);
    }
    totals.set("roof_package", packageCost([
      "PT03",
      "PT75",
      "PT76",
      "PT77",
      "PT19",
      "PT20",
      "PT21",
      "PT55",
      "PT56",
      "PT57",
      "PT58",
      "PT59",
      "PT60",
      "PT61",
      "PT62",
      "PT63"
    ]));
    totals.set("wall_package", packageCost(["PT02", "PT16", "PT17", "PT18", "PT31", "PT32", "PT64", "PT65"]));
    totals.set("foundation_package", packageCost(["PT13", "PT14", "PT15"]));
    totals.set("floor_package", packageCost(["PT34", "PT35", "PT36", "PT78"]));
    totals.set("ground_package", money(get("foundation_package") + get("floor_package")));
    totals.set("opening_package", packageCost(["PT22", "PT23", "PT24", "PT38"]));
    totals.set("kitchen_bath_package", packageCost(["PT37", "PT39", "PT40", "PT42"]));
    totals.set("services_package", get("06"));
    totals.set("kit", get("01"));
    final gridM2 = measures.get("grid_m2");
    for (mode in ["self", "hired"]) {
      final frame = money(get("kit") + get(mode == "self" ? "02" : "03"));
      final shell = money(frame + get("04") + get("05"));
      final house = money(shell + get("06") + get("07") + get("08"));
      totals.set(mode + "_frame", frame);
      totals.set(mode + "_shell", shell);
      totals.set(mode + "_house", house);
      totals.set(mode + "_per_grid_m2", gridM2 > 0 ? money(house / gridM2) : 0.0);
      totals.set(mode + "_funding",
        money((house + get("09") + get("10")) * (1 + (prices.assumptions.get("reserve") ?? 0) / 100)));
    }
    totals.set("unpaid_time", money(hours * (prices.assumptions.get("hourly") ?? 0)));
    totals.set("net_self_saving", money(get("hired_frame") - get("self_frame") - get("unpaid_time")));
  }

  /** Reprice both geometry snapshots with the same catalogue. */
  public function csv(base:HousingMeasures):String {
    final before = HousingCost(base, prices);
    final rows =
      ["type,id,package,scope,unit,measure,baseline_qty,current_qty,delta_qty,gross_unit_eur,baseline_eur,current_eur,delta_eur,basis"];
    final text = SupplyBudget.csvField;
    function q(n:Float):String return '${SupplyBudget.round6(n)}';
    final keys = base.keys.copy();
    for (key in measures.keys) {
      if (!keys.contains(key)) keys.push(key);
    }
    for (key in keys) {
      final a = base.get(key);
      final b = measures.get(key);
      rows.push('measure,$key,,,,$key,${q(a)},${q(b)},${q(b-a)},,,,,');
    }
    rows.push('estimate,unpaid_hours,,,h,member_ratio,${q(before.hours)},${q(hours)},${q(hours-before.hours)},,,,,');
    for (line in prices.rows) {
      final a = line.quantity(base);
      final b = line.quantity(measures);
      final x = line.amount(base);
      final y = line.amount(measures);
      rows.push('cost,${line.id},${line.group},${text(line.label)},${line.unit},${line.measure},${q(a)},${q(b)},${q(b-a)},${line.rate},$x,$y,${money(y-x)},${text(line.basis)}');
    }
    for (key in summary) {
      final x = before.get(key);
      final y = get(key);
      rows.push('total,$key,,,EUR,,,,,,$x,$y,${money(y-x)},');
    }
    return rows.join("\r\n") + "\r\n";
  }
}
