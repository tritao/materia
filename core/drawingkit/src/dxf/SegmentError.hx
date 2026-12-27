package drawingkit.dxf;

/** Typed geometry failure kind for exact 2D line and circular-arc segments. */
enum SegmentErrorKind {
  NonFinitePoint;
  ZeroLengthLine;
  InvalidArc;
  NotAnArc;
  FractionOutOfRange;
}

/** Domain-neutral geometry error for exact 2D line and circular-arc segments. */
class SegmentError extends Exception {
  public final kind:SegmentErrorKind;

  public function new(kind:SegmentErrorKind, message:String) {
    this.kind = kind;
    super(message);
  }
}
