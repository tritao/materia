package materia.cad.threads;

import materia.cad.modeling.StrokeText;
import std.bytes.Bytes;
/** A generated image with every mip level, largest first, RGBA8. */
class DetailImage {

  public function new(public final width:Int, public final height:Int, public final mips:Int,
      public final pixels:Bytes) {}
}

/**
 * Cosmetic textures for surface details on a face of revolution (see `SurfaceDetail`): a tangent-space normal map or a colour
 * map, with explicit mip levels whose normals keep their mean length for specular antialiasing, like `ThreadTexture`.
 * u runs round the face from its reference direction (counter-clockwise about the axis), v along it from its start.
 */
class DetailTexture {
  public static inline final KNURL_SIZE:Int = 64;
  public static inline final SCALE_WIDTH:Int = 2048;
  public static inline final SCALE_HEIGHT:Int = 128;
  /** Fractions of the surface line, from its start: where the ticks begin, how far each length reaches, where numbers sit. */
  public static inline final TICK_START:Float = 0.06;
  public static inline final TICK_LONG:Float = 0.36;
  public static inline final TICK_MEDIUM:Float = 0.28;
  public static inline final TICK_SHORT:Float = 0.2;
  public static inline final NUMBER_BASELINE:Float = 0.46;
  public static inline final NUMBER_HEIGHT:Float = 2.4;
  /** Half the width of a tick and of a numeral stroke, millimetres. */
  public static inline final TICK_HALF_WIDTH:Float = 0.11;
  public static inline final STROKE_HALF_WIDTH:Float = 0.12;

  /**
   * Straight knurling: one tooth across the image, repeated `teeth` times round the face by the mapping. `radius` and `depth`
   * are millimetres and set how steep the flanks are (a triangular tooth).
   */
  public static function knurl(teeth:Int, depth:Float, radius:Float, normal:Bool):DetailImage {
    final size = KNURL_SIZE;
    final pitch = 2 * Math.PI * radius / teeth;
    final slope = pitch > 0 ? 2 * depth / pitch : 0.0;
    final base = Bytes.alloc(size * size * 4);
    for (y in 0...size) {
      for (x in 0...size) {
        final t = (x + 0.5) / size;
        final height = Math.abs(2 * t - 1);
        final sign = t < 0.5 ? -1.0 : 1.0;
        final offset = (y * size + x) * 4;
        if (normal) {
          final nx = -sign * slope;
          final nz = 1.0;
          final length = Math.sqrt(nx * nx + nz * nz);
          base.set(offset, channel(nx / length));
          base.set(offset + 1, channel(0.0));
          base.set(offset + 2, channel(nz / length));
        } else {
          final color = Math.round(255 * (0.88 + 0.12 * height));
          base.set(offset, color);
          base.set(offset + 1, color);
          base.set(offset + 2, color);
        }
        base.set(offset + 3, 255);
      }
    }
    return mipChain(base, size, size, normal);
  }

  /**
   * A graduated scale: `divisions` marks round the face, long every tenth, medium every fifth and short between, in the
   * outer part of the surface line, with every `every`-th mark numbered above them. `radius` and `radiusEnd` are the face's
   * radius at its start and far end and `slant` its length along the surface, all millimetres, so marks keep their size.
   */
  public static function graduation(divisions:Int,
      every:Int, radius:Float, radiusEnd:Float, slant:Float, normal:Bool):DetailImage {
    final width = SCALE_WIDTH;
    final height = SCALE_HEIGHT;
    final ink = [for (_ in 0...width * height) 0.0];
    final canvas:InkCanvas = {ink: ink, width: width, height: height};
    final perMmV = height / slant;
    function perMmU(v:Float):Float return width / (2 * Math.PI * (radius + (radiusEnd - radius) * v));
    for (k in 0...divisions) {
      final reach = if (k % 10 == 0) TICK_LONG else if (k % 5 == 0) TICK_MEDIUM else TICK_SHORT;
      final x = k / divisions * width;
      final halfWidth = Math.max(0.7, TICK_HALF_WIDTH * perMmU(0.2));
      stroke(canvas, x, TICK_START * height, x, reach * height, halfWidth);
    }
    if (every > 0) {
      var k = 0;
      while (k < divisions) {
        final text = '$k';
        final scale = NUMBER_HEIGHT / StrokeText.CELL_HEIGHT;
        final total = StrokeText.width(text, NUMBER_HEIGHT);
        final u = perMmU(NUMBER_BASELINE);
        final centre = k / divisions * width;
        final baseV = NUMBER_BASELINE * height;
        final halfWidth = Math.max(0.7, STROKE_HALF_WIDTH * u);
        var index = -1;
        for (idx in text.indices()) {
          index++;
          final strokes = StrokeText.strokes(text.slice(idx, text.indexAfter(idx)));
          if (strokes == null) continue;
          final left = index * (StrokeText.CELL_WIDTH + StrokeText.GAP) * scale - total / 2;
          for (points in strokes) {
            for (i in 0...(points.length / 2).toInt() - 1) {
              stroke(canvas,
                centre + (left + points[2 * i] * scale) * u,
                baseV + points[2 * i + 1] * scale * perMmV,
                centre + (left + points[2 * i + 2] * scale) * u,
                baseV + points[2 * i + 3] * scale * perMmV,
                halfWidth);
            }
          }
        }
        k += every;
      }
    }
    final base = Bytes.alloc(width * height * 4);
    for (y in 0...height) {
      for (x in 0...width) {
        final offset = (y * width + x) * 4;
        if (normal) {
          // Engraved: the surface falls where there is ink, so its slope follows the ink's gradient.
          final left = ink[y * width + (x + width - 1) % width];
          final right = ink[y * width + (x + 1) % width];
          final up = ink[Math.max(0,
            y - 1).toInt() * width + x];
          final down = ink[Math.min(height - 1, y + 1).toInt() * width + x];
          final nx = (right - left) * 0.8;
          final ny = (down - up) * 0.8;
          final length = Math.sqrt(nx * nx + ny * ny + 1.0);
          base.set(offset, channel(nx / length));
          base.set(offset + 1, channel(ny / length));
          base.set(offset + 2, channel(1.0 / length));
        } else {
          final color = Math.round(255 * (1.0 - 0.82 * ink[y * width + x]));
          base.set(offset, color);
          base.set(offset + 1, color);
          base.set(offset + 2, color);
        }
        base.set(offset + 3, 255);
      }
    }
    return mipChain(base, width, height, normal);
  }

