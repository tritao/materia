import materia.machine.pressbrake.planning.BendProgramStep;
import materia.machine.pressbrake.planning.BendSequenceFailure;
import materia.machine.pressbrake.planning.BendSetupResult;
import materia.machine.pressbrake.planning.BendTimeModel;
import materia.machine.pressbrake.planning.GeometricGripCheck;
import materia.machine.pressbrake.planning.GripCheck;
import materia.machine.pressbrake.planning.PressGeometry;
import materia.machine.pressbrake.planning.SheetGrip;
import materia.machine.robotics.EndEffector;
import materia.robot.manipulation.Manipulator;
import materia.spatial.Transform3;
import std.collections.ReadonlyArray;

/** Bind the actual mounted tool and robot placement to each authored press setup. */
class BendingRobotGripFactory implements BendingGripCheckFactory {
  final ready:Array<Float>;
  final fixtures:Null<materia.collision.CollisionDescription>;
  final initialFaceAUp:Null<Bool>;
  final checks:Array<BendingRobotGripCheck> = [];
  final approaches:Array<{setup:BendSetupResult, previous:SheetGrip, next:SheetGrip, q:Null<Array<Float>>}> = [];
  final clamps:Array<{setup:BendSetupResult, grip:SheetGrip, q:Null<ReadonlyArray<Float>>}> = [];

  public function new(final mounted:EndEffector, final arm:Manipulator, ready:Array<Float>,
      final baseFromPress:Transform3,
      final gripFromTcp:Transform3, ?fixtures:materia.collision.CollisionDescription, ?initialFaceAUp:Bool) {
    this.ready = ready.copy();
    this.fixtures = fixtures;
    this.initialFaceAUp = initialFaceAUp;
  }

  public function create(press:PressGeometry, patch:GeometricGripCheck):GripCheck {
    final check = BendingRobotGripCheck(BendingToolGripCheck(press, patch, mounted), press, arm, ready, {
      baseFromPress: baseFromPress,
      gripFromTcp: gripFromTcp,
      cellFixtures: fixtures,
      initialFaceAUp: initialFaceAUp
    });
    checks.push(check);
    return check;
  }

  public function reachFailures():Array<BendSequenceFailure> {
    final result:Array<BendSequenceFailure> = [];
    for (check in checks) {
      for (failure in check.reachFailures()) result.push(failure);
    }
    return result;
  }

  public function checkedApproach(sheet:materia.cad.sheetmetal.Sheet, step:BendProgramStep, previous:SheetGrip,
      entry:ReadonlyArray<Float>):Null<Array<Float>> {
    for (sample in approaches) {
      if (sample.setup == step.setup && BendTimeModel.sameGrip(sample.previous, previous)
        && BendTimeModel.sameGrip(sample.next, step.grip)) {
        return sample.q;
      }
    }
    for (check in checks) {
      if (check.strokeFor(step.setup, step.grip, step.gauge) != null) {
        var q:Null<Array<Float>> = null;
        try q = check.clampApproach(sheet, step, previous, entry) catch (_:materia.material.sheetmetal.SheetDiagnosis) {
          // Cache unreachable or invalid approach transitions as null.
        }
        approaches.push({setup: step.setup, previous: previous, next: step.grip, q: q});
        return q;
      }
    }
    throw "Clamp transfer has no stroke checker";
  }

  public function checkedClamp(sheet:materia.cad.sheetmetal.Sheet, step:BendProgramStep,
      grip:SheetGrip):Null<ReadonlyArray<Float>> {
    for (sample in clamps) {
      if (sample.setup == step.setup && BendTimeModel.sameGrip(sample.grip, grip))
        return sample.q;
    }
    for (check in checks) {
      for (result in check.checkClampCandidates(sheet, step.setup, [grip], step.gauge)) {
        if (result is GripAccepted(_)) {
          final q = check.clampFor(step.setup, grip, step.gauge);
          clamps.push({setup: step.setup, grip: grip, q: q});
          return q;
        }
      }
    }
    clamps.push({setup: step.setup, grip: grip, q: null});
    return null;
  }

  /** A clamp-entry grip is accepted conservatively against the complete stroke before authoring a handoff. */
  public function checkedGrip(sheet:materia.cad.sheetmetal.Sheet, step:BendProgramStep,
      grip:SheetGrip):Null<BendingReachStroke> {
    for (check in checks) {
      for (result in check.checkCandidates(sheet, step.setup, [grip], step.gauge)) {
        if (result is GripAccepted(_)) {
          return check.strokeFor(step.setup, grip, step.gauge);
        }
      }
    }
    return null;
  }

  /** Transfer feasibility participates in grip selection, before a program is accepted. */
  public function supportRejection(placement:BendingSupportPlacement, cell:BendingCell,
      sheet:materia.cad.sheetmetal.Sheet,
      previous:SheetGrip, next:BendProgramStep):Null<String> {
    final evaluation = next.setup.stroke()[0].evaluation;
    final reason = placement.rejection(evaluation, previous, next.grip);
    if (reason != null) return reason;
    final allFixtures = BendingHandlingReach.fixtures(cell, baseFromPress.compose(cell.cellFromPress.inverse()));
    try placement.place({
      evaluation: evaluation,
      held: previous,
      next: next.grip,
      options: cell.regripSupports(),
      name: "transition-check",
      arm: arm,
      reference: ready,
      fixtures: allFixtures,
      authorSeat: false
    })
    catch (failure:Exception) return '$failure';
    return null;
  }

  /** A selected program must retain its actual sampled branch, not a later fresh IK result. */
  public function strokeFor(step:BendProgramStep):BendingReachStroke {
    for (check in checks) {
      final stroke = check.strokeFor(step.setup, step.grip, step.gauge);
      if (stroke != null) return stroke;
    }
    throw "The selected bending program lost its checked robot stroke";
  }
}
