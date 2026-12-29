package materia.machine.control.power;

import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;

/**
 * The modular DIN-rail housing contactors, breakers and relays share, inside their envelope box: frame with x
 * along the rail, y from the back plate (-depth / 2) to the front (+depth / 2), z up the panel from 0 to height.
 * A full-height rear body carries the 35 mm rail-clip slot; a stepped terminal shoulder with screw recesses at
 * top and bottom; and a 45 mm front window with a label recess.
 */
class DinRailDevice {
  public static inline final RAIL_WIDTH:Float = 35;
  public static inline final RAIL_DEPTH:Float = 7.5;
  public static inline final FRONT_WINDOW:Float = 45;

  /** Seen as fitted: up the panel, its front window (+Y) towards the viewer. */
  public static function view():materia.machine.component.ComponentView return materia.machine.component.ComponentView([
    0,
    0,
    1
  ],
    [0, 1, 0]);

  /** The device drawn in its frame. */
  public static function record(b:DocumentBuilder, width:Float, depth:Float, height:Float):Feature {
    if (!(width > 0)
      || !(depth > RAIL_DEPTH * 2) || !(height > RAIL_WIDTH)) {
      throw "DIN-rail device needs room for its rail slot";
    }
    final back = -depth / 2;
    final rear = depth * 0.55;
    final shoulder = depth * 0.23;
    final shoulderLow = height * 0.12;
    final shoulderHigh = height * 0.88;
    final window = Math.min(FRONT_WINDOW, height * 0.5);
    final middle = height / 2;
    final terminals = Math.max(1, Math.min(4, Math.floor(width / 9))).toInt();
    final pitch = width / terminals;
    final screw = Math.min(pitch * 0.32, 3);
    final face = back + rear + shoulder;
    final body = b.unionAll([
      b.label(b.boxBetween(-width / 2, width / 2, back, back + rear, 0, height), "Rear body"),
      b.label(b.boxBetween(-width / 2, width / 2, back + rear, face, shoulderLow, shoulderHigh), "Terminal shoulder"),
      b.label(b.boxBetween(-width / 2, width / 2, face, depth / 2, middle - window / 2, middle + window / 2), "Front")
    ]);
    final tools:Array<Feature> = [b.label(b.boxBetween(-width / 2 - 0.5, width / 2 + 0.5, back - 0.1,
      back - 0.1 + RAIL_DEPTH, middle - RAIL_WIDTH / 2,
      middle + RAIL_WIDTH / 2), "Rail slot")];
    for (index in 0...terminals) {
      final x = -width / 2 + pitch * (index + 0.5);
      for (z in [
        shoulderLow + (middle - window / 2 - shoulderLow) * 0.5,
        shoulderHigh - (shoulderHigh - middle - window / 2) * 0.5
      ]) {
        tools.push(b.cylinderAlong(Vector(x, 0, z), Vector.Y(), screw, face - shoulder * 0.45, face + 0.1));
      }
    }
    tools.push(b.boxBetween(-width * 0.35, width * 0.35, depth / 2 - 0.5, depth / 2 + 0.1, middle - window * 0.05,
      middle + window * 0.4));
    return b.label(b.cutAll(body, tools), "Rail slot, terminals and label");
  }
}
