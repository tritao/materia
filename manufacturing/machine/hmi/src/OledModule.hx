package materia.machine.hmi;

import CadKit;
import materia.cad.modeling.Footprint;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.modeling.Vector;
import materia.cad.threads.SurfaceDetail;
import materia.cad.threads.SurfaceDetail.DisplayBinding;
import materia.cad.threads.SurfaceDetail.DisplaySpec;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentPort;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.ComponentRecipeSupport as R;
import materia.assembly.AssemblyFrames;
import std.thread.Once;

/**
 * The Waveshare 2.42 in 128x64 OLED module (SKU 25742, SSD1309), modelled from its vendor drawing and 3D model. Origin at
 * the centre of the active area on the panel's front face, +z toward the operator, x to the right and y up as seen from
 * the front. The panel's back is the glass (60.5 x 37 x 1.5, the active area 2.7 mm off its centre toward the top), the
 * circuit board sits 2.4 mm behind the glass, and the module is 4.0 mm thick over all. Behind the board are the 7-pin
 * 2.54 right-angle header, the 1.25 mm 7-pin connector, the flex-circuit connector and the flex circuit itself, which
 * folds from the glass round the board's lower edge. The board's four plain 2.5 mm holes lie under the glass and cannot be
 * used to fasten it. The module is held by a printed frame over the board's edge strip (open at the bottom for the flex
 * circuit), screwed from behind into heat-set inserts in four bosses on the plate's back just outside the corners; four
 * pegs on the frame go through the board's holes to locate it. It is wired at the 2.54 mm header's pin ends, the wires
 * leaving along +x; its seven pins are VCC, GND, DIN (SDA), CLK (SCL), CS, DC and RES, for I2C with the module's 0 ohm
 * links moved from the SPI default.
 */
class OledModule extends HmiPart {
  static final recipe = Once<ComponentType>();

  // Vendor drawing 2_42inch_oled_module-sku25742 (millimetres).
  static inline final GLASS_WIDTH:Float = 60.5;
  static inline final GLASS_HEIGHT:Float = 37.0;
  static inline final GLASS_THICKNESS:Float = 1.5;
  static inline final VIEW_WIDTH:Float = 57.01;
  static inline final VIEW_HEIGHT:Float = 29.49;
  /** The active area's centre is this far above the glass's centre. */
  static inline final ACTIVE_OFFSET:Float = 2.675;
  static inline final PCB_WIDTH:Float = 61.5;
  static inline final PCB_HEIGHT:Float = 39.5;
  static inline final PCB_THICKNESS:Float = 1.6;
  static inline final PCB_CORNER:Float = 1.25;
  /** Front of the board behind the glass's front. */
  static inline final PCB_DEPTH:Float = 4.0;
  static inline final HOLE_DX:Float = 27.75;
  static inline final HOLE_DY:Float = 16.25;
  static inline final HOLE_DIAMETER:Float = 2.7;
  static inline final BOSS_DIAMETER:Float = 6.4;
  /** Clamp bar bosses: just outside the board's edges, in the strip above the flex connector. */
  static inline final CLAMP_X:Float = 34.5;
  static inline final CLAMP_THICKNESS:Float = 2.5;
  /** The frame's rails over the board's back edge: side rails and top and bottom rails (to the opening's edge). */
  static inline final RAIL_SIDE:Float = 3.15;
  static inline final RAIL_END:Float = 4.55;
  /** The ears' rows, from the board's centre line. */
  static inline final CLAMP_ROW:Float = 17.3;
  static inline final EAR_WIDTH:Float = 4.25;
  /** The flex circuit passes through the bottom rail here (half width), and small parts under it need this relief. */
  static inline final FLEX_OPENING:Float = 8.5;
  static inline final RELIEF_FROM:Float = -24.2;
  static inline final RELIEF_TO:Float = -13.2;
  static inline final RELIEF_DEPTH:Float = 1.3;
  static inline final CLAMP_HOLE:Float = 2.7;
  /** Locating pegs through the board's upper holes: 2.4 mm in the 2.7 mm holes, ending 0.7 mm short of the glass. */
  static inline final PEG_DIAMETER:Float = 2.4;
  static inline final PEG_PAD:Float = 5.0;
  static inline final PEG_CLEARANCE:Float = 0.7;
  static inline final HEADER_PITCH:Float = 2.54;
  static inline final HEADER_PINS:Int = 7;
  /** From the header body's inboard face to the pins' ends. */
  static inline final HEADER_LENGTH:Float = 11.1;
  static inline final CONNECTOR_HEIGHT:Float = 3.4;

