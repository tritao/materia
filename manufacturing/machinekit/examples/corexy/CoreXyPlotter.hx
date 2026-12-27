import machinekit.assembly.AxisBuilder;
import machinekit.assembly.Transmission;
import machinekit.component.ComponentDetail;
import machinekit.component.ConnectorRole;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import machinekit.motion.LinearRail;
import machinekit.motion.LinearRailBlock;
import machinekit.motion.MotorDriver;
import machinekit.motion.NemaStepper;
import machinekit.motion.PowerSupply;
import machinekit.transmission.TimingBelt;
import machinekit.transmission.TimingBelt.BeltWrap;
import machinekit.transmission.TimingBeltProfile;
import machinekit.transmission.TimingPulley;
import materia.assembly.AssemblyFrames;

/** A rectangular plate or block standing on its base (z=0), centred on its origin. */
class PlotterBlock extends MachineComponent {
  public final width:Float;
  public final depth:Float;
  public final height:Float;

  public function new(drawing:String, width:Float, depth:Float, height:Float, material:String, name:String) {
    if (!(width > 0) || !(depth > 0) || !(height > 0)) throw "Plotter block needs positive dimensions";
    super('${name.toUpperCase()}-${Dimension.format(width)}x${Dimension.format(depth)}x${Dimension.format(height)}',
      name,
      material,
      true);
    this.width = width;
    this.depth = depth;
    this.height = height;
    declareDrawingNumber(drawing);
    addFacet(new machinekit.component.ProcurementIntent(Make("CNC machining")));
    addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }

  override public function revisionFingerprint():Null<String> {
    if (drawingNumber == null) return null;
    return machinekit.component.BomRevision.fingerprint([
      drawingNumber,
      materialSpec(),
      machinekit.component.ComponentNumberKey.encode(width),
      machinekit.component.ComponentNumberKey.encode(depth),
      machinekit.component.ComponentNumberKey.encode(height)
    ].join("|"), 1);
  }
  override public function hasGeometry():Bool return true;

  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature>
    return b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, height), "Block");
}

/** A round pin standing on its base (z=0): an idler's axle, or the pen, whose `tip` is the pin's far end. */
class PlotterPin extends MachineComponent {
  public final diameter:Float;
  public final length:Float;

  public function new(drawing:Null<String>, diameter:Float, length:Float, name:String, material:String = "steel",
      notSupplied:Bool = false) {
    if (!(diameter > 0) || !(length > 0)) throw "Plotter pin needs a positive diameter and length";
    super('${name.toUpperCase().split(" ").join("-")}-D${Dimension.format(diameter)}-L${Dimension.format(length)}',
      name,
      material,
      true);
    this.diameter = diameter;
    this.length = length;
    if (drawing != null) declareDrawingNumber(drawing);
    addFacet(new machinekit.component.ProcurementIntent(notSupplied ? NotSupplied : Make("turning")));
    addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("tip", ConnectorRole.Axis, AssemblyFrames.axial(0, 0, 0));
  }

  override public function revisionFingerprint():Null<String> {
    return machinekit.component.BomRevision.fingerprint([
      drawingNumber ?? "PlotterPin",
      materialSpec(),
      machinekit.component.ComponentNumberKey.encode(diameter),
      machinekit.component.ComponentNumberKey.encode(length)
    ].join("|"), 1);
  }
  override public function hasGeometry():Bool return true;

  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature>
    return b.label(b.cylinderZ(diameter / 2, 0, length), "Pin");
}

/** One axis's range of travel, in millimetres, and where it starts. */
typedef PlotterAxisSpec = machinekit.assembly.AxisBuilder.AxisSpec;

/**
 * A small CoreXY pen plotter: the head moves along X on a gantry that moves along Y, and both
 * motors sit on the frame. Joints `x` and `y` are prismatic and read in millimetres from the middle of
 * the bed, so the pen is over the bed's centre at (0, 0).
 *
 * Two belts, each one loop of five pulleys, close through the carriage, which clamps their gantry
 * strands. They sit on two levels, belt A above belt B. Belt A's driving pulley is on the rear right,
 * belt B's on the rear left (each stepper's shaft carries it), and each belt turns four idlers:
 * two on the frame (a front corner and the rear corner of the other side) and two on the gantry's ends.
 *
 * A pulley turns with the belt that runs round it. The belt moves as far as the carriage travels along
 * the gantry strand, and as far as the gantry's end idler is from the frame idler, in the sense
 * of its heading. That makes the motor pulleys (angles in radians, pitch radius `R`):
 *
 *     motor A = (x - y) / R        motor B = (x + y) / R
 *
 * A frame idler turns with its belt like its motor does, so it follows both axes; a gantry end idler
 * sees only the carriage moving along the gantry, so follows `x` alone. Each is one coupling per
 * leader, written from the belts' geometry (`TimingBelt.strands()` and `BeltWrap.side`).
 *
 * The belts are drawn at their home position. The bed's travel stays clear of the rear corners.
 */
