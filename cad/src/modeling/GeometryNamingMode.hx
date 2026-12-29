package materia.cad.modeling;

import materia.cad.Shape;

/** Whether a solid's faces can be referred to (plans/TOPOLOGICAL_NAMING.md, "Two naming modes"). */
enum GeometryNamingMode {
  /** Interactive CAD parts, authored components and shapes with pickable or referenced faces: persistent names (the default). */
  Authorable;
  /**
   * Cutting tools, interference previews, stock-simulation blanks and bodies of thousands of tooth faces that nothing refers
   * to: no names, so booleans skip OCCT history and several shapes fuse in one general fuse.
   */
  DisplayOnly;
}

/** The one place a solid gives up its names: search for `DisplayOnly` to find every solid that does. */
class GeometryNamingPolicy {
  /**
   * `shape` in `mode`. Takes ownership of `shape` and returns the shape the caller then owns: `shape` itself for
   * `Authorable`; for `DisplayOnly` a copy without names (`Shape.withoutNames`), with `shape` closed, also on failure.
   */
  public static function applyToShape(shape:Shape, mode:GeometryNamingMode):Shape {
    if (mode == Authorable) return shape;
    defer shape.close();
    final bare = shape.withoutNames();
    return bare;
  }

  /** `applyToShape` for a part: takes ownership of `part` and returns the part the caller then owns. */
  public static function applyToPart(part:Part, mode:GeometryNamingMode):Part {
    if (mode == Authorable) return part;
    defer part.close();
    final bare = part.withoutNames();
    return bare;
  }

  /** The mode of a part's body: `DisplayOnly` only for one that is neither exported nor referred to. */
  public static function forBody(exported:Bool, hasReferences:Bool = false):GeometryNamingMode
    return exported || hasReferences ? Authorable : DisplayOnly;
}
