package machinekit.guarding;

/**
  A folded bellows way cover: compresses to `COMPRESSED` of its extended length plus its two end frames. Millimetres;
  the fold ratio and frame thickness are catalogue-class assumptions until a cover supplier is chosen. Bellows suit
  short gaps a steel cover cannot fold into; they want chips kept off by a wiper.
 **/
class BellowsCover {
  public static inline final COMPRESSED:Float = 0.12;
  public static inline final FRAME:Float = 10;

  public final extendedLength:Float;
  public final width:Float;
  public final height:Float;

  public function new(extendedLength:Float, width:Float, height:Float) {
    if (!(extendedLength > 0) || !(width > 0) || !(height > 0)) throw "Bellows cover needs a positive size";
    this.extendedLength = extendedLength;
    this.width = width;
    this.height = height;
  }

  public function compressed():Float return COMPRESSED * extendedLength + 2 * FRAME;

  public function covers(length:Float):Bool return length >= compressed() - 1e-9 && length <= extendedLength + 1e-9;

  /** The shortest gap a bellows covering `stroke` more than it can fold into, rounded up to 10 mm. */
  public static function shortestGap(stroke:Float):Float
    return Math.ceil((COMPRESSED * stroke + 2 * FRAME) / (1 - COMPRESSED) / 10) * 10;

  /** The bellows that extends to `longest`, if it folds into `shortest`. */
  public static function spanning(shortest:Float, longest:Float, width:Float, height:Float):Null<BellowsCover> {
    var cover = new BellowsCover(longest, width, height);
    return cover.compressed() <= shortest + 1e-9 ? cover : null;
  }
}
