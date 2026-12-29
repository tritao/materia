package materia.framing;

import materia.bim.core.Building;
import std.text.StringBuilder;

/** Intersections of axis-aligned deck courses with the raft, in world mm.
    Courses may slope along one axis. CSV bounds include the full vertical extent. */
class DeckRaftReview {
  // Average positive part of a linear function over a unit interval.
  static function positive(a:Float, b:Float):Float {
    if (a >= 0 && b >= 0) return (a + b) / 2;
    if (a <= 0 && b <= 0) return 0;
    final peak = Math.max(a, b);
    return peak * peak / (2 * Math.abs(a - b));
  }

  public static function csv(building:Building):String {
    final raft = building.raft ?? throw Exception("Expected a raft");
    if (raft.polygon != null) throw Exception("Deck review requires a rectangular-course raft");
    final out = StringBuilder();
    out.append("deck,part,wall,west_mm,south_mm,east_mm,north_mm,bottom_mm,top_mm,overlap_m3,status\n");
    for (level in building.storeys) {
      for (deck in level.decks) {
        for (p in deck.parts) {
          if (!p.floor) continue;
          final a = p.path[0];
          final b = p.path[2];
          final other = p.bottom + p.rise(b.x, b.y);
          final low = Math.min(p.bottom, other);
          final high = Math.max(p.bottom, other) + p.height;
          var volume = 0.0;
          for (box in raft.parts) {
            final x = Math.max(a.x, box.west);
            final y = Math.max(a.y, box.south);
            final endX = Math.min(b.x, box.east);
            final endY = Math.min(b.y, box.north);
            if (x >= endX || y >= endY || low >= box.top || high <= box.bottom) continue;
            final left = p.bottom + p.rise(x, y);
            final right = p.bottom + p.rise(endX, endY);
            function below(z:Float):Float return positive(z - left, z - right)
              - positive(z - left - p.height, z - right - p.height);
            volume += (endX - x) * (endY - y) * Math.max(0, below(box.top) - below(box.bottom));
          }
          final state = volume > 0 ? "INTERSECTION" : "CLEAR";
          out.append('${deck.id},${p.id},${deck.wall},${a.x},${a.y},${b.x},${b.y},$low,$high,${volume/1e9},$state\n');
        }
      }
    }
    return out.toString();
  }
}
