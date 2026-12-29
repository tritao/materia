package materia.cad.ui;

/** One sketch curve ready to draw: its display polyline in sketch units and how it should look. */
class SketchOverlayCurve {
  /** The polyline as x, y pairs in sketch units. */
  public final points:Array<Float>;
  /** The constraints leave it free to move. */
  public final free:Bool;
  /** The pointer is over it. */
  public final hovered:Bool;
  /** Live DOF classification: `"construction"`, `"conflicting"`, `"redundant"`, `"under"`, or `"constrained"`. */
  public final dofState:String;

  public function new(public final entityId:String, points:Array<Float>, public final construction:Bool, free:Bool,
      public final selected:Bool,
      hovered:Bool = false,
      ?dofState:String) {
    this.points = points;
    this.free = free;
    this.hovered = hovered;
    this.dofState = dofState ?? classify(construction, free, false, false);
  }

  /** Classify a sketch curve's live DOF state for color-coding. */
  public static function classify(construction:Bool, free:Bool, conflicting:Bool, redundant:Bool):String {
    if (conflicting) return "conflicting";
    if (redundant) return "redundant";
    if (construction) return "construction";
    return free ? "under" : "constrained";
  }
}
