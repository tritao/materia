package processkit.work;


import processkit.path.Toolpath;
import spatialkit.Vec2;

/** A planned dig cycle's `Toolpath`, plus the sweep to apply to a `HeightMap` once it executes. */
class DigCyclePlan {
  public final toolpath:Toolpath;
  public final sweepFrom:Vec2;
  public final sweepTo:Vec2;
  public final sweepHalfWidth:Float;
  public final sweepEdgeHeight:Float;
  /** Cutting-edge path used by the engaged toolpath, inset from trench walls. */
  public final cuttingEdgeFrom:Vec2;
  public final cuttingEdgeTo:Vec2;

  public function new(toolpath:Toolpath,
      sweepFrom:Vec2,
      sweepTo:Vec2,
      sweepHalfWidth:Float,
      sweepEdgeHeight:Float,
      ?cuttingEdgeFrom:Vec2,
      ?cuttingEdgeTo:Vec2) {
    this.toolpath = toolpath;
    this.sweepFrom = sweepFrom;
    this.sweepTo = sweepTo;
    this.sweepHalfWidth = sweepHalfWidth;
    this.sweepEdgeHeight = sweepEdgeHeight;
    this.cuttingEdgeFrom = cuttingEdgeFrom == null ? sweepFrom : cuttingEdgeFrom;
    this.cuttingEdgeTo = cuttingEdgeTo == null ? sweepTo : cuttingEdgeTo;
  }
}
