package cadkit.sketch;

class SolvedSketch {
  private final coordinates:Map<String, Array<Float>>;
  private final radii:Map<String, Float>;
  public final diagnostic:SolveDiagnostic;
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

  public function new(coordinates:Map<String, Array<Float>>, radii:Map<String, Float>, diagnostic:SolveDiagnostic,
      ?partCache:Map<String, CachedPart>, ?structures:Map<String, PartStructure>, ?freePoints:Array<String>,
      ?freeEntities:Array<String>, ?referenceValues:Map<String, Float>, ?failedPoints:Array<String>,
      ?failedEntities:Array<String>) {
    this.failedPoints = failedPoints == null ? [] : failedPoints;
    this.failedEntities = failedEntities == null ? [] : failedEntities;
    this.coordinates = coordinates;
    this.radii = radii;
    this.diagnostic = diagnostic;
    this.partCache = partCache == null ? new Map() : partCache;
    this.structures = structures == null ? new Map() : structures;
    this.freePoints = freePoints == null ? [] : freePoints;
    this.freeEntities = freeEntities == null ? [] : freeEntities;
    this.referenceValues = referenceValues == null ? new Map() : referenceValues;
  }

  /** A reference dimension's measured value: the distance or radius in the sketch's unit, or the angle in radians. */
  public function measured(id:String):Float {
    var value = referenceValues.get(id);
    if (value == null) throw "not a reference dimension: " + id;
    return value;
  }

  public function x(id:String):Float return viewPoint(id)[0];
  public function y(id:String):Float return viewPoint(id)[1];
  /** A point's coordinates without copying them, for loops that run on every pointer move: read, do not change. */
  public function viewPoint(id:String):Array<Float> {
    var value = coordinates.get(id);
    if (value == null) throw "unknown solved point: " + id;
    return value;
  }
  /** A point's coordinates without copying them, or null if absent: read, do not change. */
  public function tryViewPoint(id:String):Null<Array<Float>> return coordinates.get(id);

  public function point(id:String):Array<Float> {
    var value = tryPoint(id);
    if (value == null) throw "unknown solved point: " + id;
    return value;
  }

  public function tryPoint(id:String):Null<Array<Float>> {
    var value = coordinates.get(id);
    return value == null ? null : value.copy();
  }

  public function radius(id:String):Float {
    var value = tryRadius(id);
    if (value == null) throw "entity has no solved radius: " + id;
    return value;
  }

  public function tryRadius(id:String):Null<Float> return radii.get(id);
}
