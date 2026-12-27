package machinekit.guarding;

/**
  A telescopic steel way cover: `sections` nested boxes of `sectionLength`, each `step` smaller than the one it slides
  in. It covers lengths from its compressed length (the sections stacked, each end wall `wall` thick) to its extended
  length (every section still overlapping the next by `overlap`). Millimetres; the section rule and the nesting step
  are catalogue-class assumptions until a cover supplier is chosen.
 **/
class TelescopicCover {
  /** Section end walls, stacked when compressed. */
  public static inline final WALL:Float = 12;
  /** Each section nests this much smaller across, so a cover stands this much taller per section. */
  public static inline final STEP:Float = 8;
  /** What each section keeps inside the next at full extension. */
  public static inline final OVERLAP:Float = 30;

  public final sections:Int;
  public final sectionLength:Float;
  public final width:Float;
  public final height:Float;

  public function new(sections:Int, sectionLength:Float, width:Float, height:Float) {
    if (sections < 1 || !(sectionLength > OVERLAP) || !(width > 0) || !(height > 0))
      throw "Telescopic cover needs a section longer than its overlap and a positive cross-section";
    this.sections = sections;
    this.sectionLength = sectionLength;
    this.width = width;
    this.height = height;
  }

  public function compressed():Float return sectionLength + (sections - 1) * WALL;

  public function extended():Float return sections * sectionLength - (sections - 1) * OVERLAP;

  /** Height of the nest, the outer section's: the inner ones step down inside it. */
  public function stackHeight():Float return height + (sections - 1) * STEP;

  public function covers(length:Float):Bool return length >= compressed() - 1e-9 && length <= extended() + 1e-9;

  /**
    The cover with fewest sections that spans `shortest` to `longest`: each section as long as the compressed length
    allows. Null when no section count up to `maxSections` reaches.
   **/
  public static function spanning(shortest:Float, longest:Float, width:Float, height:Float,
      maxSections:Int = 12):Null<TelescopicCover> {
    if (!(longest > shortest) || !(shortest > 0)) throw "A way cover spans a positive, growing length";
    for (n in 1...maxSections + 1) {
      var section = shortest - (n - 1) * WALL;
      if (section <= OVERLAP) break;
      var cover = new TelescopicCover(n, section, width, height);
      if (cover.extended() >= longest - 1e-9) return cover;
    }
    return null;
  }

  /** The shortest compressed length a steel cover reaching `longest` needs: what its gap would have to open to. */
  public static function shortestFor(longest:Float, maxSections:Int = 12):Float {
    var best = Math.POSITIVE_INFINITY;
    for (n in 1...maxSections + 1) {
      // n sections reaching `longest`: section = (longest + (n - 1) overlap) / n.
      var section = (longest + (n - 1) * OVERLAP) / n;
      if (section <= OVERLAP) break;
      best = Math.min(best, section + (n - 1) * WALL);
    }
    return best;
  }
}
