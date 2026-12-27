package materia.assembly;

import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;

/** A part's physical properties as the CAD producer resolved them: mass, inertia and its convex collision hull. */
typedef AssemblyPhysicalPart = {
  var id:String;
  var materialId:String;
  var volume:Float;
  var centerOfMass:Array<Float>;
  var inertia:Array<Float>;
  var density:Float;
  /** Resolved part mass in kg; absent only for geometry-only callers. */
  @:optional var physicalMassKg:Float;
  /** Centroidal inertia in kg m², row-major, when the CAD producer resolved it. */
  @:optional var physicalInertiaKgM2:Array<Float>;
  /** Declared component mass must survive later material edits. */
  @:optional var physicalMassDeclared:Bool;
  /** Bounded convex support hull, flattened XYZ triples in CAD units. */
  @:optional var collisionHull:Array<Float>;
  @:optional var collisionWarning:String;
  @:optional var collisionErrorRatio:Float;
}

typedef AssemblyPhysicalData = {
  var metresPerUnit:Float;
  var parts:Array<AssemblyPhysicalPart>;
}

class AssemblyPhysical {
  /**
   * An occurrence's convex collision pieces, in CAD units in its component's frame: the component's
   * authored pieces when it has them, else the part's measured hull, else none. Everything that
   * collides an assembly's parts (simulation, clearance, the editor) takes them from here.
   */
  public static function collisionPieces(occurrence:String,
      component:AssemblyComponentDefinition,
      part:Null<AssemblyPhysicalPart>):Array<Array<Float>> {
    final pieces = component.collisionHulls ?? (if (part != null
      && part.collisionHull != null) [part.collisionHull] else []);
    for (hull in pieces) {
      if (hull.length < 12 || hull.length > 64 * 3
        || hull.length % 3 != 0) {
        throw 'Assembly occurrence "$occurrence" has an invalid collision hull';
      }
      for (value in hull) {
        if (!Math.isFinite(value))
          throw 'Assembly occurrence "$occurrence" has a non-finite collision hull';
      }
    }
    return pieces;
  }
}
