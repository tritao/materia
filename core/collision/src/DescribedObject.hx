package materia.collision;

import materia.spatial.Transform3;

/** Optional metadata for a described collision object. */
typedef DescribedObjectOptions = {
  ?inflation:Float,
  ?source:String,
  ?member:String,
  ?tool:Bool
}

/**
 * A shape of a `CollisionDescription` on a body (-1: the world), at an
 * offset in the body's frame, with its inflation and what it approximates
 * (`source`, e.g. "primitive", "hull", "enclosing hull", "surface mesh",
 * "decomposed piece"), for the report's assumptions (CL-D8).
 */
class DescribedObject {
  public final inflation:Float;
  public final source:String;
  /** Physical source member shared by all of its convex pieces; never inferred from the display name. */
  public final member:String;
  /** Tool identity is independent of margin classes and carrier ownership. */
  public final tool:Bool;

  public function new(public final name:String,
      public final body:Int,
      public final offset:Transform3,
      public final geometry:CollisionGeometry,
      ?options:DescribedObjectOptions) {
    this.inflation = options?.inflation ?? 0.0;
    this.source = options?.source ?? "primitive";
    this.member = options?.member ?? name;
    this.tool = options?.tool ?? false;
  }
}