  /** Draws a capsule from (x0, y0) to (x1, y1) of half width `half` texels into `canvas.ink`, wrapping round in x. */
  static function stroke(canvas:InkCanvas, x0:Float, y0:Float, x1:Float, y1:Float, half:Float):Void {
    final width = canvas.width;
    final height = canvas.height;
    final ink = canvas.ink;
    final minX = Math.floor(Math.min(x0, x1) - half - 1);
    final maxX = Math.ceil(Math.max(x0, x1) + half + 1);
    final minY = Math.max(0, Math.floor(Math.min(y0, y1) - half - 1)).toInt();
    final maxY = Math.min(height - 1, Math.ceil(Math.max(y0, y1) + half + 1)).toInt();
    final dx = x1 - x0;
    final dy = y1 - y0;
    final length2 = dx * dx + dy * dy;
    for (y in minY...maxY + 1) {
      for (x in minX...maxX + 1) {
        final px = x + 0.5 - x0;
        final py = y + 0.5 - y0;
        final t = length2 < 1e-12 ? 0.0 : Math.max(0.0, Math.min(1.0, (px * dx + py * dy) / length2));
        final ex = px - t * dx;
        final ey = py - t * dy;
        final coverage = Math.max(0.0, Math.min(1.0, 0.5 + half - Math.sqrt(ex * ex + ey * ey)));
        if (coverage <= 0) continue;
        final index = y * width + (((x % width) + width) % width);
        if (coverage > ink[index]) ink[index] = coverage;
      }
    }
  }

  static function channel(value:Float):Int return Math.round((value * 0.5 + 0.5) * 255);

  /** Every mip level below `base`, each half the size (at least one texel) of the last, appended after it. */
  public static function mipChain(base:Bytes, width:Int, height:Int, normal:Bool):DetailImage {
    final levels:Array<{w:Int, h:Int, offset:Int}> = [{w: width, h: height, offset: 0}];
    var total = width * height * 4;
    var w = width;
    var h = height;
    while (w > 1 || h > 1) {
      w = Math.max(1, w / 2).toInt();
      h = Math.max(1, h / 2).toInt();
      levels.push({w: w, h: h, offset: total});
      total += w * h * 4;
    }
    final result = Bytes.alloc(total);
    result.blit(0, base, 0, width * height * 4);
    for (level in 1...levels.length) {
      final source = levels[level - 1];
      final target = levels[level];
      for (y in 0...target.h) {
        for (x in 0...target.w) {
          final value = [0.0, 0.0, 0.0];
          var samples = 0;
          for (dy in 0...2) {
            for (dx in 0...2) {
              final sx = Math.min(source.w - 1, x * 2 + dx).toInt();
              final sy = Math.min(source.h - 1, y * 2 + dy).toInt();
              final at = source.offset + (sy * source.w + sx) * 4;
              samples++;
              for (axis in 0...3) {
                value[axis] += normal
                  ? result.get(at + axis) / 127.5 - 1 : result.get(at + axis) * 1.0;
              }
            }
          }
          final out = target.offset + (y * target.w + x) * 4;
          // The mean vector is kept, with the variance of the finer levels, so the shader can filter roughness from its length.
          for (axis in 0...3) {
            result.set(out + axis,
              normal ? channel(value[axis] / samples) : Math.round(value[axis] / samples));
          }
          result.set(out + 3, 255);
        }
      }
    }
    return DetailImage(width, height, levels.length, result);
  }
}

private typedef InkCanvas = {
  ink:Array<Float>,
  width:Int,
  height:Int
}
