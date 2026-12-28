package app.session;

import haxeon.ui.host.UiHostOptions.ApplicationIconSet;
import haxeon.ui.host.UiHostOptions.WindowIcon;
import std.bytes.Bytes;

/** Small vector drawing rasterized into the executable at startup. */
class MateriaIcon {
  public static function create():ApplicationIconSet {
    return ApplicationIconSet([for (size in [16, 32, 64, 128, 256]) render(size)]);
  }

  static function render(size:Int):WindowIcon {
    final pixels = Bytes.alloc(size * size * 4);
    for (y in 0...size) {
      for (x in 0...size) {
        final px = (x + 0.5) * 64 / size - 0.5;
        final py = (y + 0.5) * 64 / size - 0.5;
        final dx = Math.max(0, Math.abs(px - 31.5) - 23.5);
        final dy = Math.max(0, Math.abs(py - 31.5) - 23.5);
        final inside = dx * dx + dy * dy <= 8 * 8;
        var color:Int = inside ? 0x172438ff : 0x00000000;
        if (inside) {
          final first = segmentDistance(px, py, 16, 45, 16, 19);
          final second = segmentDistance(px, py, 16, 19, 32, 37);
          final third = segmentDistance(px, py, 32, 37, 48, 19);
          final fourth = segmentDistance(px, py, 48, 19, 48, 45);
          if (Math.min(Math.min(first, second), Math.min(third, fourth)) <= 3) color = 0xf3f7ffff;
          if ((px - 49) * (px - 49) + (py - 13) * (py - 13) <= 16) color = 0xefa936ff;
        }
        final offset = (y * size + x) * 4;
        pixels.set(offset, color >>> 24);
        pixels.set(offset + 1, (color >>> 16) & 0xff);
        pixels.set(offset + 2, (color >>> 8) & 0xff);
        pixels.set(offset + 3, color & 0xff);
      }
    }
    return WindowIcon(size, size, size * 4, pixels);
  }

  static function segmentDistance(x:Float, y:Float, ax:Float, ay:Float, bx:Float, by:Float):Float {
    final vx = bx - ax;
    final vy = by - ay;
    final t = Math.max(0, Math.min(1, ((x - ax) * vx + (y - ay) * vy) / (vx * vx + vy * vy)));
    final dx = x - ax - t * vx;
    final dy = y - ay - t * vy;
    return Math.sqrt(dx * dx + dy * dy);
  }
}
