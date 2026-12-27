package drawingkit.dxf;

import drawingkit.dxf.Segment;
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
  public function bounds():DrawingBounds2 {
    var result = new DrawingBounds2();
    for (entity in entityData) {
      switch (entity) {
        case Curve(_, segment):
          for (point in segment.extrema()) result.include(point.x, point.y);
        case Label(_, position, height, value):
          if (!Math.isFinite(height) || height <= 0) throw "Drawing text height must be positive millimetres";
          result.include(position.x, position.y - height * 0.25);
          result.include(position.x + textWidth(height, value), position.y + height);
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

}