  static function inputs():Array<ComponentParameter> return [
    HmiPart.basisParameter("catalog"),
    R.length("panelThickness", 3),
    R.scalar("massGrams", 30, 1)
  ];

  public function new(?v:ComponentValues) {
    super("hmi-oled-module", "2.42 in 128x64 OLED module (Waveshare SKU 25742)", "ABS black", inputs(), v);
    positive(["panelThickness", "massGrams"]);
    addConnector("panel", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("header",
      Terminal,
      AssemblyFrames.alongY(headerX0() + HEADER_LENGTH, headerCentre(), boardBack() - HEADER_PITCH / 2, 1, 0, 0));
    addPort(headerPort());
    final insert = ThreadedInsert.m2_5Short();
    // The glass covers the board's own holes, so the board is held by a frame over its back, screwed into four bosses on the
    // plate's back just outside the corners.
    final bosses = [for (sx in [-1.0, 1.0]) for (sy in [-1.0, 1.0]) {
      x: sx * CLAMP_X, y: boardCentre() + sy * CLAMP_ROW,
      diameter: BOSS_DIAMETER, height: PCB_DEPTH, pilotDiameter: insert.pilotDiameter, pilotDepth: insert.pilotDepth
    }];
    // The window is the viewing area; the footprint of what is behind the plate is the module and bosses about the window's centre.
    mount({
      cutout: Rect(VIEW_WIDTH, VIEW_HEIGHT),
      keepOut: Rect(VIEW_WIDTH + 6.0, VIEW_HEIGHT + 6.0),
      holes: [],
      above: 0.0,
      behind: n("panelThickness") + PCB_DEPTH + CONNECTOR_HEIGHT,
      body: rearBody(),
      bosses: bosses
    });
    declareMass(n("massGrams") / 1000.0, Vector(0, -ACTIVE_OFFSET, -n("panelThickness") - PCB_DEPTH / 2));
  }

  /** What is behind the plate, seen from the front: the board, its flex circuit and the frame's bosses, below the window's centre. */
  static function rearBody():Footprint {
    final half = Math.max(PCB_HEIGHT / 2 + 0.5, CLAMP_ROW + BOSS_DIAMETER / 2);
    return Shifted(Rect(2 * (CLAMP_X + BOSS_DIAMETER / 2), 2 * half), 0.0, boardCentre());
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.hmi.oled-module", inputs(), v -> OledModule(v))
      .numbered(v -> "WAVESHARE-25742"));
  }
  override public function componentType():Null<ComponentType> return recipeType();

  /** The glass's centre, and the board's, below the active area's. */
  static function boardCentre():Float return -ACTIVE_OFFSET;
  /** The board's front stands this far behind the glass's back: the boss that holds it off the plate. */
  static function bossHeight():Float return PCB_DEPTH - PCB_THICKNESS;
  function glassFront():Float return -n("panelThickness");
  function boardFront():Float return glassFront() - bossHeight();
  function boardBack():Float return glassFront() - PCB_DEPTH;

