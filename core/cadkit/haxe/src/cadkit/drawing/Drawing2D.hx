package cadkit.drawing;

import cadkit.modeling.Vector;
import cadkit.sheetmetal.FlatPattern;
import cadkit.sheetmetal.Segment;
import cadkit.sheetmetal.SheetBounds;
import spatialkit.Vec2;
import std.collections.ReadonlyArray;

/** Format-independent exact drawing data; exporting never changes the sheet. */
class Drawing2D {
  final entityData:Array<DrawingEntity>;

  public function new(entities:ReadonlyArray<DrawingEntity>) {
    entityData = entities.copy();
  }

  public function entities():ReadonlyArray<DrawingEntity> {
    return entityData;
  }

  /** Geometry and explicitly sized annotation extents, with no native query. */
  public function bounds():SheetBounds {
    var result = new SheetBounds();
    for (entity in entityData) {
      switch (entity) {
        case Curve(_, segment):
          for (point in segment.extrema()) result.include(new Vector(point.x, point.y));
        case Label(_, position, height, value):
          if (!Math.isFinite(height) || height <= 0) throw "Drawing text height must be positive millimetres";
          result.include(new Vector(position.x, position.y - height * 0.25));
          result.include(new Vector(position.x + textWidth(height, value), position.y + height));
      }
    }
    return result;
  }

  public static function textWidth(height:Float, value:String):Float {
    return height * 0.6 * value.codePointCount();
  }

  public static function layerName(layer:DrawingLayer):String {
    return switch (layer) {
      case Outline:
        "OUTLINE";
      case BendUp:
        "BEND_UP";
      case BendDown:
        "BEND_DOWN";
      case Etch:
        "ETCH";
      case Text:
        "TEXT";
      case Process(name):
        if (name == null) throw "Invalid drawing process layer";
        final bytes = name.utf8Bytes();
        if (bytes.length == 0 || bytes.length > 31) throw "Invalid drawing process layer";
        for (i in 0...bytes.length) {
          final c = bytes.get(i);
          if (!((c >= "A".code && c <= "Z".code) || (c >= "a".code && c <= "z".code)
            || (c >= "0".code && c <= "9".code) || c == "_".code || c == "-".code)) {
            throw "Invalid drawing process layer";
          }
        }
        final first = bytes.get(0);
        if (!((first >= "A".code && first <= "Z".code) || (first >= "a".code && first <= "z".code)
          || first == "_".code)) {
          throw "Invalid drawing process layer NCName";
        }
        if ((switch name.toUpperCase() {
          case "OUTLINE" | "ETCH" | "TEXT" | "BEND_UP" | "BEND_DOWN": true;
          default: false;
        })) {
          throw "Reserved drawing process layer";
        }
        name;
    };
  }

  public static function layers():Array<DrawingLayer> {
    return [Outline, BendUp, BendDown, Etch, Text];
  }

  /** Existing sheet layers plus named layers actually used by this drawing. */
  public function usedLayers():Array<DrawingLayer> {
    var result = layers(), names = [for (layer in result) layerName(layer)];
    for (entity in entityData) {
      var layer = switch entity {
        case Curve(owner, _):
          owner;
        case Label(owner, _, _, _):
          owner;
      };
      var name = layerName(layer);
      var folded = name.toUpperCase();
      for (existing in names) {
        if (existing.toUpperCase() == folded
          && existing != name) {
          throw "Case-insensitive drawing layer collision";
        }
      }
      if (!names.contains(name)) {
        names.push(name);
        result.push(layer);
      }
    }
    return result;
  }

  public static function of(flat:FlatPattern):Drawing2D {
    var entities:Array<DrawingEntity> = [];
    for (region in flat.regions()) {
      for (loop in region.loops()) {
        for (segment in loop) {
          entities.push(Curve(Outline,
            segment));
        }
      }
    }
    for (bend in flat.bends()) {
      var layer = bend.up() ? DrawingLayer.BendUp : DrawingLayer.BendDown;
      for (line in bend.lines()) entities.push(Curve(layer, line));
      var lines = bend.lines();
      if (lines.length > 0) {
        entities.push(Label(Text,
          lines[0].point(0.5),
          2.5,
          "B" + bend.id + " " + (bend.up() ? "UP" : "DOWN") + " " + Math.abs(bend.angle) * 180 / Math.PI + " deg"));
      }
    }
    if (flat.material.grainAngle != null) {
      var bounds = flat.bounds();
      var length = Math.min(20, (bounds.maxX - bounds.minX) / 3);
      var x = bounds.minX + length / 2;
      var y = bounds.minY + length / 2;
      var tip = new Vec2(x + length, y);
      entities.push(Curve(Etch, Segment.line(new Vec2(x, y), tip)));
      entities.push(Curve(Etch, Segment.line(tip, new Vec2(tip.x - length / 4, tip.y + length / 8))));
      entities.push(Curve(Etch, Segment.line(tip, new Vec2(tip.x - length / 4, tip.y - length / 8))));
      entities.push(Label(Text, new Vec2(x, y + length / 4), 2.5, "GRAIN"));
    }
    return new Drawing2D(entities);
  }
}
