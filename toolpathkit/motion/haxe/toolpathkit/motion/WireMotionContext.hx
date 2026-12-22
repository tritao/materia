package toolpathkit.motion;

import toolpathkit.path.MoveKind;
import toolpathkit.path.Provenance;
import toolpathkit.setup.Fixture;

/** Source phase carried to the actual timed trajectory. Boxes use machine
    coordinates; repeated CAM provenance does not erase rapid/cut boundaries. */
class WireMotionContext {
  /** An explicit timed hold, not a zero-length cutting move. */
  public final dwell:Bool;
  /** A command packet held at one pose, rather than a cutting path. */
  public final outputOnly:Bool;
  public final kind:MoveKind;
  public final source:Provenance;
  public final stock:Fixture;
  public final fixtures:Array<Fixture>;
  public final watts:Float;
  public final ready:Bool;
  public final settlingRemaining:Float;
  public final heatEpoch:Int;
  /** Original ToolpathProgram operation, independent of shared provenance. */
  public final authoredOpIndex:Int;

  public function new(kind:MoveKind, source:Provenance, stock:Fixture, fixtures:Array<Fixture>, watts:Float,
      ready:Bool, settlingRemaining:Float = 0, heatEpoch:Int = 0, authoredOpIndex:Int = -1, dwell:Bool = false,
      outputOnly:Bool = false) {
    this.dwell = dwell;
    this.outputOnly = outputOnly;
    this.kind = kind;
    this.source = source;
    this.stock = stock;
    this.fixtures = fixtures.copy();
    this.watts = watts;
    this.ready = ready;
    this.settlingRemaining = !ready && watts > 0 && settlingRemaining <= 0 ? Math.POSITIVE_INFINITY : settlingRemaining;
    this.heatEpoch = heatEpoch;
    this.authoredOpIndex = authoredOpIndex;
  }

  public function stationary():Bool return dwell || outputOnly;
  public function rapid():Bool return kind == Rapid || kind == Link || kind == Retract;
}
