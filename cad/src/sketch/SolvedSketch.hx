package materia.cad.sketch;

/** Optional incremental cache, freedom, reference-measurement, and failure metadata for `SolvedSketch`. */
typedef SolvedSketchExtras = {
  ?partCache:Map<String, CachedPart>,
  ?structures:Map<String, PartStructure>,
  ?freePoints:Array<String>,
  ?freeEntities:Array<String>,
  ?referenceValues:Map<String, Float>,
  ?failedPoints:Array<String>,
  ?failedEntities:Array<String>
}

class SolvedSketch {
  /** Solved parts by structure, for incremental solves seeded from this one (see `CachedPart`). */
  public final partCache:Map<String, CachedPart>;
  /** Part structures (orderings, last diagnosis) by structure, reused by solves of the same structure (see `PartStructure`). */
  public final structures:Map<String, PartStructure>;
  /** Points the constraints leave free to move (one or both coordinates), for "still free" display. */
  public final freePoints:Array<String>;
  /** Entities with a free point or radius. */
  public final freeEntities:Array<String>;
  /** Each reference dimension's measured value (length unit, or radians for an angle). */
  final referenceValues:Map<String, Float>;
  /**
    Only in the partial solution of a failed solve: points and entities in a part whose constraints could not all
    be met. Their positions are where the solve stopped; everything else is solved.
   */
  public final failedPoints:Array<String>;
  public final failedEntities:Array<String>;

  public function new(private final coordinates:Map<String, Array<Float>>, private final radii:Map<String, Float>,
      public final diagnostic:SolveDiagnostic, ?extras:SolvedSketchExtras) {
    this.failedPoints = extras?.failedPoints ?? [];
    this.failedEntities = extras?.failedEntities ?? [];
    this.partCache = extras?.partCache ?? Map();
    this.structures = extras?.structures ?? Map();
    this.freePoints = extras?.freePoints ?? [];
    this.freeEntities = extras?.freeEntities ?? [];
    this.referenceValues = extras?.referenceValues ?? Map();
  }

  /** A reference dimension's measured value: the distance or radius in the sketch's unit, or the angle in radians. */
  public function measured(id:String):Float {
    final value = referenceValues.get(id);
    if (value == null) throw "not a reference dimension: " + id;
    return value;
  }

  public function x(id:String):Float return viewPoint(id)[0];
  public function y(id:String):Float return viewPoint(id)[1];
  /** A point's coordinates without copying them, for loops that run on every pointer move: read, do not change. */
  public function viewPoint(id:String):Array<Float> {
    final value = coordinates.get(id);
    if (value == null) throw "unknown solved point: " + id;
    return value;
  }
  /** A point's coordinates without copying them, or null if absent: read, do not change. */
  public function tryViewPoint(id:String):Null<Array<Float>> return coordinates.get(id);

  public function point(id:String):Array<Float> {
    final value = tryPoint(id);
    if (value == null) throw "unknown solved point: " + id;
    return value;
  }

  public function tryPoint(id:String):Null<Array<Float>> {
    final value = coordinates.get(id);
    return value?.copy();
  }

  public function radius(id:String):Float {
    final value = tryRadius(id);
    if (value == null) throw "entity has no solved radius: " + id;
    return value;
  }

  public function tryRadius(id:String):Null<Float> return radii.get(id);
}
