package materia.framing;

import materia.bim.core.Building;
import std.text.StringBuilder;

/** One joint at a concrete face. World axes and millimetres. */
struct ConcreteJoint {
  public final id:String;
  public final host:String;
  public final target:String;
  public final axis:String;
  public final x:Float;
  public final y:Float;
  public final z:Float;

  public static inline final diameter = 16.0;
  public static inline final hole = 20.0;
  public static inline final embed = 100.0;
  public static inline final drill = 110.0;
  public static inline final label = "Concrete dowel 16 x 200 mm";

  public function touches(key:String):Bool return host == key || target == key;
  public function key():String return [axis, '${x}', '${y}', '${z}'].join("/");
  public function matches(other:ConcreteJoint):Bool
    return host == other.host && target == other.target && axis == other.axis && x == other.x && y == other.y
      && z == other.z;

  public static function layout(building:Building):Array<ConcreteJoint> {
    final result:Array<ConcreteJoint> = [];
    final done:Array<String> = [];
    function add(pin:ConcreteJoint):Void {
      for (other in result) {
        function clearance(axis:String):Float
          return 2 * hole + (pin.axis == axis ? drill : 0) + (other.axis == axis ? drill : 0);
        if (Math.abs(pin.x - other.x) < clearance("x") && Math.abs(pin.y - other.y) < clearance("y")
          && Math.abs(pin.z - other.z) < clearance("z")) {
          throw Exception('Conflicting drills ${pin.id} and ${other.id}');
        }
      }
      result.push(pin);
    }
    for (level in building.storeys) {
      for (spec in level.frameFixings) {
        if (spec.mode == "dowelledBeam") {
          final id = spec.target;
          if (done.contains(id)) continue;
          done.push(id);
          final b = building.beams.find(b -> b.spec.id == id) ?? throw Exception('Missing beam #$id');
          final v = b.vertical;
          if (b.span < 2 * drill + 40 || b.spec.depth < 260)
            throw Exception('Insufficient beam depth or span on #$id');
          for (key in [b.spec.start, b.spec.end]) {
            final c = building.columns.find(c -> c.id == key) ?? throw Exception('Missing column #$key');
            final width = Math.min(b.spec.width, v ? c.width : c.depth);
            if (width < 200 || c.width < 200 || c.depth < 200 || b.bottom < c.bottom + drill)
              throw Exception('Insufficient column or beam contact on #$key');
            final face = if (v)(if (c.y < b.south) b.south else b.south + b.span) else if (c.x < b.left) b.left
              else b.left + b.span;
            var index = 0;
            for (sign in [-1, 1]) {
              for (z in [b.bottom + 70, b.bottom + b.spec.depth - 130]) {
                final shift = sign * width / 4;
                add(ConcreteJoint(id + "/dowel/" + key + "/" + (++index), id, key, v ? "y" : "x",
                  v ? c.x + shift : face, v ? face : c.y + shift, z));
              }
            }
            if (result.exists(p -> p.host == key && p.axis == "z")) continue;
            final pad = building.pads.find(p -> p.column.id == key)
              ?? throw Exception('Column #$key requires a pad footing');
            index = 0;
            for (sx in [-1, 1]) {
              for (sy in [-1, 1]) {
                final x = c.x + sx * c.width / 4;
                final y = c.y + sy * c.depth / 4;
                if (!pad.parts.exists(p -> p.top == c.bottom && p.bottom <= c.bottom - drill - 30
                  && p.contains(x, y, 50))) {
                  throw Exception('No direct concrete embedment below column #$key');
                }
                add(ConcreteJoint(key + "/dowel/pad/" + (++index), key, pad.id, "z", x, y, c.bottom));
              }
            }
          }
        }
      }
    }
    return result;
  }

  public static function report(pins:Array<ConcreteJoint>):String {
    final out = StringBuilder();
    out.append("fastener,host,target,axis,x_mm,y_mm,z_mm,diameter_mm,length_mm,hole_mm,drill_each_mm\n");
    for (p in pins) {
      out.append([SteelFraming.quote(p.id), SteelFraming.quote(p.host), SteelFraming.quote(p.target), p.axis].join(",")
        + "," + [p.x, p.y, p.z, diameter, 2 * embed, hole, drill].join(",") + "\n");
    }
    return out.toString();
  }
}