  /** The printed frame, four inserts in the bosses and four screws from behind. */
  override public function hardware():Array<PanelHardware> {
    final insert = ThreadedInsert.m2_5Short();
    final screw = ButtonHeadScrew.m2_5(5.0);
    final frame = PanelSolid.recorded("DISPLAY-FRAME", "display frame", clampFrame, "PA12 nylon");
    final result:Array<PanelHardware> = [PanelHardware("frame",
      frame,
      0.0,
      boardCentre(),
      boardBack() - CLAMP_THICKNESS)];
    var i = 0;
    for (sx in [-1.0, 1.0]) {
      for (sy in [-1.0, 1.0]) {
        i++;
        final y = boardCentre() + sy * CLAMP_ROW;
        result.push(PanelHardware('insert-$i', insert, sx * CLAMP_X, y, boardBack(), true));
        result.push(PanelHardware('screw-$i', screw, sx * CLAMP_X, y, boardBack() - CLAMP_THICKNESS, true));
      }
    }
    return result;
  }

  /**
   * The frame in its own frame: its origin on the board's centre at the frame's underside; its top lies on the board's back.
   * It presses the board's edge strip (open at the bottom so the flex circuit passes, relieved over the small parts there),
   * has an ear at each corner for the screws, and four pegs that go through the board's holes and stop short of the glass,
   * which covers them. The pegs locate the board; the screws clamp it.
   */
  function clampFrame(b:DocumentBuilder):Feature {
    final halfW = PCB_WIDTH / 2;
    final halfH = PCB_HEIGHT / 2;
    // The ring: the board's outline less the opening.
    final ring = b.label(b.cutAll(box(b, PCB_WIDTH, PCB_HEIGHT, CLAMP_THICKNESS, 0.0, 0.0, 0.0),
      [box(b, PCB_WIDTH - 2 * RAIL_SIDE, PCB_HEIGHT - 2 * RAIL_END, CLAMP_THICKNESS + 2.0, 0.0, 0.0, -1.0)],
      ["opening"]), "Ring");
    final parts:Array<Feature> = [ring];
    for (sx in [-1.0, 1.0]) {
      for (sy in [-1.0, 1.0]) {
        final at = (sx < 0 ? "left " : "right ") + (sy < 0 ? "lower" : "upper");
        // An ear: a web out from the rail to a boss-sized pad around the screw.
        final webX = (halfW + CLAMP_X) / 2;
        parts.push(b.label(box(b, CLAMP_X - halfW + 1.0, EAR_WIDTH, CLAMP_THICKNESS, sx * webX, sy * CLAMP_ROW, 0.0),
          'Ear web $at'));
        parts.push(b.label(post(b, BOSS_DIAMETER / 2, 0.0, CLAMP_THICKNESS, sx * CLAMP_X, sy * CLAMP_ROW),
          'Ear pad $at'));
        // A peg through the board's hole, on a pad that fills the corner of the opening.
        parts.push(b.label(post(b, PEG_PAD / 2, 0.0, CLAMP_THICKNESS, sx * HOLE_DX, sy * HOLE_DY), 'Peg pad $at'));
        parts.push(b.label(post(b, PEG_DIAMETER / 2, CLAMP_THICKNESS, CLAMP_THICKNESS + PCB_THICKNESS + PEG_CLEARANCE,
          sx * HOLE_DX, sy * HOLE_DY), 'Peg $at'));
      }
    }
    final tools:Array<Feature> = [];
    final labels:Array<String> = [];
    for (sx in [-1.0, 1.0]) {
      for (sy in [-1.0, 1.0]) {
        tools.push(post(b, CLAMP_HOLE / 2, -1.0, CLAMP_THICKNESS + 1.0, sx * CLAMP_X, sy * CLAMP_ROW));
        labels.push("screw hole " + (sx < 0 ? "left " : "right ") + (sy < 0 ? "lower" : "upper"));
      }
    }
    // The flex circuit passes through the bottom rail; small parts under it get a shallow relief.
    tools.push(box(b, 2 * FLEX_OPENING, RAIL_END + 1.0, CLAMP_THICKNESS + 2.0, 0.0, -halfH + RAIL_END / 2 - 0.5, -1.0));
    labels.push("flex opening");
    tools.push(box(b, RELIEF_TO - RELIEF_FROM, RAIL_END + 1.0, RELIEF_DEPTH + 1.0, (RELIEF_FROM + RELIEF_TO) / 2,
      -halfH + RAIL_END / 2 - 0.5,
      CLAMP_THICKNESS - RELIEF_DEPTH));
    labels.push("parts relief");
    return b.label(b.cutAll(b.label(b.unionAll(parts), "Frame"), tools, labels),
      "Screw holes, flex opening and relief");
  }