class CoreXyPlotter extends AxisBuilder {
  public static inline final RAIL:String = "MGN12C";
  public static inline final BASE_WIDTH:Float = 300;
  public static inline final BASE_DEPTH:Float = 260;
  public static inline final BASE_TOP:Float = 8;
  /** GT2 belts, 20-tooth pulleys: pitch radius 6.366 mm. */
  public static inline final TEETH:Int = 20;
  public static inline final BELT_WIDTH:Float = 6;
  /** Motor columns (the rear motors and the front idlers) at x = ±COLUMN_X, and the rear and front idlers at y = ±CORNER_Y. */
  public static inline final COLUMN_X:Float = 100;
  public static inline final CORNER_Y:Float = 90;
  /** The idler of the other belt next to each rear motor, this far in from the motor's column. */
  public static inline final INNER_X:Float = 66;
  /** The Y rails, outside the motors. */
  public static inline final RAIL_X:Float = 135;
  public static inline final RAIL_LENGTH:Float = 200;
  /** Supply of the stepper drivers, as on most desktop machines. */
  public static inline final SUPPLY_VOLTS:Float = 24;
  /** Jerk of each axis, mm/s³: about 0.07 s to X's full acceleration. The motors state no torque slew to derive it from. */
  public static inline final AXIS_JERK:Float = 1.0e6;
  /** Pen tip height above the bed's top at (0, 0), set by the pen's length. */
  public static inline final PEN_BASE:Float = 14;

  public final motor:NemaStepper;
  public final specs:Array<PlotterAxisSpec> = [
    {id: "x", lower: -35, upper: 35, initial: 0},
    {id: "y", lower: -35, upper: 35, initial: 0}
  ];
  /** Pitch radius of the pulleys, in millimetres. */
  public final pulleyRadius:Float;
  /** Pulley bottoms (z) of belts A and B. */
  public final levelA:Float;
  public final levelB:Float;

