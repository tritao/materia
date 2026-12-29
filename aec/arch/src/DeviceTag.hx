package materia.arch;

/** A device label in paper millimetres. Neighbours on one wall stack instead of hiding each other. */
struct DeviceTag {
  public static final width = 9.0;
  public static final height = 4.2;

  public final x:Float;
  public final y:Float;
  public final anchorY:Float;
  public final text:String;
  public final color:String;

  /** The nearest free position straight above or below the device. */
  public static function place(placed:Array<DeviceTag>, x:Float, anchorY:Float, text:String,
      color:String):DeviceTag {
    final step = height + 0.3;
    var y = anchorY;
    // Each placed tag can block at most two steps, so this many tries always reaches a free one.
    for (i in 0...2 * placed.length + 1) {
      y = anchorY + (i % 2 == 0 ? -1 : 1) * Math.ceil(i / 2) * step;
      if (!placed.exists(t -> Math.abs(t.x - x) < width && Math.abs(t.y - y) < height)) break;
    }
    return DeviceTag(x, y, anchorY, text, color);
  }
}
