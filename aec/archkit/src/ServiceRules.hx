package archkit;

import archkit.BoardSchedule.BoardCircuit;

enum abstract RuleStatus(String) to String {
  final Pass = "PASS";
  final Fail = "FAIL";
  /** The model cannot settle it. The designer decides. */
  final Review = "REVIEW";
}

struct RuleResult {
  public final rule:String;
  public final subject:String;
  public final found:String;
  public final required:String;
  public final status:RuleStatus;
  public final source:String;
}

/**
  Portuguese rules for power and telecom in homes, as far as the model can check them. The designer who signs the
  project still answers for all of them.
**/
class ServiceRules {
  static inline final power = "RTIEBT, Portaria 949-A/2006";
  static inline final telecom = "Manual ITED 4";

  public static function check(plan:Plan):Result<Array<RuleResult>, String> {
    final result:Array<RuleResult> = [];
    final routes = try ServiceLayout.resolve(plan);
    final board = try BoardSchedule.resolve(plan);
    if (board != null) {
      final review = new ServiceReview(routes);
      for (c in board.circuits) {
        final points = routes.filter(s -> s.b.circuit == c.code && s.b.device != "switch").length;
        circuit(result, c, points, review.sharing(c.code));
      }
    }
    if (routes.exists(s -> s.system == "telecom")) outlets(result, plan, routes);
    return Ok(result);
  }

  static function circuit(result:Array<RuleResult>, c:BoardCircuit, points:Int, sharing:Int):Void {
    final subject = '${c.code} ${c.label}';
    final lighting = c.type.key == "lighting";
    final most = lighting ? 3 : 5;
    result.push(new RuleResult("Voltage drop inside the house", subject, '${tenth(c.drop())} % at ${c.load} A',
      'at most $most %', c.drop() <= most ? Pass : Fail, '$power, 525'));
    result.push(new RuleResult("Points on one circuit", subject, '$points', "at most 8", points <= 8 ? Pass : Fail,
      '$power, 801.5.3'));
    final alone = limit(c.type.cable), carried = alone * grouping(sharing);
    result.push(new RuleResult("Cable current in an insulated wall", subject,
      '${tenth(carried)} A with $sharing circuit${sharing == 1 ? "" : "s"} in one conduit',
      'at least ${c.type.breaker} A', c.type.breaker <= carried ? Pass : c.type.breaker <= alone ? Review : Fail,
      '$power, tables 52-C1 and 52-E1'));
  }

  /** Two loaded PVC copper conductors in a conduit inside an insulated wall, method A. */
  static function limit(section:Float):Float return section < 1.5 ? 0 : section < 2.5 ? 14.5 : section < 4 ? 19.5
    : section < 6 ? 26 : 34;

  static final factors = [1.0, 0.8, 0.7, 0.65, 0.6, 0.57, 0.54, 0.52, 0.5];

  static function grouping(circuits:Int):Float
    return circuits <= factors.length ? factors[circuits - 1] : circuits <= 12 ? 0.45 : 0.38;

  static function outlets(result:Array<RuleResult>, plan:Plan, routes:Array<ServiceLayout.ServiceSegment>):Void {
    final wires = routes.filter(s -> s.system == "telecom");
    for (level in plan.levels) for (room in level.spaces) {
      if (!["living", "bedroom", "kitchen"].contains(room.use) || room.areaM2() < 6) continue;
      final count = wires.filter(s -> s.b.device == "outlet" && s.b.level == level.id
        && room.parts.exists(p -> s.b.x >= p.x && s.b.x <= p.east() && s.b.y >= p.y && s.b.y <= p.north())).length;
      result.push(new RuleResult("Data and TV outlet in each main room", room.label, '$count', "at least 1",
        count > 0 ? Pass : Fail, '$telecom, table 4.44'));
    }
    for (box in plan.building.serviceBoxes) if (box.spaces == 0)
      result.push(new RuleResult("Cabinet room for active equipment", box.label, '${box.depth} mm deep outside',
      "150 x 200 x 100 mm and 5 litres clear inside", box.depth <= 100 ? Fail : Review, '$telecom, 3.3.2.2'));
    result.push(new RuleResult("Main outlet group", "House", "Not modelled",
      "2 data, 2 coaxial and 2 fibre outlets, with three 25 mm conduits", Review, '$telecom, 4.2.1'));
    result.push(new RuleResult("Street and roof entries", "House", "Not modelled",
      "One 40 mm conduit from the street chamber and one from the roof", Review, '$telecom, table 4.45'));
  }

  static function tenth(value:Float):String return '${Math.round(value * 10) / 10}';

  public static function csv(results:Array<RuleResult>):String {
    final rows = ["rule,subject,found,required,status,source"];
    for (r in results) rows.push([for (v in [r.rule, r.subject, r.found, r.required, r.status, r.source])
      QuantityExport.field(v)].join(","));
    return rows.join("\r\n") + "\r\n";
  }
}
