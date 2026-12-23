package bimkit.core;

/** Layers in wall-local Y order. Positive Y points north for horizontal walls
    and west for vertical walls. Room boundaries run from outside toward the owner. */
struct WallLayer {
  public final layer:Layer;
  public final offset:Float;

  public static function ordered(w:Wall):Array<WallLayer> {
    final parts:Array<WallLayer> = [];
    var layers = w.assembly.layers;
    var reverse = w.face == "north" || w.face == "west";
    if (w.assembly.coreThickness > 0) {
      // Framed face lists run from the core out. Start at the outermost
      // finish, cross the core, then follow the inside courses to the room.
      final outside = layers.filter(l -> l.face == "exterior");
      outside.reverse();
      layers = outside.concat(layers.filter(l -> l.face == "")).concat(layers.filter(l -> l.face == "interior"));
      reverse = w.exteriorPositive;
    }
    var depth = 0.0;
    for (i in 0...layers.length) {
      final layer = layers[reverse ? layers.length - 1 - i : i];
      parts.push(new WallLayer(layer, depth));
      depth += layer.thickness;
    }
    return parts;
  }

  public function low(w:Wall):Float
    return w.vertical ? w.right() - offset - layer.thickness : w.bottom() + offset;

  public function volume(w:Wall, height:Float, head:Null<WallHead>):Float {
    var area = w.span() * height;
    for (o in w.openings) area -= o.cutArea();
    final start = low(w);
    return area * layer.thickness + (head == null ? 0.0 : head.bandVolume(w.vertical, start, start + layer.thickness));
  }
}
