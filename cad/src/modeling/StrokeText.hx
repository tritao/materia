package materia.cad.modeling;

import std.collections.ReadonlyArray;
import std.collections.ReadonlyMap;
import std.thread.Once;

/** Optional 2D placement, mirroring, and rotation for `StrokeText.solid`. */
typedef StrokeTextPlacement = {
  ?mirror:Bool,
  ?x:Float,
  ?y:Float,
  ?rotation:Float
}

/**
 * Raised or engraved lettering as a solid, from a plain stroke font: capital letters, digits and a few signs, each drawn
 * as polylines on a 4 x 6 grid and swept to a stroke width with round joins. Meant for labels on printed and moulded parts
 * (terminal names, key legends), where the text is read in a few millimetres.
 */
class StrokeText {
  public static inline final CELL_WIDTH:Float = 4.0;
  public static inline final CELL_HEIGHT:Float = 6.0;
  public static inline final GAP:Float = 1.5;
  static final font = Once<ReadonlyMap<String, ReadonlyArray<ReadonlyArray<Float>>>>();

  /** Each glyph as strokes of `x,y` points separated by spaces, strokes separated by a slash. */
  static final source:ReadonlyMap<String, String> = [
    "A" => "0,0 2,6 4,0 / 0.8,2.4 3.2,2.4",
    "B" => "0,0 0,6 / 0,6 2.6,6 3.6,5.2 3.6,3.9 2.6,3.1 0,3.1 / 2.6,3.1 3.8,2.3 3.8,0.9 2.8,0 0,0",
    "C" => "4,5 3,6 1,6 0,5 0,1 1,0 3,0 4,1",
    "D" => "0,0 0,6 / 0,6 2.5,6 4,4.5 4,1.5 2.5,0 0,0",
    "E" => "4,6 0,6 0,0 4,0 / 0,3 3,3",
    "F" => "4,6 0,6 0,0 / 0,3 3,3",
    "G" => "4,5 3,6 1,6 0,5 0,1 1,0 3,0 4,1 4,3 2.2,3",
    "H" => "0,0 0,6 / 4,0 4,6 / 0,3 4,3",
    "I" => "1,6 3,6 / 2,6 2,0 / 1,0 3,0",
    "J" => "4,6 4,1 3,0 1,0 0,1",
    "K" => "0,0 0,6 / 4,6 0,2.5 / 1.4,3.6 4,0",
    "L" => "0,6 0,0 4,0",
    "M" => "0,0 0,6 2,3 4,6 4,0",
    "N" => "0,0 0,6 4,0 4,6",
    "O" => "2,0 1,0 0,1 0,5 1,6 2,6 / 2,6 3,6 4,5 4,1 3,0 2,0",
    "P" => "0,0 0,6 / 0,6 3,6 4,5 4,4 3,3 0,3",
    "Q" => "2,0 1,0 0,1 0,5 1,6 2,6 / 2,6 3,6 4,5 4,1 3,0 2,0 / 2.5,1.5 4,0",
    "R" => "0,0 0,6 / 0,6 3,6 4,5 4,4 3,3 0,3 / 2,3 4,0",
    "S" => "4,5 3,6 1,6 0,5 0,4 1,3 3,3 4,2 4,1 3,0 1,0 0,1",
    "T" => "0,6 4,6 / 2,6 2,0",
    "U" => "0,6 0,1 1,0 3,0 4,1 4,6",
    "V" => "0,6 2,0 4,6",
    "W" => "0,6 1,0 2,3 3,0 4,6",
    "X" => "0,6 4,0 / 4,6 0,0",
    "Y" => "0,6 2,3 4,6 / 2,3 2,0",
    "Z" => "0,6 4,6 0,0 4,0",
    "0" => "2,0 1,0 0,1 0,5 1,6 2,6 / 2,6 3,6 4,5 4,1 3,0 2,0",
    "1" => "1,5 2,6 2,0 / 1,0 3,0",
    "2" => "0,5 1,6 3,6 4,5 4,4 0,0 4,0",
    "3" => "0,5 1,6 3,6 4,5 4,4 3,3 1.5,3 / 3,3 4,2 4,1 3,0 1,0 0,1",
    "4" => "3,0 3,6 / 3,6 0,2 4,2",
    "5" => "4,6 0,6 0,3.2 3,3.5 4,2.5 4,1 3,0 1,0 0,1",
    "6" => "3.5,6 1,6 0,5 0,1 1,0 3,0 4,1 4,2.5 3,3.5 / 3,3.5 0.4,3.2",
    "7" => "0,6 4,6 1.5,0",
    "8" => "2,3 1,3 0,4 0,5 1,6 2,6 / 2,6 3,6 4,5 4,4 3,3 2,3 / 2,3 1,3 0,2 0,1 1,0 2,0 / 2,0 3,0 4,1 4,2 3,3 2,3",
    "9" => "0.5,0 3,0 4,1 4,5 3,6 1,6 0,5 0,3.5 1,2.5 / 1,2.5 3.6,2.8",
    "-" => "0.5,3 3.5,3",
    "+" => "0.5,3 3.5,3 / 2,1.5 2,4.5",
    "." => "2,0 2,0.01",
    "/" => "0,0 4,6"
  ];

  static function glyphs():ReadonlyMap<String, ReadonlyArray<ReadonlyArray<Float>>> return font.get(parseGlyphs);

  static function parseGlyphs():ReadonlyMap<String, ReadonlyArray<ReadonlyArray<Float>>> {
    final parsed:Map<String, ReadonlyArray<ReadonlyArray<Float>>> = [];
    for (name => text in source) {
      final strokes:Array<ReadonlyArray<Float>> = [];
      for (stroke in text.split("/")) {
        final numbers:Array<Float> = [];
        for (point in stroke.trim().split(" ")) {
          final pair = point.split(",");
          numbers.push(Float.parse(pair[0].trim()).unwrapOr(Float.NaN));
          numbers.push(Float.parse(pair[1].trim()).unwrapOr(Float.NaN));
        }
        strokes.push(numbers);
      }
      parsed.set(name, strokes);
    }
    return parsed;
  }

