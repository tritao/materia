package materia.cad.sheetmetal;

/** Manufacturability findings are independent of fatal graph validation. */
enum SheetCheckKind {
  FlatOverlap;
  ShortFlange;
  CutNearBend;
  MissingRelief;
  SmallRadius;
  AlongGrain;
  /** An air bend's authored radius differs from the radius its process produces. */
  ProcessRadius;
  /** The process refuses the bend on the machine: tool angle, contact or calculation range. */
  ProcessLimit;
}
