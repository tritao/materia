package materia.process.work;

import materia.process.path.Toolpath;
import materia.spatial.Vec2;

/** A planned dig cycle's `Toolpath`, plus the sweep to apply to a `HeightMap` once it executes. */
class DigCyclePlan {
  /** Cutting-edge path used by the engaged toolpath, inset from trench walls. */
  public final cuttingEdgeFrom:Vec2;
  public final cuttingEdgeTo:Vec2;

  public function new(public final toolpath:Toolpath,
      public final sweepFrom:Vec2,
      public final sweepTo:Vec2,
      public final sweepHalfWidth:Float,
      public final sweepEdgeHeight:Float,
      ?cuttingEdgeFrom:Vec2,
      ?cuttingEdgeTo:Vec2) {
    this.cuttingEdgeFrom = cuttingEdgeFrom ?? sweepFrom;
    this.cuttingEdgeTo = cuttingEdgeTo ?? sweepTo;
  }
}
