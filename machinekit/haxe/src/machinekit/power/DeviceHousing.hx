package machinekit.power;

import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import cadkit.parametric.recording.Outline;
import machinekit.component.ComponentView;

/** What a panel module carries: heat-sink fins on its front, screw terminals along its top end, vent slots. */
typedef PanelModuleOptions = {
  @:optional var fins:Int;
  @:optional var terminals:Int;
  @:optional var vents:Bool;
}

/** What a standing enclosure carries: a door or a keypad on its front, rear fins, side louvres, feet. */
typedef EnclosureOptions = {
  @:optional var door:Bool;
  @:optional var keypad:Bool;
  @:optional var fins:Int;
  @:optional var louvres:Bool;
  @:optional var feet:Bool;
}

/**
 * Housings of purchased electrical equipment, each inside its envelope box, so preview detail never moves
 * clearances or masses (they come from `EffectiveDensities` or the envelope). Two frames:
 *
 * - **Panel module** (drives, supplies, I/O modules): x across (`width`, centred), y up the panel (`height`,
 *   centred), z out of the mounting plate from 0 to `depth`.
 * - **Standing enclosure** (VFDs, controllers): x across (`width`, centred), y through it (`depth`, centred, front
 *   at -y), z up from 0 to `height`.
 */
class DeviceHousing {
  /** A panel module seen from its front: +Y up, its face (+Z) towards the viewer. */
  public static function panelView():ComponentView return new ComponentView([0, 1, 0], [0, 0, 1]);

  /** The envelope of either frame: `x` by `y` centred, from z = 0 up to `z`. */
  public static function envelope(b:DocumentBuilder, x:Float, y:Float, z:Float):Feature
    return b.label(b.boxBetween(-x / 2, x / 2, -y / 2, y / 2, 0, z), "Envelope");

  /**
	 * A panel module: a base plate on the mounting face, a body with chamfered front edges, and on its front either
	 * a heat-sink of `fins` ribs running up the panel or a cover with `vents` slots; `terminals` screw terminals sit
	 * in a stepped-down strip along its top end.
	 */
  public static function panelModule(b:DocumentBuilder, width:Float, height:Float, depth:Float,
      ?options:PanelModuleOptions):Feature {
    if (!(width > 0) || !(height > 0) || !(depth > 0)) throw "Panel module needs a positive envelope";
    var fins = options == null || options.fins == null ? 0 : options.fins;
    var terminals = options == null || options.terminals == null ? 0 : options.terminals;
    var vents = options != null && options.vents == true;
    var plate = Math.min(depth * 0.12, 3.0), inset = Math.min(width, height) * 0.03, c = Math.min(width, depth) * 0.06;
    var strip = terminals > 0 ? Math.min(height * 0.18, 14.0) : 0.0, step = depth * 0.35;
    var top = height / 2 - strip,
      w = width - 2 * inset,
      front = fins > 0 ? depth * 0.7 : depth,
      bottom = -height / 2 + inset;
    // The body's section across the module (x) and out of the plate (sketch y = +Z), run down the panel from its top.
    var section = new Outline(-w / 2, plate).line(w / 2, plate).line(w / 2, front - c).line(w / 2 - c,
      front).line(-w / 2 + c, front)
      .line(-w / 2, front - c).close();
    var pieces:Array<Feature> = [
      b.label(b.boxBetween(-width / 2, width / 2, -height / 2, height / 2, 0, plate), "Base plate"),
      b.label(section.extruded(b, new Plane(new Vector(0, top, 0), Vector.X(), new Vector(0, -1, 0)), top - bottom),
        "Body")
    ];
    if (terminals > 0) pieces.push(b.label(b.boxBetween(-w / 2, w / 2, top, top + strip - inset, 0, depth - step),
      "Terminal strip"));
    if (fins > 0) {
      var pitch = w / fins, rib = Math.max(0.8, pitch * 0.35);
      for (index in 0...fins) {
        var x = -w / 2 + pitch * (index + 0.5);
        pieces.push(b.boxBetween(x - rib / 2, x + rib / 2, bottom, top, front - 0.01, depth));
      }
    }
    var tools:Array<Feature> = [];
    if (terminals > 0) {
      var pitch = w / terminals, screw = Math.min(pitch * 0.32, 2.5), face = depth - step;
      for (index in 0...terminals)
        tools.push(b.cylinderAlong(new Vector(-w / 2 + pitch * (index + 0.5), top + (strip - inset) / 2, 0), Vector.Z(),
          screw, face - 2, face + 0.1));
    }
    if (vents && fins == 0) {
      var rows = Std.int(Math.max(1, Math.min(6, (top + height / 2) / 12))), slot = Math.min(w * 0.6, 60.0);
      for (row in 0...rows) {
        var y = bottom + (top - bottom) * (row + 1) / (rows + 1);
        tools.push(b.boxBetween(-slot / 2, slot / 2, y - 0.8, y + 0.8, front - 0.5, front + 0.1));
      }
    }
    var body = b.unionAll(pieces);
    return tools.length == 0 ? body : b.label(b.cutAll(body, tools), "Terminals and vents");
  }

