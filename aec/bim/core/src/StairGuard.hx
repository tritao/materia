package materia.bim.core;

/** Tile the slab-side rim of the union. Occupied cells and the exit never receive a guard. */
class StairGuard {
  public static function edges(holes:Array<FootprintPart>, exit:FootprintPart, t:Int):Array<FootprintPart> {
    final xs = [exit.x, exit.east()];
    final ys = [exit.y, exit.north()];
    for (p in holes) {
      for (v in [p.x - t, p.x, p.east(), p.east() + t]) {
        if (!xs.contains(v)) xs.push(v);
      }
      for (v in [p.y - t, p.y, p.north(), p.north() + t]) {
        if (!ys.contains(v)) ys.push(v);
      }
    }
    xs.sort((a, b) -> std.Comparison.compare(a, b));
    ys.sort((a, b) -> std.Comparison.compare(a, b));
    final runs:Array<FootprintPart> = [];
    for (j in 1...ys.length) {
      final y = ys[j - 1];
      final h = ys[j] - y;
      var start = -1;
      for (i in 1...xs.length) {
        final x = xs[i - 1];
        final cell = FootprintPart(exit.id, x, y, xs[i] - x, h);
        final rim = !exit.overlaps(cell) && !holes.exists(p -> p.overlaps(cell))
          && holes.exists(p -> x < p.east() + t && xs[i] > p.x - t && y < p.north() + t && ys[j] > p.y - t);
        if (rim && start < 0) start = i - 1;
        if (start >= 0 && (!rim || i == xs.length - 1)) {
          final left = xs[start];
          final width = (rim ? xs[i] : x) - left;
          final last = runs.find(p -> p.north() == y && p.x == left && p.width == width);
          if (last != null) runs.remove(last);
          final bottom = last?.y ?? y;
          runs.push(FootprintPart(exit.id, left, bottom, width, ys[j] - bottom));
          start = -1;
        }
      }
    }
    return runs;
  }
}
