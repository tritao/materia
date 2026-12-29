package materia.drawing.dxf;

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

  public function new(public final kind:SegmentErrorKind, message:String) {
    super(message);
  }
}