  var driver:Null<DisplaySpec> = null;

  /**
   * Says who fills the display in a simulation: the driver `source`, the operator profile it serves and which joint feeds each of
   * its signals. Without it the glass is plain. Returns the module, for a layout to chain.
   */
  public function driven(source:String, profile:String, bindings:Array<DisplayBinding>):OledModule {
    driver = DisplaySpec(VIEW_WIDTH, VIEW_HEIGHT, source, profile, bindings, {
      offsetX: 0.0,
      offsetY: ACTIVE_OFFSET
    });
    return this;
  }

  override public function bodies():Null<Array<DeviceBodySpec>> {
    return [
      DeviceBodySpec("pcb", "OLED module circuit board", "FR4 PCB blue", pcb),
      DeviceBodySpec("glass", "OLED panel", "ABS black", glass),
      DeviceBodySpec("foam", "panel adhesive foam", "rubber", foam),
      DeviceBodySpec("fpc", "OLED flex circuit", "polyimide film", flex),
      DeviceBodySpec("zif", "flex circuit connector", "ABS grey", zif),
      DeviceBodySpec("header", "2.54 mm header body", "device housing dark", headerBody),
      DeviceBodySpec("pins", "2.54 mm header pins", "brass", headerPins, [headerPort()]),
      DeviceBodySpec("connector", "1.25 mm 7-pin connector", "ABS white", sevenPinConnector)
    ];
  }

  function pcb(b:DocumentBuilder):Feature {
    final board = b.label(b.extrude(b.roundedRectangle(PCB_WIDTH, PCB_HEIGHT, PCB_CORNER,
      plane(0.0, boardCentre(), boardBack())), PCB_THICKNESS), "Board");
    final tools:Array<Feature> = [];
    final labels:Array<String> = [];
    for (sx in [-1.0, 1.0]) {
      for (sy in [-1.0, 1.0]) {
        tools.push(post(b, HOLE_DIAMETER / 2, boardBack() - 1.0, boardBack() + PCB_THICKNESS + 1.0, sx * HOLE_DX,
          boardCentre() + sy * HOLE_DY));
        labels.push("mounting hole " + (sx < 0 ? "left " : "right ") + (sy < 0 ? "lower" : "upper"));
      }
    }
    return b.label(b.cutAll(board, tools, labels), "Mounting holes");
  }

  /** Double-sided foam strips that bond the glass to the board across the gap between them, above the flex circuit. */
  function foam(b:DocumentBuilder):Feature {
    final top = boardCentre() + GLASS_HEIGHT / 2;
    final strips:Array<Feature> = [for (k => dy in [3.0, 9.0])
      b.label(box(b, 2 * 24.0, 3.0, bossHeight() - GLASS_THICKNESS, 0.0, top - dy - 1.5, boardFront()),
      'Strip ${k + 1}')];
    return b.label(b.unionAll(strips), "Foam strips");
  }

  /** The glass; when the module is `driven`, its front face carries the display (the active area), which a simulator fills. */
  function glass(b:DocumentBuilder):Feature {
    final plain = b.label(box(b, GLASS_WIDTH, GLASS_HEIGHT, GLASS_THICKNESS, 0.0, boardCentre(),
      glassFront() - GLASS_THICKNESS), "Glass");
    final spec = driver;
    return spec == null ? plain : b.label(b.surfaceDetail(plain, "box.+z", Display(spec)), "Display");
  }

