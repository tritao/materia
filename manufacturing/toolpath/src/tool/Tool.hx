package materia.toolpath.tool;

typedef ToolOptions = {
  ?nominalDiameter:Float,
  ?flutes:Int
}

/** Declared cutter dimensions in metres, with an optional exact shape. */
class Tool {
  /** Flute length assumed for a tool with neither a shape nor a length. */
  public static inline final DEFAULT_FLUTE_LENGTH = 0.05;

  /** Declared reach in metres; unknown values never qualify panel CAM. */
  public final fluteLength:Null<Float>;

  public final stickOut:Null<Float>;
  public final nominalDiameter:Float;

  /** The tool's shape; null when only its diameter is known. */
  public final cutter:Null<CutterProfile>;
  /** Cutting edges around the tool; zero when unknown. */
  public final flutes:Int;

  public function new(public final number:Int,
      public final length:Float,
      public final diameter:Float,
      ?cutter:CutterProfile,
      ?fluteLength:Float,
      ?stickOut:Float,
      ?options:ToolOptions) {
    final nominalDiameter = options?.nominalDiameter;
    final flutes = options?.flutes ?? 0;
    if (number < 0 || !Math.isFinite(length) || !Math.isFinite(diameter) || diameter < 0.0
      || flutes < 0) {
      throw "CNC tool needs a non-negative number, finite dimensions and a flute count";
    }
    if (cutter != null && Math.abs(cutter.cuttingDiameter() - diameter) > 1e-9 * Math.max(1.0,
      diameter)) {
      throw 'CNC tool $number diameter does not match its cutter shape';
    }
    this.cutter = cutter;
    this.flutes = flutes;
    for (value in [fluteLength, stickOut, nominalDiameter]) {
      if (value != null
        && (!Math.isFinite(value) || value <= 0)) {
        throw "Invalid declared tool reach/nominal diameter";
      }
    }
    if (fluteLength != null && stickOut != null && fluteLength > stickOut) throw "Tool flutes exceed stick-out";
    this.fluteLength = fluteLength;
    this.stickOut = stickOut;
    this.nominalDiameter = nominalDiameter ?? diameter;
  }

  /** A tool whose diameter comes from its shape. */
  public static function shaped(number:Int, length:Float, cutter:CutterProfile,
      flutes:Int = 0):Tool return Tool(number,
    length,
    cutter.cuttingDiameter(),
    cutter,
    null,
    null,
    {flutes: flutes});

  /**
    The shape to simulate. Without an explicit shape this is a flat end mill
    of the declared diameter whose flutes run the whole tool length (or
    `DEFAULT_FLUTE_LENGTH` when no length is known), so it removes material
    but never reports shank or holder collisions.
   **/
  public function profile():CutterProfile {
    if (cutter != null) return cutter;
    if (diameter <= 0.0) throw 'CNC tool $number has no diameter or cutter shape';
    return CutterProfile.flat(diameter,
      fluteLength ?? (if (length > 0.0) length else DEFAULT_FLUTE_LENGTH));
  }

  /** The same tool with a different stored length. */
  public function withLength(length:Float):Tool return Tool(number,
    length,
    diameter,
    cutter,
    fluteLength,
    stickOut,
    {nominalDiameter: nominalDiameter, flutes: flutes});
}
