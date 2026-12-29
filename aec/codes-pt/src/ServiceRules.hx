package materia.codes.pt;

import materia.arch.BoardSchedule;
import materia.arch.BoardSchedule.BoardCircuit;
import materia.arch.Plan;
import materia.arch.ServiceLayout;
import materia.arch.ServiceLayout.ServiceSegment;
import materia.arch.ServiceReview;
import materia.codes.pt.Rule.LegalText;
import materia.codes.pt.Rule.RuleResult;
import std.collections.ReadonlyArray;

/** Power and telecom rules for homes. */
class ServiceRules {
  public static function check(plan:Plan):Result<Array<RuleResult>, String> {
    final result:Array<RuleResult> = [];
    final routes = try ServiceLayout.resolve(plan);
    final board = try BoardSchedule.resolve(plan);
    if (board != null) {
      final review = ServiceReview(routes);
      // Part 5, annex III, 8.4: a cable that carries under 30 % of its limit does not count as a heat source.
      final loaded = [for (c in board.circuits) if (c.load > 0.3 * limit(c.type.cable, false)) c.code];
      final loft = loft(plan);
      for (c in board.circuits) {
        final points = routes.count(s -> s.b.circuit == c.code && s.b.device != "switch");
        final segments = routes.filter(s -> s.system == "electrical" && review.circuits(s).contains(c.code));
        circuit(result, c, points, [for (s in segments) {
          air: Math.min(s.a.z, s.b.z) > loft,
          sharing: 1 + review.circuits(s).count(u -> u != c.code && loaded.contains(u))
        }]);
      }
    }
    final wires = routes.filter(s -> s.system == "telecom");
    if (wires.length > 0) {
      rooms(result, plan, wires);
      cabinet(result, plan, routes);
      entries(result, wires);
    }
    return Ok(result);
  }

  static function circuit(result:Array<RuleResult>, c:BoardCircuit, points:Int,
      conduits:Array<{air:Bool, sharing:Int}>):Void {
    final subject = '${c.code} ${c.label}';
    final lighting = c.type.key == "lighting";
    final most = lighting ? 3 : 5;
    result.push(RuleResult("Queda de tensão na habitação", subject,
      '${RuleResult.number(c.drop(), 1)} % com ${c.load} A', 'até $most %', c.drop() <= most ? Pass : Fail,
      LegalText.rtiebt, "525"));
    result.push(RuleResult("Pontos de utilização por circuito", subject, '$points', "até 8",
      points <= 8 ? Pass : Fail, LegalText.rtiebt, "801.5.3"));
    var carried = Math.POSITIVE_INFINITY, alone = carried, where = "";
    for (d in conduits) {
      final least = limit(c.type.cable, d.air), here = least * grouping(d.sharing);
      alone = Math.min(alone, least);
      if (here < carried) {
        carried = here;
        where = (d.sharing == 1 ? "sozinho" : 'com ${d.sharing} circuitos na mesma conduta')
          + (d.air ? ", no desvão" : ", na parede isolada");
      }
    }
    result.push(RuleResult("Corrente admissível do cabo", subject, '${RuleResult.number(carried, 1)} A $where',
      'pelo menos ${c.type.breaker} A',
      if (c.type.breaker <= carried) Pass else if (c.type.breaker <= alone) Review else Fail,
      LegalText.rtiebt, "quadros 52-C1 e 52-E1"));
  }

  /** Two loaded PVC copper conductors in a conduit: method A inside an insulated wall, method B in open air. */
  static function limit(section:Float, air:Bool):Float {
    if (section < 1.5) return 0;
    if (section < 2.5) return air ? 17.5 : 14.5;
    if (section < 4) return air ? 24 : 19.5;
    if (section < 6) return air ? 32 : 26;
    return air ? 41 : 34;
  }

  /** Conduits above every ceiling and its insulation hang in open air. Without ceilings nothing counts as such. */
  static function loft(plan:Plan):Float {
    var top = Math.NEGATIVE_INFINITY;
    for (parts in plan.building.roomCeilings) {
      for (p in parts) top = Math.max(top, p.bottom + p.height);
    }
    return top == Math.NEGATIVE_INFINITY ? Math.POSITIVE_INFINITY : top;
  }

  static final factors:ReadonlyArray<Float> = [1.0, 0.8, 0.7, 0.65, 0.6, 0.57, 0.54, 0.52, 0.5];

  static function grouping(circuits:Int):Float
    return if (circuits <= factors.length) factors[circuits - 1] else if (circuits <= 12) 0.45 else 0.38;

  static function rooms(result:Array<RuleResult>, plan:Plan, wires:Array<ServiceSegment>):Void {
    for (level in plan.levels) {
      for (room in level.spaces) {
        if ((switch room.use {
          case "living" | "bedroom" | "kitchen": false;
          default: true;
        }) || room.areaM2() < 6) {
          continue;
        }
        final count = wires.count(s -> (switch s.b.device {
          case "outlet" | "main-outlet": true;
          default: false;
        }) && s.b.level == level.id
          && room.parts.exists(p -> p.contains(s.b.x, s.b.y)));
        result.push(RuleResult("Tomada de dados e TV por compartimento", room.label, '$count', "pelo menos 1",
          count > 0 ? Pass : Fail, LegalText.ited, "quadro 4.44"));
      }
    }
    final main = wires.filter(s -> s.b.device == "main-outlet" && s.diameter >= 25);
    var spread = 0.0;
    for (a in main) {
      for (b in main) spread = Math.max(spread, Math.abs(a.b.x - b.b.x) + Math.abs(a.b.y - b.b.y));
    }
    result.push(RuleResult("Condutas da zona de acesso privilegiado", "Habitação",
      main.length == 0 ? "nenhuma" : '${main.length} de 25 mm, caixas a ${RuleResult.number(spread, 0)} mm',
      "3 condutas de 25 mm para 2 tomadas PC, 2 CC e 2 FO a menos de 200 mm",
      main.length >= 3 && spread <= 200 ? Pass : Fail, LegalText.ited, "4.2.1"));
  }

  static function cabinet(result:Array<RuleResult>, plan:Plan, routes:Array<ServiceSegment>):Void {
    for (box in plan.building.serviceBoxes) {
      if (box.spaces == 0) {
        result.push(RuleResult("Espaço para equipamento ativo no ATI", box.label,
          '${box.depth} mm de profundidade exterior', "150 x 200 x 100 mm e 5 dm³ livres no interior",
          box.depth <= 100 ? Fail : Review, LegalText.ited, "3.3.2.2"));
        final powered = routes.exists(s -> s.b.device == "socket" && box.holds(s.b.x, s.b.y, s.b.z));
        result.push(RuleResult("Tomada elétrica no ATI", box.label, powered ? "1" : "0", "pelo menos 1 com terra",
          powered ? Pass : Fail, LegalText.ited, "3.3.2.2"));
      }
    }
  }

  static function entries(result:Array<RuleResult>, wires:Array<ServiceSegment>):Void {
    for (entry in [
      {device: "street-entry", rule: "Conduta da câmara na rua ao ATI"},
      {device: "roof-entry", rule: "Conduta da cobertura ao ATI"}
    ]) {
      final run = wires.find(s -> s.b.device == entry.device);
      result.push(RuleResult(entry.rule, "Habitação", run == null ? "nenhuma" : '1 de ${run.diameter} mm',
        "1 de 40 mm", run != null && run.diameter >= 40 ? Pass : Fail, LegalText.ited, "quadro 4.45"));
    }
  }
}