  /** The flex circuit: along the glass's back, round the board's lower edge and up its back to the connector. */
  function flex(b:DocumentBuilder):Feature {
    final w = 14.0;
    final t = 0.12;
    final gap = glassFront() - (GLASS_THICKNESS + bossHeight()) / 2;
    final rear = boardBack() - 1.2;
    final low = boardCentre() - PCB_HEIGHT / 2 - 0.3;
    final glassBottom = boardCentre() - GLASS_HEIGHT / 2;
    final zifFront = boardCentre() + zifY() - 2.6;
    return b.label(b.unionAll([
      b.label(box(b, w, glassBottom - low, t, 0.0, (glassBottom + low) / 2, gap - t / 2), "Behind the glass"),
      b.label(box(b, w, t, gap - rear + t, 0.0, low - t / 2, rear - t / 2), "Round the edge"),
      b.label(box(b, w, zifFront - low, t, 0.0, (zifFront + low) / 2, rear - t / 2), "Up the back")
    ]), "Flex circuit");
  }

  /** The flex connector's centre above the board's centre. */
  static function zifY():Float return 12.35;

  function zif(b:DocumentBuilder):Feature return b.label(box(b, 16.1, 5.2, 2.25, 0.0, boardCentre() + zifY(),
    boardBack() - 2.25), "Flex connector");

  /** Right-angle header: its 2.54 mm body stands inboard, the pins run out toward the board's edge. */
  static function headerCentre():Float return boardCentre() - 1.5;
  static function headerX0():Float return 16.09;

  function headerBody(b:DocumentBuilder):Feature return b.label(box(b, HEADER_PITCH, HEADER_PITCH * HEADER_PINS,
    HEADER_PITCH,
    headerX0() + HEADER_PITCH / 2, headerCentre(), boardBack() - HEADER_PITCH), "Header body");

  /** The module's I2C and power, on the header's seven pins. On the device, and on its header pins when it is expanded. */
  function headerPort():ComponentPort return {
    name: "header",
    kind: Signal,
    role: Consumer,
    iface: Plug("2.54-header", HEADER_PINS),
    required: true,
    connector: "header"
  };

  function headerPins(b:DocumentBuilder):Feature {
    final length = HEADER_LENGTH - HEADER_PITCH;
    final pins:Array<Feature> =
      [for (i in 0...HEADER_PINS) b.label(box(b, length, 0.64, 0.64, headerX0() + HEADER_PITCH + length / 2,
      headerCentre() + (i - (HEADER_PINS - 1) / 2) * HEADER_PITCH, boardBack() - HEADER_PITCH / 2 - 0.32),
      'Pin ${i + 1}')];
    return b.label(b.unionAll(pins), "Header pins");
  }

  /** The 1.25 mm connector, open toward the board's left edge, with a slot for the mating housing. */
  function sevenPinConnector(b:DocumentBuilder):Feature {
    final body = b.label(box(b, 5.2, 14.01, CONNECTOR_HEIGHT, -24.15, boardCentre() + 0.5,
      boardBack() - CONNECTOR_HEIGHT), "Connector body");
    return b.label(b.cutAll(body, [box(b, 3.5, 10.5, 2.2, -24.15 - 1.3, boardCentre() + 0.5, boardBack() - 2.8)],
      ["mating slot"]), "Mating slot");
  }

  /** A `w` x `h` x `d` box centred on (x, y) from z0. */
  static function box(b:DocumentBuilder, w:Float, h:Float, d:Float, x:Float, y:Float, z0:Float):Feature
    return b.boxBetween(x - w / 2, x + w / 2, y - h / 2, y + h / 2, z0, z0 + d);

  /** A cylinder of radius `r` up Z through (x, y), from z0 to z1. */
  static function post(b:DocumentBuilder, r:Float, z0:Float, z1:Float, x:Float, y:Float):Feature
    return b.cylinderAlong(Vector(x, y, 0), Vector.Z(), r, z0, z1);

  /** The XY plane through (x, y, z). */
  static function plane(x:Float, y:Float, z:Float):materia.cad.modeling.Plane
    return materia.cad.modeling.Plane(Vector(x, y, z), Vector.X(), Vector.Z());
}
