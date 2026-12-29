import materia.machine.pressbrake.planning.BendSequenceFailure;
import materia.machine.robotics.CobotArm;
import materia.machine.robotics.CobotClass;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.process.Environment;
import std.regex.Regex;

/** Sampled stroke reach uses the full mounted tool, press and manufactured stock geometry.
 * Table approaches and continuous transit certification remain separate required checks.
 */
class BendingReach {
  public static function main():Void {
    final args = Environment.arguments();
    final parts:Array<BendingPartPlan> = [];
    final p1Only = args.contains("--p1-only");
    final p4Only = args.contains("--p4-only");
    if (p1Only && p4Only) throw "Choose one focused part domain";
    for (part in (p4Only ? 4 : 1)...(p1Only ? 2 : 5)) parts.push(BendingPartPlan(part));
    final firstLayout = args.contains("--first-layout");
    final heights = dimensions("--height-mm", firstLayout ? [450.0] : [450.0, 550.0, 650.0]);
    final standOffs = dimensions("--stand-off-mm", firstLayout ? [550.0] : [550.0, 700.0, 850.0]);
    final maxSetups = budget("--max-setups", 100000);
    var found = false;
    for (cls in classes(firstLayout)) {
      for (offset in firstLayout ? [BendingVacuumTool.FLANGE_OFFSET] : [BendingVacuumTool.FLANGE_OFFSET, 220.0]) {
        if (study(cls, parts, offset, heights, standOffs, maxSetups)) found = true;
      }
    }
    if (!found && args.contains("--require-candidate"))
      throw "No sampled-stroke bending candidate was established in the declared study domain";
  }

  /** A focused class trial avoids repeating an already recorded study domain. */
  static function classes(firstLayout:Bool):Array<CobotClass> {
    final args = Environment.arguments();
    final at = args.indexOf("--reach-mm");
    if (at < 0) return firstLayout ? [Reach1300] : [Reach1300, Reach850];
    if (at + 1 >= args.length) throw "--reach-mm needs 850 or 1300";
    return switch args[at + 1] {
      case "850": [Reach850];
      case "1300": [Reach1300];
      case _: throw "--reach-mm needs 850 or 1300";
    };
  }

  /** Focused studies report their explicit placement rather than changing the reference grid. */
  static function dimensions(flag:String, fallback:Array<Float>):Array<Float> {
    final args = Environment.arguments();
    final at = args.indexOf(flag);
    if (at < 0) return fallback;
    if (at + 1 >= args.length) throw '$flag needs a finite positive millimetre value';
    final token = args[at + 1];
    final number = Regex.compile("^[+]?(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+)(?:[eE][+-]?[0-9]+)?$").unwrap();
    if (!number.isMatch(token)) throw '$flag needs a finite positive millimetre value';
    final value = Float.parse(token.trim()).unwrapOr(Float.NaN);
    if (!Math.isFinite(value) || value <= 0) throw '$flag needs a finite positive millimetre value';
    return [value];
  }

  static function budget(flag:String, fallback:Int):Int {
    final args = Environment.arguments();
    final at = args.indexOf(flag);
    if (at < 0) return fallback;
    if (at + 1 >= args.length) throw '$flag needs a positive integer setup count';
    final token = args[at + 1];
    final number = Regex.compile("^[0-9]+$").unwrap();
    if (!number.isMatch(token)) throw '$flag needs a positive integer setup count';
    final value = Float.parse(token.trim()).unwrapOr(Float.NaN);
    if (!Math.isFinite(value) || value < 1 || value > 2147483647 || Math.floor(value) != value)
      throw '$flag needs a positive integer setup count';
    return value.toInt();
  }

  static function printFailures(failures:Array<BendSequenceFailure>, factory:BendingRobotGripFactory):Void {
    for (failure in failures) println(failure.diagnosis.toString());
    println("Additional bounded deepest robot-grip witnesses:");
    for (failure in factory.reachFailures())
      println('Completed ${failure.completed().join(",")}, bend ${failure.bend}: ' + failure.diagnosis.toString());
  }

  static function study(cls:CobotClass, parts:Array<BendingPartPlan>, offset:Float, heights:Array<Float>,
      standOffs:Array<Float>, maxSetups:Int):Bool {
    final source = CobotArm(cls, BendingVacuumTool(offset));
    final arm = BendingRobotGeometry(source).arm;
    final tool = source.tool;
    if (tool == null) throw "Bending reach needs its mounted tool";
    final gripFromTcp = BendingVacuumTool.gripFromTcp();
    var found = false;
    for (height in heights) {
      for (standOff in standOffs) {
        if (found) continue;
        final baseFromPress = Transform3.from(Vec3(0, standOff * 0.001, -height * 0.001), Quat.identity());
        var accepted = true;
        for (definition in parts) {
          if (!accepted) break;
          final factory = BendingRobotGripFactory(tool, arm, source.ready(), baseFromPress, gripFromTcp);
          println('Bending reach: planning P${definition.part} for $cls/$offset/$height/$standOff with robot reach, setup budget $maxSetups');
          switch definition.plan(factory, maxSetups) {
            case Planned(program):
              for (step in program.steps()) {
                final stroke = factory.strokeFor(step);
                println('P${definition.part} bend ${step.setup.bend}: reachable grip wall ${step.grip.wall} at ${step.grip.center.x}/${step.grip.center.y}, faceA ${step.grip.faceA}, rotation ${step.grip.rotation}, reverse ${step.setup.orientation.reverse}; ${stroke.samples().length} joint samples, joint margin ${stroke.jointMargin}, wrist sine ${stroke.wristSine}');
              }
            case NoSequence(failures):
              accepted = false;
              println('Bending reach rejected P${definition.part} in the declared grip/setup/IK domain');
              printFailures(failures, factory);
            case SearchLimit(failures, reason):
              accepted = false;
              println('Bending reach search incomplete for P${definition.part}: ' + reason.toString());
              printFailures(failures, factory);
          }
        }
        if (accepted) {
          found = true;
          println('Bending reach sampled-stroke candidate: $cls, offset $offset mm, riser $height mm, stand-off $standOff mm; every selected grip clears a complete sampled stroke with 10% joint margin; tables, fence, riser and continuous transit certification pending');
        }
      }
    }
    if (!found)
      println('Bending reach: no sampled-stroke candidate established for $cls with $offset mm tool offset in the declared layout grid');
    return found;
  }
}