  public function new() {
    super();
    motor = NemaStepper.frame(17);
    var shaft = motor.variant.shaftLength;
    pulleyRadius = TimingPulley.profileDimensions(GT2).pitch * TEETH / (2 * Math.PI);
    var up = [0.0, 0, 1], alongY = [0.0, 1, 0], front = [0.0, -1, 0], alongX = [1.0, 0, 0];
    var railSpec = LinearRailBlock.metric(RAIL).spec;
    var motorFace = BASE_TOP + motor.bodyLength;
    levelA = motorFace + shaft - BELT_WIDTH - 1;
    levelB = levelA - BELT_WIDTH - 1;
    var R = pulleyRadius;
    group("Frame");

    place("base",
      new PlotterBlock("PLOTTER-BASE", BASE_WIDTH, BASE_DEPTH, BASE_TOP, "aluminium 6061", "Base plate"),
      AssemblyFrames.translation(0, 0, 0));
    var railTop = BASE_TOP + railSpec.railHeight;
    var blockTop = BASE_TOP + railSpec.blockHeight;
    for (side in [-1, 1]) {
      var name = side < 0 ? "Left" : "Right";
      attach('railY$name',
        LinearRail.metric(RAIL, RAIL_LENGTH),
        AxisBuilder.orient(side * RAIL_X, -RAIL_LENGTH / 2, railTop, up, alongY),
        "base");
    }

    // The belts' loops in their plane, with the gantry's idlers at y = 0, where the gantry starts.
    var beltA = new TimingBelt(GT2,
      BELT_WIDTH,
      [
        new BeltWrap(-INNER_X, 0, R, 1),
        new BeltWrap(COLUMN_X - 2 * R, -2 * R, R, -1),
        new BeltWrap(COLUMN_X, -CORNER_Y, R, 1),
        new BeltWrap(COLUMN_X, CORNER_Y, R, 1),
        new BeltWrap(-INNER_X, CORNER_Y, R, 1)
      ]);
    var beltB = new TimingBelt(GT2,
      BELT_WIDTH,
      [
        new BeltWrap(INNER_X, 0, R, -1),
        new BeltWrap(-(COLUMN_X - 2 * R), -2 * R, R, 1),
        new BeltWrap(-COLUMN_X, -CORNER_Y, R, -1),
        new BeltWrap(-COLUMN_X, CORNER_Y, R, -1),
        new BeltWrap(INNER_X, CORNER_Y, R, -1)
      ]);
    group("XY motion");
    attach("beltA", beltA, AssemblyFrames.translation(0, 0, levelA), "base");
    attach("beltB", beltB, AssemblyFrames.translation(0, 0, levelB), "base");

    // Motors on the frame, one belt each, the shaft carrying the belt's driving pulley.
    attach("motorA", motor, AxisBuilder.orient(COLUMN_X, CORNER_Y, motorFace, [0.0, 1, 0], up), "base");
    attach("motorB",
      NemaStepper.frame(17), AxisBuilder.orient(-COLUMN_X, CORNER_Y, motorFace, [0.0, 1, 0], up), "base");
    var pinLength = levelA + BELT_WIDTH + 2 - BASE_TOP;
    var wraps = [beltA.wraps(), beltB.wraps()];
    var beltIds = ["A", "B"], belts = [beltA, beltB], levels = [levelA, levelB];
    // Wrap 0 and 1 of each belt are the gantry's idlers, 2 the front idler, 3 the driving pulley, 4 the rear idler.
    var frameWraps = [[2, 3, 4], [2, 3, 4]];
    for (b in 0...2) {
      var letter = beltIds[b], belt = belts[b], level = levels[b], loop = wraps[b];
      // Frame pulleys: the driving one on its motor's shaft, the idlers on pins stood on the base.
      for (w in frameWraps[b]) {
        var wrap = loop[w];
        var id = w == 3 ? 'pulley$letter' : 'idler$letter${w == 2 ? "Front" : "Rear"}';
        var pose = AssemblyFrames.translation(wrap.x, wrap.y, level);
        var parent = 'motor$letter';
        if (w != 3) {
          parent = '${id}Pin';
          attach(parent,
            new PlotterPin("PLOTTER-FRAME-IDLER-PIN", motor.variant.shaftDiameter, pinLength, "Idler pin"),
            AssemblyFrames.translation(wrap.x, wrap.y, BASE_TOP),
            "base");
        }
        hang(id, beltPulley(), pose, parent);
        turnCoreXyPulley(id, parent, 'belt$letter', belt, wrap, true, w == 3);
      }
    }

    // Gantry: a bracket on each rail block carrying the idlers of both belts at that end, and the crossbar
    // between them. Only the left block's joint is the axis: the right block is bolted to the gantry.
    var ySpec = specs[1], xSpec = specs[0];
    var bracketBase = blockTop;
    slide(ySpec,
      "railYLeft",
      "blockYLeft",
      LinearRailBlock.metric(RAIL),
      AxisBuilder.orient(-RAIL_X, 0, railTop, up, alongY),
      {x: 0, y: 1, z: 0});
    attach("bracketLeft",
      new PlotterBlock("PLOTTER-GANTRY-BRACKET", 80, 36, 6, "aluminium 6061", "Gantry bracket"),
      AssemblyFrames.translation(-95, 0, bracketBase),
      "blockYLeft");
    var barHeight = 20.0;
    attach("crossbar",
      new PlotterBlock("PLOTTER-GANTRY-CROSSBAR", 190, 20, barHeight, "aluminium 6061", "Gantry crossbar"),
      AssemblyFrames.translation(0, 20, bracketBase),
      "bracketLeft");
    attach("bracketRight",
      new PlotterBlock("PLOTTER-GANTRY-BRACKET", 80, 36, 6, "aluminium 6061", "Gantry bracket"),
      AssemblyFrames.translation(95, 0, bracketBase),
      "crossbar");
    attach("blockYRight",
      LinearRailBlock.metric(RAIL),
      AxisBuilder.orient(RAIL_X, 0, railTop, up, alongY),
      "bracketRight");
    for (b in 0...2) {
      var letter = beltIds[b], loop = wraps[b], level = levels[b];
      for (w in 0...2) {
        var wrap = loop[w];
        var id = 'idler$letter${w == 0 ? "Start" : "End"}';
        var pin = '${id}Pin';
        attach(pin,
          new PlotterPin("PLOTTER-GANTRY-IDLER-PIN", motor.variant.shaftDiameter,
          pinLength - (bracketBase + 6 - BASE_TOP), "Idler pin"),
          AssemblyFrames.translation(wrap.x, wrap.y, bracketBase + 6),
          wrap.x < 0 ? "bracketLeft" : "bracketRight");
        hang(id, beltPulley(), AssemblyFrames.translation(wrap.x, wrap.y, level), pin);
        turnCoreXyPulley(id, pin, 'belt$letter', belts[b], wrap, false, false);
      }
    }

    // Carriage on a rail along the crossbar's front face (y = 10), clamping both belts' gantry strands.
    var railXFace = 10 - railSpec.railHeight;
    var railLength = 160.0, railZ = bracketBase + barHeight / 2;
    attach("railX",
      LinearRail.metric(RAIL, railLength),
      AxisBuilder.orient(-railLength / 2, railXFace, railZ, front, alongX),
      "crossbar");
    slide(xSpec,
      "railX",
      "blockX",
      LinearRailBlock.metric(RAIL),
      AxisBuilder.orient(0, railXFace, railZ, front, alongX),
      {x: 1, y: 0, z: 0});
    var blockFront = railXFace - (railSpec.blockHeight - railSpec.railHeight);
    var plateBase = bracketBase - 2, plateHeight = levelB - 3 - plateBase;
    attach("carriagePlate",
      new PlotterBlock("PLOTTER-CARRIAGE", 40, 6, plateHeight, "aluminium 6061", "Carriage plate"),
      AssemblyFrames.translation(0, blockFront - 3, plateBase),
      "blockX");
    // The clamp holds the belts' gantry strands, which run at y = -R from the gantry's middle line.
    var padBase = plateBase + plateHeight;
    var padTop = levelA + BELT_WIDTH + 2;
    attach("clamp",
      new PlotterBlock("PLOTTER-BELT-CLAMP", 24, 9, padTop - padBase, "aluminium 6061", "Belt clamp"),
      AssemblyFrames.translation(0, blockFront - 4.5, padBase),
      "carriagePlate");
    for (b in 0...2) {
      var letter = b == 0 ? "A" : "B";
      var clampPose = zeroPoses.get("clamp");
      if (clampPose == null) throw "CoreXY plotter has no zero pose for clamp";
      addMemberConnector("clamp",
        "belt" + letter,
        AssemblyFrames.compose(AssemblyFrames.inverse(clampPose),
        AssemblyFrames.translation(0, -R, b == 0 ? levelA : levelB)));
      addBeltPath({
        belt: "belt" + letter,
        clamp: {instanceId: "clamp", connectorName: "belt" + letter},
        wraps: [for (id in [
          "idler" + letter + "Start",
          "idler" + letter + "End",
          "idler" + letter + "Front",
          "pulley" + letter,
          "idler" + letter + "Rear"
        ]) {
          instanceId: id, connectorName: "attach-" + id
        }]
      });
    }
    var penLength = padBase - PEN_BASE;
    attach("pen",
      new PlotterPin(null, 8, penLength, "Pen", "plastic", true),
      AssemblyFrames.translation(0, blockFront - 6 - 4, PEN_BASE),
      "carriagePlate");
    exposeConnector("penTip", "pen", "tip");

    // Supply and drivers stay on the fixed frame; the supply's service port sets their voltage.
    group("Electrical");
    attach("powerSupply",
      new PowerSupply(new machinekit.power.DcVoltage(SUPPLY_VOLTS), new machinekit.power.DcCurrent(10), 2),
      AssemblyFrames.translation(BASE_WIDTH / 2 + 70, 0, BASE_TOP),
      "base");
    // Each stepper turns its belt's driving pulley.
    for (entry in [{id: "A", x: -30.0}, {id: "B", x: 30.0}]) {
      var driver = 'driver${entry.id}';
      attach(driver,
        new MotorDriver("GENERIC-TMC2209", new machinekit.power.PhaseRmsCurrent(1.68), 16),
        AssemblyFrames.translation(entry.x, -BASE_DEPTH / 2 + 20, BASE_TOP),
        "base");
      connectPorts('$driver-power', "powerSupply", entry.id == "A" ? "power1" : "power2", driver, "power");
      addMotor('motor${entry.id}', 'pulley${entry.id}-turn', 'motor${entry.id}', driver);
    }
    for (spec in specs) {
      setJointJerkLimit(spec.id,
        AXIS_JERK,
        "CoreXY plotter commissioning assumption: 1000 m/s^3, no fitted-drive rating or measured structural guarantee");
    }
  }

  /** A GT2 pulley of the plotter's size, bored for the motor shaft. */
  function beltPulley():TimingPulley return new TimingPulley(GT2, TEETH, motor.variant.shaftDiameter, BELT_WIDTH);
}