  /**
	 * A standing enclosure: a body on optional feet, a front door with its seam and handle or a recessed keypad and
	 * display, side louvres, and `fins` heat-sink ribs across its back.
	 */
  public static function enclosure(b:DocumentBuilder, width:Float, depth:Float, height:Float,
      ?options:EnclosureOptions):Feature {
    if (!(width > 0) || !(depth > 0) || !(height > 0)) throw "Enclosure needs a positive envelope";
    var door = options != null && options.door == true, keypad = options != null && options.keypad == true;
    var louvres = options != null && options.louvres == true, feet = options != null && options.feet == true;
    var fins = options == null || options.fins == null ? 0 : options.fins;
    var foot = feet ? Math.min(height * 0.04, 25.0) : 0.0, finDepth = fins > 0 ? Math.min(depth * 0.18, 30.0) : 0.0;
    var front = -depth / 2, back = depth / 2 - finDepth, c = Math.min(width, depth) * 0.02, tall = height - foot;
    // With a door, the body's face sits 1.5 mm behind the envelope front so the handle stays inside it.
    var face = door ? front + 1.5 : front;
    var plan = new Outline(-width / 2 + c, face).line(width / 2 - c, face).line(width / 2, face + c).line(width / 2,
      back).line(-width / 2, back)
      .line(-width / 2, face + c).close();
    var pieces:Array<Feature> =
      [b.label(plan.extruded(b, new Plane(new Vector(0, 0, foot), Vector.X(), Vector.Z()), tall), "Body")];
    if (feet) for (x in [-1.0, 1.0]) for (y in [-1.0, 1.0]) pieces.push(b.cylinderAlong(new Vector(x * width * 0.38,
      y * (back - front) * 0.38 + (front + back) / 2, 0), Vector.Z(), Math.min(width, depth) * 0.06, 0, foot + 0.01));
    if (fins > 0) {
      var pitch = width * 0.9 / fins, rib = Math.max(1.0, pitch * 0.3);
      for (index in 0...fins) {
        var x = -width * 0.45 + pitch * (index + 0.5);
        pieces.push(b.boxBetween(x - rib / 2, x + rib / 2, back - 0.01, back + finDepth, foot + tall * 0.1,
          foot + tall * 0.9));
      }
    }
    if (door) {
      var handle = Math.min(width * 0.04, 20.0), x = width * 0.36;
      pieces.push(b.label(b.boxBetween(x - handle / 2, x + handle / 2, front, face + 0.01, foot + tall * 0.45,
        foot + tall * 0.63), "Handle"));
    }
    var tools:Array<Feature> = [];
    var inner = foot + tall * 0.04;
    if (door) {
      // The door seam: a 1 mm groove round the door, 0.8 mm deep.
      var dw = width * 0.92, dh = tall * 0.92, z0 = foot + tall * 0.04, depthIn = 0.8;
      for (strip in [
        {x: 0.0, z: z0, w: dw, h: 1.0},
        {x: 0.0, z: z0 + dh - 1, w: dw, h: 1.0},
        {x: -dw / 2 + 0.5, z: z0, w: 1.0, h: dh},
        {x: dw / 2 - 0.5, z: z0, w: 1.0, h: dh}
      ]) tools.push(b.boxBetween(strip.x - strip.w / 2, strip.x + strip.w / 2, face - 0.1, face + depthIn, strip.z,
        strip.z + strip.h));
    }
    if (keypad) {
      var kw = Math.min(width * 0.45, 70.0), kh = Math.min(tall * 0.22, 90.0), kz = foot + tall * 0.62;
      tools.push(b.boxBetween(-kw / 2, kw / 2, front - 0.1, front + 1.9, kz, kz + kh));
      tools.push(b.boxBetween(-kw * 0.4, kw * 0.4, front + 1.8, front + 2.8, kz + kh * 0.62, kz + kh * 0.92));
    }
    if (louvres) {
      var rows = Std.int(Math.max(2, Math.min(8, tall * 0.3 / 10))),
        slot = Math.min((back - front) * 0.5, 80.0),
        y = (front + back) / 2;
      for (side in [-1.0, 1.0]) for (row in 0...rows) {
        var x = side * (width / 2 - 0.5), z = inner + row * 7.0;
        tools.push(b.boxBetween(x - 0.6, x + 0.6, y - slot / 2, y + slot / 2, z, z + 2.5));
      }
    }
    var body = b.unionAll(pieces);
    return tools.length == 0 ? body : b.label(b.cutAll(body, tools), "Seams, keypad and louvres");
  }

  /**
	 * An aluminium-housed braking resistor: a finned extrusion along y on a base with slotted mounting tabs at both
	 * ends, and a cable gland boss. Frame x across (`width`, centred), y along (`length`, centred), z up from 0.
	 */
  public static function finnedResistor(b:DocumentBuilder, width:Float, length:Float, height:Float):Feature {
    if (!(width > 0) || !(length > 0) || !(height > 0)) throw "Resistor needs a positive envelope";
    var base = height * 0.15,
      core = width * 0.55,
      fins = 6,
      tab = Math.min(length * 0.1, 20.0),
      body = length - 2 * tab;
    var pieces:Array<Feature> = [
      b.label(b.boxBetween(-width / 2, width / 2, -length / 2, length / 2, 0, base), "Base"),
      b.label(b.boxBetween(-core / 2, core / 2, -body / 2, body / 2, 0, height * 0.75), "Core")
    ];
    var pitch = width / fins, rib = Math.max(0.8, pitch * 0.3);
    for (index in 0...fins) {
      var x = -width / 2 + pitch * (index + 0.5);
      pieces.push(b.boxBetween(x - rib / 2, x + rib / 2, -body / 2, body / 2, 0, height - 0.01));
    }
    var slot = Math.min(width * 0.2, 6.0);
    return b.label(b.cutAll(b.unionAll(pieces), [for (end in [-1.0, 1.0]) {
      var y = end * (length / 2 - tab / 2);
      b.boxBetween(-slot / 2, slot / 2, y - tab * 0.3, y + tab * 0.3, -0.1, base + 0.1);
    }]), "Mounting slots");
  }
}
