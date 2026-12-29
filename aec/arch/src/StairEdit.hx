package materia.arch;

import materia.bim.core.Stair;
import std.collections.ReadonlyArray;
import std.document.Block;
import std.document.Field;
import std.expression.Value;
import std.json.Json;
import std.text.Numbers;

/** Live ergonomic and code-compliance metrics for a resolved stair. */
struct StairMetrics {
  public final riserCount:Int;
  public final riserMm:Float;
  public final goingMm:Float;
  public final pitchDeg:Float;
  public final blondelMm:Float;
  public final headroomMm:Float;
  public final compliant:Bool;
  public final summary:String;
  public final issues:ReadonlyArray<String>;
}

/** Headless stair geometry metrics and clean AST/binding mutations. */
class StairEdit {
  public static inline final MIN_RISER_MM = 150.0;
  public static inline final MAX_RISER_MM = 200.0;
  public static inline final MIN_GOING_MM = 220.0;
  public static inline final MAX_GOING_MM = 350.0;
  public static inline final MIN_BLONDEL_MM = 600.0;
  public static inline final MAX_BLONDEL_MM = 650.0;
  public static inline final MAX_PITCH_DEG = 42.0;
  public static inline final MIN_HEADROOM_MM = 2000.0;
  public static inline final MIN_RISERS = 2;
  public static inline final MAX_RISERS = 512;

  public static function metrics(stair:Stair):StairMetrics {
    final riserCount = stair.count;
    final riserMm = stair.riser;
    final goingMm = stair.strips.length > 0 ? stair.strips[0].going : 0.0;
    final pitchDeg = goingMm > 0 ? Math.atan2(riserMm, goingMm) * 180.0 / Math.PI : 90.0;
    final blondelMm = 2.0 * riserMm + goingMm;
    final headroomMm = stair.spec.headroom * 1.0;
    final issues:Array<String> = [];
    if (riserMm < MIN_RISER_MM || riserMm > MAX_RISER_MM)
      issues.push('Riser ${riserMm.roundTo(1)} mm outside 150–200 mm');
    if (goingMm < MIN_GOING_MM || goingMm > MAX_GOING_MM)
      issues.push('Going ${goingMm.roundTo(1)} mm outside 220–350 mm');
    if (blondelMm < MIN_BLONDEL_MM || blondelMm > MAX_BLONDEL_MM)
      issues.push('Blondel 2R+G ${Math.round(blondelMm)} mm outside 600–650 mm');
    if (pitchDeg > MAX_PITCH_DEG)
      issues.push('Pitch ${Numbers.fixed(pitchDeg, 1)}° exceeds 42°');
    if (headroomMm < MIN_HEADROOM_MM)
      issues.push('Headroom ${Math.round(headroomMm)} mm below 2000 mm');
    if (stair.spec.winders > 0 && stair.turnGoing() < MIN_GOING_MM)
      issues.push('Turn going ${stair.turnGoing().roundTo(1)} mm below 220 mm');
    final summary = '${riserCount}R × ${Math.round(riserMm)}/${Math.round(goingMm)} mm · 2R+G '
      + '${Math.round(blondelMm)} · ${Numbers.fixed(pitchDeg, 1)}°';
    return StairMetrics(riserCount, riserMm, goingMm, pitchDeg, blondelMm, headroomMm, issues.length == 0, summary,
      issues);
  }

  public static function setRun(plan:Plan, id:String, runMm:Int):Result<Plan, String> {
    if (runMm <= 0) return Err("Choose a positive dimension");
    final found = try locate(plan, id);
    return writeLength(plan, found.block, "run", runMm, found.stair.spec.run);
  }

  public static function setWidth(plan:Plan, id:String, widthMm:Int):Result<Plan, String> {
    if (widthMm <= 0) return Err("Choose a positive dimension");
    final found = try locate(plan, id);
    return writeLength(plan, found.block, "width", widthMm, found.stair.spec.width);
  }

  public static function setLandingDepth(plan:Plan, id:String, depthMm:Int):Result<Plan, String> {
    if (depthMm <= 0) return Err("Choose a positive dimension");
    final found = try locate(plan, id);
    return writeLength(plan, found.block, "landingDepth", depthMm, found.stair.spec.landingDepth);
  }

  public static function setRisers(plan:Plan, id:String, risers:Int):Result<Plan, String> {
    if (risers < MIN_RISERS || risers > MAX_RISERS) return Err("Choose between 2 and 512 risers");
    final found = try locate(plan, id);
    final field = found.block.field("risers");
    if (field != null) _ = try checkNumericLiteral(field);
    if (found.stair.spec.risers == risers) return Ok(plan);
    if (field != null) return plan.edited(try plan.binding.edit([{field: field, value: Value.Number(risers, "")}]));
    final doc = try plan.binding.document.setField(found.block, "risers", '${risers}').mapErr(p -> p.message);
    return plan.edited(try plan.binding.rebind(doc));
  }

  public static function flipTurn(plan:Plan, id:String):Result<Plan, String> {
    final found = try locate(plan, id);
    final nextLayout = switch found.stair.spec.layout {
      case "l-left": "l-right";
      case "l-right": "l-left";
      case "u-left": "u-right";
      case "u-right": "u-left";
      default: return Err("Straight stairs do not have a turn to flip");
    };
    final field = found.block.field("layout");
    if (field != null) {
      switch field.expression {
        case Text(_):
        default: return Err("Edit the stair formula in Source");
      }
      return plan.edited(try plan.binding.edit([{field: field, value: Value.Text(nextLayout)}]));
    }
    final doc = try plan.binding.document.setField(found.block, "layout", Json.print(Text(nextLayout)))
      .mapErr(p -> p.message);
    return plan.edited(try plan.binding.rebind(doc));
  }

  static function locate(plan:Plan, id:String):Result<{stair:Stair, block:Block}, String> {
    final stair = plan.building.stairs.find(s -> s.spec.id == id);
    final block = plan.binding.document.byId(id);
    if (stair == null || block == null || block.kind != "stair") return Err("Missing stair");
    return Ok({stair: stair, block: block});
  }

  static function checkNumericLiteral(field:Field):Result<Void, String> {
    return switch field.expression {
      case Decimal(_, _), Negative(Decimal(_, _)): Ok();
      default: Err("Edit the stair formula in Source");
    };
  }

  static function writeLength(plan:Plan, block:Block, name:String, mm:Int, current:Int):Result<Plan, String> {
    final field = block.field(name);
    if (field != null) _ = try checkNumericLiteral(field);
    if (field != null && current == mm) return Ok(plan);
    if (field != null) return plan.edited(try plan.binding.edit([{field: field, value: Value.Number(mm, "length")}]));
    final doc = try plan.binding.document.setField(block, name, '${mm}mm').mapErr(p -> p.message);
    return plan.edited(try plan.binding.rebind(doc));
  }
}
