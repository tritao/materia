package materia.toolpath.motion;

import materia.toolpath.path.MoveKind;
import materia.toolpath.path.Provenance;
import materia.toolpath.setup.Fixture;

typedef WireMotionState = {
  watts:Float,
  ready:Bool,
  ?settlingRemaining:Float,
  ?heatEpoch:Int,
  ?authoredOpIndex:Int,
  ?dwell:Bool,
  ?outputOnly:Bool
}

/** Source phase carried to the actual timed trajectory. Boxes use machine
    coordinates; repeated CAM provenance does not erase rapid/cut boundaries. */
class WireMotionContext {
  public final watts:Float;
  public final ready:Bool;
  public final heatEpoch:Int;
  /** An explicit timed hold, not a zero-length cutting move. */
  public final dwell:Bool;
  /** A command packet held at one pose, rather than a cutting path. */
  public final outputOnly:Bool;
  public final fixtures:Array<Fixture>;
  public final settlingRemaining:Float;
  /** Original ToolpathProgram operation, independent of shared provenance. */
  public final authoredOpIndex:Int;

  public function new(public final kind:MoveKind, public final source:Provenance, public final stock:Fixture,
      fixtures:Array<Fixture>, state:WireMotionState) {
    final settlingRemaining = state.settlingRemaining ?? 0.0;
    watts = state.watts;
    ready = state.ready;
    heatEpoch = state.heatEpoch ?? 0;
    dwell = state.dwell ?? false;
    outputOnly = state.outputOnly ?? false;
    this.fixtures = fixtures.copy();
    this.settlingRemaining = !ready && watts > 0 && settlingRemaining <= 0 ? Math.POSITIVE_INFINITY : settlingRemaining;
    authoredOpIndex = state.authoredOpIndex ?? -1;
  }

  public function stationary():Bool return dwell || outputOnly;
  public function rapid():Bool return kind == Rapid || kind == Link || kind == Retract;
}