  /** The strokes of one character as flat x, y pairs on the 4 x 6 grid, or null when the font has none. */
  public static function strokes(character:String):Null<ReadonlyArray<ReadonlyArray<Float>>> return glyphs()
    .get(character.toUpperCase());

  /** The text's width when its letters are `height` tall. */
  public static function width(text:String, height:Float):Float {
    final n = text.codePointCount();
    return n == 0 ? 0.0 : (n * CELL_WIDTH + (n - 1) * GAP) * height / CELL_HEIGHT;
  }

  /**
   * The text as a solid from z0 to z1: its baseline on y = 0, centred on x = 0, letters `height` tall drawn with strokes
   * `stroke` wide. `placement.mirror` flips it left to right, for lettering read from the other side of a part.
   * `placement.rotation` (radians, counter-clockwise) turns it about its own origin and `placement.x`, `placement.y`
   * then move that origin. Each stroke is one mitred polygon, so a few letters are a handful of solids to fuse.
   */
  public static function solid(text:String,
      height:Float,
      stroke:Float,
      z0:Float,
      z1:Float,
      ?placement:StrokeTextPlacement):Part {
    final mirror = placement?.mirror ?? false;
    final placeX = placement?.x ?? 0.0;
    final placeY = placement?.y ?? 0.0;
    final rotation = placement?.rotation ?? 0.0;
    if (!(height > 0)
      || !(stroke > 0) || !(z1 > z0) || text == "") {
      throw "Text needs a height, a stroke, a depth and characters";
    }
    final scale = height / CELL_HEIGHT;
    final half = stroke / 2;
    final total = width(text, height);
    final pieces:Array<Part> = [];
    try {
      var index = -1;
      for (idx in text.indices()) {
        index++;
        final ch = text.slice(idx, text.indexAfter(idx));
        final strokes = glyphs().get(ch.toUpperCase());
        if (strokes == null) {
          if (ch == " ") continue;
          throw 'No stroke glyph for "$ch"';
        }
        final left = index * (CELL_WIDTH + GAP) * scale - total / 2;
        final glyph:Array<Part> = [];
        defer {
          for (piece in glyph) piece.close();
        }
        for (line in strokes) {
          final points = [for (i in 0...(line.length / 2).toInt()) Vector(left + line[2 * i] * scale,
            line[2 * i + 1] * scale)];
          var outline = strokeOutline(points, half);
          if (mirror) {
            outline = [for (point in outline) Vector(-point.x, point.y)];
            outline.reverse();
          }
          if (rotation != 0.0 || placeX != 0.0 || placeY != 0.0) {
            final c = Math.cos(rotation);
            final d = Math.sin(rotation);
            outline = [for (point in outline) Vector(placeX + point.x * c - point.y * d,
              placeY + point.x * d + point.y * c)];
          }
          // Each stroke is named by its character and stroke, so the lettering's faces keep apart.
          final prism = Part.prism(outline, z0, z1);
          defer prism.close();
          glyph.push(prism.named('char${index + 1}.stroke${strokes.indexOf(line) + 1}'));
        }
        // A glyph's strokes overlap where they join: fused and refined, its top and bottom are one face each.
        if (glyph.length > 1) glyph.push(Part.fuseAll(glyph));
        pieces.push(glyph[glyph.length - 1].refined());
      }
      final result = pieces.length == 1 ? pieces[0] : Part.fuseAll(pieces);
      if (pieces.length > 1) {
        for (piece in pieces) piece.close();
      }
      return result;
    } catch (error:Exception) {
      for (piece in pieces) piece.close();
      throw error;
    }
  }

  /**
   * The outline of a polyline thickened to `half` each side, counter-clockwise: the left offsets forward and the right ones
   * back, with mitred corners (clamped at three half-widths so a sharp turn does not spike).
   */
  static function strokeOutline(points:Array<Vector>, half:Float):Array<Vector> {
    final count = points.length;
    final normals:Array<Vector> = [];
    for (i in 0...count - 1) {
      final dx = points[i + 1].x - points[i].x;
      final dy = points[i + 1].y - points[i].y;
      final length = Math.sqrt(dx * dx + dy * dy);
      normals.push(length < 1e-9 ? Vector(0, 1) : Vector(-dy / length, dx / length));
    }
    final offsets:Array<Vector> = [];
    for (i in 0...count) {
      if (i == 0) offsets.push(Vector(normals[0].x * half, normals[0].y * half));
      else if (i == count - 1) {
        offsets.push(Vector(normals[count - 2].x * half, normals[count - 2].y * half));
      }
      else {
        final a = normals[i - 1];
        final b = normals[i];
        final dot = a.x * b.x + a.y * b.y;
        final scaleMiter = half / Math.max(1.0 + dot, 1e-6);
        var mx = (a.x + b.x) * scaleMiter;
        var my = (a.y + b.y) * scaleMiter;
        final size = Math.sqrt(mx * mx + my * my);
        if (size > 3 * half) {
          mx *= 3 * half / size;
          my *= 3 * half / size;
        }
        offsets.push(Vector(mx, my));
      }
    }
    final outline:Array<Vector> = [for (i in 0...count) Vector(points[i].x + offsets[i].x,
      points[i].y + offsets[i].y)];
    for (i in 0...count) {
      final k = count - 1 - i;
      outline.push(Vector(points[k].x - offsets[k].x, points[k].y - offsets[k].y));
    }
    return outline;
  }
}
