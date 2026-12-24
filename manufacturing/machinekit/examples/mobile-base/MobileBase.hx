import machinekit.power.BatteryPack;
import machinekit.power.IsolatedDcConverter;
import machinekit.motion.MotorDriver;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.assembly.MachineAssembly;
import machinekit.component.ComponentDetail;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import machinekit.motion.CasterWheel;
import machinekit.motion.DriveWheel;
import machinekit.motion.Gearbox;
import machinekit.motion.NemaStepper;
import machinekit.structural.RectTube;
import machinekit.structural.SeatedPlate;
import machinekit.structural.SeatedPlate.PlateSeat;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/**
 * L-shaped motor bracket hanging under the base plate. Origin on the motor axis at the plate's inner
 * face; the axis runs along local +Z through the plate (z = 0..thickness) and local +Y points up to
 * the top flange, which runs inward (toward -Z) under the base plate. Connectors: `motorSeat` (the
 * motor's face, the same frame as the motor's `mountFace`) and `top` (the flange's top face, with
 * the bracket's own axes), plus two flange holes `holeOffset` either side of the axis along X.
 */
class MotorBracket extends MachineComponent {
  public final motor:NemaStepper;
  public final width:Float;
  public final below:Float;
  public final above:Float;
  public final thickness:Float;
  public final flangeDepth:Float;
  public final flangeThickness:Float;
  public final holeOffset:Float = 25;
  public final holeDiameter:Float = 5.5;

  public function new(drawing:String,
      motor:NemaStepper,
      width:Float,
      below:Float,
      above:Float,
      thickness:Float,
      flangeDepth:Float,
      flangeThickness:Float) {
    if (!(width > motor.variant.bodyFace)
      || !(below > motor.variant.bodyFace / 2) || !(above - flangeThickness > motor.variant.bodyFace / 2)
      || !(thickness > 0) || !(flangeDepth > 0)) throw "Motor bracket must clear its motor's body";
    super('MOTOR-BRACKET-${motor.spec.frame}-${Dimension.format(width)}x${Dimension.format(below + above)}x${Dimension.format(thickness)}',
      'Motor bracket for NEMA ${motor.spec.frame}',
      "aluminium 6061",
      true);
    this.motor = motor;
    this.width = width;
    this.below = below;
    this.above = above;
    this.thickness = thickness;
    this.flangeDepth = flangeDepth;
    this.flangeThickness = flangeThickness;
    declareDrawingNumber(drawing);
    addFacet(new machinekit.component.ProcurementIntent(Make("CNC machining")));
    addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("motorSeat", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("top", Mount, AssemblyFrames.translation(0, above, 0));
  }

  /** Centre of the flange's bolt line, along the motor axis from the bracket's inner face. */
  public function flangeHoleZ():Float return (thickness - flangeDepth) / 2;

  override public function revisionFingerprint():Null<String> {
    var motorRevision = motor.bom.fingerprint;
    if (motorRevision == null) return null;
    var number = machinekit.component.ComponentNumberKey.encode;
    return machinekit.component.BomRevision.fingerprint([
      drawingNumber,
      materialSpec(),
      motorRevision,
      number(width),
      number(below),
      number(above),
      number(thickness),
      number(flangeDepth),
      number(flangeThickness)
    ].join("|"), 1);
  }
  override public function hasGeometry():Bool return true;

  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    var plate = b.label(b.boxBetween(-width / 2, width / 2, -below, above, 0, thickness), "Plate");
    var flange = b.label(b.boxBetween(-width / 2, width / 2, above - flangeThickness, above, -flangeDepth, thickness),
      "Flange");
    var body = b.label(b.unionAll([plate, flange]), "Bracket");
    if (detail == Envelope) return body;
    var bolts:Array<cadkit.parametric.Feature> = [for (x in [-holeOffset, holeOffset])
      b.cylinderAlong(new cadkit.modeling.Vector(x, 0, flangeHoleZ()), cadkit.modeling.Vector.Y(), holeDiameter / 2,
      above - flangeThickness - 1, above + 1)];
    var drilled = b.label(b.cutAll(body, bolts, ["Flange hole 1", "Flange hole 2"]), "Drilled bracket");
    var holes = machinekit.component.MountingHoles.placed(motor.mountingHoles(thickness + 0.2),
      materia.assembly.AssemblyFrames.translation(0, 0, -0.1));
    return b.label(b.holes(drilled, holes), "Motor mounting");
  }
}

/** A cut length of rectangular tube standing along local +Z from its `base` (z=0) to its `top`, its section centred. */
class TubePost extends MachineComponent {
  public final profile:RectTube;
  public final length:Float;

  public function new(profile:RectTube, length:Float) {
    if (!(length > 0)) throw "Tube post needs a positive length";
    super('${profile.designation}-L${Dimension.format(length)}',
      '${profile.description}, ${Dimension.format(length)} mm long',
      "aluminium 6061",
      true);
    this.profile = profile;
    this.length = length;
    addFacet(new machinekit.component.ProcurementIntent(Buy(null, null, null), [
      machinekit.component.Procurement.ProcurementCodec.requirement("width", "mm", null, null, profile.width),
      machinekit.component.Procurement.ProcurementCodec.requirement("height", "mm", null, null, profile.height),
      machinekit.component.Procurement.ProcurementCodec.requirement("wall", "mm", null, null, profile.wall),
      machinekit.component.Procurement.ProcurementCodec.requirement("length", "mm", null, null, length),
      machinekit.component.Procurement.ProcurementCodec.choice("material", "aluminium 6061")
    ]));
    addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("base", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("top", Mount, AssemblyFrames.axial(0, 0, length));
  }

  override public function revisionFingerprint():Null<String> {
    var number = machinekit.component.ComponentNumberKey.encode;
    return machinekit.component.BomRevision.fingerprint([
      "TubePost",
      materialSpec(),
      number(profile.width),
      number(profile.height),
      number(profile.wall),
      number(length)
    ].join("|"), 1);
  }
  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    if (detail != Envelope) return profile.record(b, length);
    var x = profile.width / 2, y = profile.height / 2;
    return b.label(b.boxBetween(-x, x, -y, y, 0, length), "Envelope");
  }
}

/**
 * Planar scanning lidar: a puck standing on its `base` (z=0) with a window band. Its `scan`
 * connector is the optical centre, with the scan plane horizontal and its zero bearing along +X.
 */
class LidarPuck extends MachineComponent {
  public static inline var DIAMETER:Float = 76;
  public static inline var HEIGHT:Float = 70;
  public static inline var SCAN_HEIGHT:Float = 50;
  /** One return per degree (the most a RobotKit sensor reports), ten scans a second, out to six metres. */
  public static inline var RAYS:Int = 360;
  public static inline var RANGE:Float = 6;
  public static inline var RATE:Float = 10;

  public function new() {
    super("LIDAR-D76-H70", "Planar scanning lidar", "plastic", true);
    addFacet(new machinekit.component.ProcurementIntent(Buy(null, null, null), [
      machinekit.component.Procurement.ProcurementCodec.requirement("range", "m", RANGE),
      machinekit.component.Procurement.ProcurementCodec.requirement("scanRate", "Hz", RATE),
      machinekit.component.Procurement.ProcurementCodec.requirement("samplesPerScan", "1", RAYS),
      machinekit.component.Procurement.ProcurementCodec.requirement("diameter", "mm", null, null, DIAMETER),
      machinekit.component.Procurement.ProcurementCodec.requirement("height", "mm", null, null, HEIGHT)
    ]));
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    addConnector("base", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("scan", Mount, AssemblyFrames.translation(0, 0, SCAN_HEIGHT));
    addFacet(new machinekit.sensing.PlanarScannerFacet("scan", RAYS, RANGE, RATE));
  }

  override public function revisionFingerprint():Null<String> {
    var number = machinekit.component.ComponentNumberKey.encode;
    var inputs = [
      "LidarPuck",
      materialSpec(),
      number(DIAMETER),
      number(HEIGHT),
      number(SCAN_HEIGHT),
      '$RAYS',
      number(RANGE),
      number(RATE)
    ];
    return machinekit.component.BomRevision.fingerprint(inputs.join("|"), 1);
  }
  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    if (detail == Envelope) return b.label(b.cylinderZ(DIAMETER / 2, 0, HEIGHT), "Envelope");
    return b.label(b.unionAll([
      b.label(b.cylinderZ(DIAMETER / 2, 0, 40), "Base"),
      b.label(b.cylinderZ(DIAMETER / 2 - 5, 40, 60), "Window"),
      b.label(b.cylinderZ(DIAMETER / 2, 60, HEIGHT), "Cap")
    ]), "Lidar");
  }
}

/** The mechanical payload layout; all values are CAD millimetres. */
typedef MobileBaseLayout = {
  var length:Float;
  var width:Float;
  var payloadX:Float;
  var batteryX:Float;
  var battery:BatteryPack;
  @:optional var driveSupply:IsolatedDcConverter;
}


/**
 * Differential-drive mobile base: an aluminium base plate with two wheel slots, two NEMA 23 steppers
 * on brackets under it driving 150 mm wheels directly, a swivel caster front and rear, a battery,
 * and an upper deck on four tube posts carrying a lidar at the front.
 *
 * The robot drives along +X with its axles along Y; the assembly origin is on the floor (z = 0)
 * midway between the wheels' floor contacts. The plates own the layout: every part mates to a
 * named seat on the base plate or the deck through its own connector, and each wheel's bore mates
 * to its gearhead's output on continuous joint `wheel_l` (+Y side) or `wheel_r`. Each joint turns about
 * its own shaft, which points outward, so a positive speed rolls the left wheel forward and the
 * right wheel backward, as each motor's encoder counts it.
 */
class MobileBase extends MachineAssembly {
  public static inline var LENGTH:Float = 600;
  public static inline var MINIMUM_WEB:Float = 10;
  public static inline var WHEEL_HUB_LENGTH:Float = 10;
  public static inline var WHEEL_DIAMETER:Float = 150;
  public static inline var WHEEL_WIDTH:Float = 40;
  /** Underside of the base plate. */
  public static inline var BASE_Z:Float = 110;
  public static inline var BASE_THICKNESS:Float = 10;
  /** Underside of the upper deck. */
  public static inline var DECK_Z:Float = 320;
  public static inline var DECK_THICKNESS:Float = 8;
  /** Inner face of each motor bracket, where the motor's face sits, from the centre line. */
  public static inline var BRACKET_Y:Float = 110;
  public static inline var BRACKET_THICKNESS:Float = 8;
  /** Gap between a bracket's outer face and its wheel's hub. */
  public static inline var HUB_GAP:Float = 2;
  public static inline var CASTER_X:Float = 230;
  public static inline var LIDAR_X:Float = 220;
  /** The payload seat, where an arm stands: on the centre line, turned so the arm works ahead (+X). */
  public static inline var PAYLOAD_X:Float = 0;
  /** Post centres, inset from the plate corners. */
  public static inline var POST_X:Float = 260;
  public static inline var POST_Y:Float = 180;
  /**
	 * The wheel drive: each NEMA 23 turns its wheel through a 10:1 gearhead at 90% efficiency, on a 24 V
	 * supply with half the holding torque relied on (`NemaStepper.actuator`'s default margin). The gearhead
	 * ratio, its efficiency and the supply are assumptions (a planetary gearhead on a NEMA 23 is typically 3:1
	 * to 100:1 at 0.8 to 0.95). The model includes the gearhead housing between motor and wheel.
	 */
  public static final WHEEL_GEARBOX = new Gearbox(10, 0.9, 60, 40, 6.35, true);
  public static inline var WHEEL_SUPPLY:Float = 24;
  public static final WIDTH:Float = 2 * (BRACKET_Y
    + BRACKET_THICKNESS + HUB_GAP + WHEEL_GEARBOX.length + WHEEL_HUB_LENGTH + WHEEL_WIDTH + 6 + MINIMUM_WEB);
  static function wheelDriver():MotorDriver return new MotorDriver("GENERIC-DM542",
    new machinekit.power.PhaseRmsCurrent(2.8),
    16);
  /** Limits resolved from the battery's power connections, after assembly construction. */
  public function wheelSpeed():Float {
    return actuatorFor("driveLeft").maxRate / WHEEL_GEARBOX.ratio;
  }
  public function wheelTorque():Float {
    return actuatorFor("driveLeft").maxEffort * WHEEL_GEARBOX.ratio * WHEEL_GEARBOX.efficiency;
  }
  /**
	 * Drive limits the base is run at: m/s, rad/s, m/s², rad/s². Operating limits, assumed, set under what the
	 * wheels can do (`wheelSpeed()` times the wheel radius is the ground speed they top out at).
	 */
  public static inline var MAX_LINEAR_SPEED:Float = 0.8;
  public static inline var MAX_ANGULAR_SPEED:Float = 2.0;
  public static inline var MAX_LINEAR_ACCELERATION:Float = 0.5;
  public static inline var MAX_ANGULAR_ACCELERATION:Float = 1.5;
  /** Turn of the payload seat about its up axis. */
  public static final ARM_TURN:Float = Math.PI / 2;

  public final length:Float;
  public final width:Float;
  public final payloadX:Float;
  public final batteryX:Float;
  public final battery:BatteryPack;
  public final driveSupply:Null<IsolatedDcConverter>;
  public final motor:NemaStepper;
  public final wheel:DriveWheel;
  public final caster:CasterWheel;
  public final bracket:MotorBracket;
  public final post:TubePost;
  public final lidar = new LidarPuck();
  /** The arm on the payload seat, or null for the bare base. */
  public final arm:Null<RobotArm>;

  static final SIDES:Array<{name:String, sign:Int, joint:String}> = [
    {name: "Left", sign: 1, joint: "wheel_l"},
    {name: "Right", sign: -1, joint: "wheel_r"}
  ];
  static final CORNERS:Array<{name:String, x:Int, y:Int}> = [
    {name: "FrontLeft", x: 1, y: 1},
    {name: "FrontRight", x: 1, y: -1},
    {name: "RearLeft", x: -1, y: 1},
    {name: "RearRight", x: -1, y: -1}
  ];

  /**
	 * The bare base, or with `arm` standing on the deck's payload seat by its pedestal's `floor`; the arm
	 * then joins the robot as `arm/...`, its joints `arm/j1`..`arm/j6`.
	 */
  public function new(?arm:RobotArm, supplyVoltage:Float = WHEEL_SUPPLY, ?layout:MobileBaseLayout) {
    super();
    this.arm = arm;
    length = layout == null ? LENGTH : layout.length;
    width = layout == null ? WIDTH : layout.width;
    payloadX = layout == null ? PAYLOAD_X : layout.payloadX;
    batteryX = layout == null ? 0 : layout.batteryX;
    driveSupply = layout == null ? null : layout.driveSupply;
    battery = layout == null ? new BatteryPack(supplyVoltage, 480, 260, 180, 110, 5.148, 2) : layout.battery;
    if (!Math.isFinite(length) || !Math.isFinite(width) || length < LENGTH || width < WIDTH || !Math.isFinite(payloadX)
      || !Math.isFinite(batteryX) || battery == null || battery.outlets < 2) throw "Invalid mobile base payload layout";
    if (Math.abs(batteryX) + battery.length / 2 > length / 2 - MINIMUM_WEB
      || battery.width > width - 2 * MINIMUM_WEB || battery.height
      > DECK_Z - BASE_Z - BASE_THICKNESS) throw "Battery enclosure does not fit between the chassis plates";
    motor = NemaStepper.frame(23);
    wheel = new DriveWheel(WHEEL_DIAMETER, WHEEL_WIDTH, motor.variant.shaftDiameter, 40, WHEEL_HUB_LENGTH);
    caster = new CasterWheel(75, 25, BASE_Z, 30, 60);
    var axleZ = wheel.radius;
    bracket = new MotorBracket("MOBILE-MOTOR-BRACKET", motor, 80, axleZ - 40, BASE_Z - axleZ, BRACKET_THICKNESS, 40, 5);
    post = new TubePost(new RectTube(40, 40, 3), DECK_Z - BASE_Z - BASE_THICKNESS);
    group("Chassis");

    for (slot in wheelSlots()) if (width / 2 - Math.abs(slot.y) - slot.width / 2
      < MINIMUM_WEB) throw "Base plate needs its minimum wheel-slot web";
    addComponent("basePlate",
      new SeatedPlate("MOBILE-BASE-PLATE", length, width, BASE_THICKNESS, "Base plate", baseSeats(), wheelSlots()),
      AssemblyFrames.translation(0, 0, BASE_Z));

    group("Electrical");
    addComponent("battery", battery);
    addMate("battery-mount", "fixed", "basePlate", "battery", "battery", "base");
    if (driveSupply != null) {
      if (driveSupply.inputVolts != battery.nominalVolts
        || driveSupply.outlets < 2) throw "Drive supply must match the pack and feed both wheel drivers";
      addComponent("driveSupply", driveSupply);
      addMemberConnector("basePlate", "driveSupply", AssemblyFrames.axial(200, -180, BASE_THICKNESS));
      addMate("drive-supply-mount", "fixed", "basePlate", "driveSupply", "driveSupply", "mount");
      connectPorts("pack-drive", "battery", "power1", "driveSupply", "dc");
    }

    // Drives: the bracket hangs from its seat, the motor sits on the bracket, and the wheel turns at the gearhead output.
    for (side in SIDES) {
      group(side.name + " drive");
      addComponent('bracket${side.name}', bracket);
      addMate('bracket${side.name}-mount', "fixed", "basePlate", 'bracket${side.name}', 'bracket${side.name}', "top");
      addComponent('motor${side.name}', side.sign > 0 ? motor : NemaStepper.frame(23));
      addMate('motor${side.name}-mount', "fixed", 'bracket${side.name}', "motorSeat", 'motor${side.name}', "mountFace");
      // The hub stands off the shaft's root by the bracket and the gap past it.
      addMemberConnector('motor${side.name}', "wheelSeat", AssemblyFrames.axial(0, 0, BRACKET_THICKNESS + HUB_GAP));
      var gearbox = 'gearbox${side.name}';
      addComponent(gearbox, WHEEL_GEARBOX);
      addMate('$gearbox-mount', "fixed", 'motor${side.name}', "wheelSeat", gearbox, "input");
      addComponent('wheel${side.name}', wheel);
      addMateOnAxis(side.joint,
        "continuous",
        gearbox,
        "output",
        'wheel${side.name}',
        "bore",
        new AssemblyVector(0, 1, 0),
        0,
        {lower: null, upper: null, velocity: null, effort: null});
      // The wheel's drive: the stepper through the gearhead, which is where those limits come from.
      var driver = 'driver${side.name}';
      addComponent(driver, wheelDriver());
      addMemberConnector("basePlate",
        driver,
        AssemblyFrames.axial(layout == null ? side.sign * 210 : 200, layout == null ? 0 : side.sign * 80,
        BASE_THICKNESS));
      addMate('$driver-mount', "fixed", "basePlate", driver, driver, "mount");
      connectPorts('$driver-power',
        driveSupply == null ? "battery" : "driveSupply",
        side.sign > 0 ? "power1" : "power2",
        driver,
        "power");
      addMotor('drive${side.name}', side.joint, 'motor${side.name}', driver, 0.5, gearbox);
    }

    group("Chassis");
    for (end in ["Front", "Rear"]) {
      addComponent('caster$end', caster);
      addMate('caster$end-mount', "fixed", "basePlate", 'caster$end', 'caster$end', "mount");
    }

    for (corner in CORNERS) {
      addComponent('post${corner.name}', post);
      addMate('post${corner.name}-mount', "fixed", "basePlate", 'post${corner.name}', 'post${corner.name}', "base");
    }
    // The deck rests on all four posts; one carries it in the mate tree.
    addComponent("deck", new SeatedPlate("MOBILE-DECK", length, width, DECK_THICKNESS, "Deck", deckSeats()));
    addMate("deck-mount", "fixed", "postFrontLeft", "top", "deck", "postFrontLeft");
    group("Sensing");
    addComponent("lidar", lidar);
    addMate("lidar-mount", "fixed", "deck", "lidar", "lidar", "base");
    exposeConnector("lidar", "lidar", "scan");
    exposeConnector("deckTop", "deck", "payload");
    if (arm != null) {
      group("Robot");
      include("arm", arm);
      addMate("arm-mount", "fixed", "deck", "payload", "arm/pedestal", "floor");
      // Pass through the payload's declared services without assuming which tool it carries.
      for (name in arm.portNames()) {
        var inlet = arm.port(name, "arm");
        exposePort(name, inlet.instanceId, inlet.portName);
      }
    }
  }

  /** Seats on the base plate: brackets and casters underneath, the battery and posts on top. */
  function baseSeats():Array<PlateSeat> {
    var seats:Array<PlateSeat> = [];
    for (side in SIDES) {
      // The bracket's `top` carries the bracket's own axes: up is +Z, the motor axis points outward.
      var y = side.sign * BRACKET_Y;
      var holeY = y + side.sign * bracket.flangeHoleZ();
      seats.push({
        name: 'bracket${side.name}',
        frame: frameFacing(0, y, 0, side.sign),
        holes: [for (x in [
          -bracket.holeOffset,
          bracket.holeOffset
        ]) {
          x: x, y: holeY, diameter: bracket.holeDiameter
        }]
      });
    }
    var casterHoles = caster.plateSize / 2 - 8;
    for (end in [{name: "Front", x: length / 2 - 70},
      {name: "Rear", x: -length / 2 + 70}]) seats.push({
        name: 'caster${end.name}',
        frame: SeatedPlate.underneath(end.x,
          0),
        holes: [for (dx in [
          -1,
          1
        ]) for (dy in [
          -1,
          1
        ]) {
          x: end.x + dx * casterHoles, y: dy * casterHoles, diameter: 6.6
        }]
      });
    seats.push({name: "battery", frame: SeatedPlate.onTop(batteryX, 0, BASE_THICKNESS), holes: []});
    for (corner in CORNERS) {
      var x = corner.x * (length / 2 - 40), y = corner.y * (width / 2 - (WIDTH / 2 - POST_Y));
      seats.push({
        name: 'post${corner.name}',
        frame: SeatedPlate.onTop(x, y, BASE_THICKNESS),
        holes: [{x: x, y: y, diameter: 8.4}]
      });
    }
    return seats;
  }

  /** Seats on the deck: the post tops underneath, the lidar and a payload mount on top. */
  function deckSeats():Array<PlateSeat> {
    var seats:Array<PlateSeat> = [for (corner in CORNERS) {
      name: 'post${corner.name}', frame: SeatedPlate.underneath(corner.x * (length / 2 - 40),
        corner.y * (width / 2 - (WIDTH / 2 - POST_Y))), holes: [{
          x: corner.x * (length / 2 - 40),
          y: corner.y * (width / 2 - (WIDTH / 2 - POST_Y)),
          diameter: 8.4
        }]
    }];
    seats.push({name: "lidar", frame: SeatedPlate.onTop(length / 2 - 80, 0, DECK_THICKNESS), holes: []});
    // The arm's own cell lies along its -Y; a quarter turn about the seat's up axis brings that ahead.
    seats.push({
      name: "payload",
      frame: AssemblyFrames.compose(SeatedPlate.onTop(payloadX, 0, DECK_THICKNESS), AssemblyFrames.turnY(ARM_TURN)),
      holes: []
    });
    return seats;
  }

  /** A slot for each wheel to turn through, a few millimetres clear of its tread. */
  function wheelSlots():Array<{x:Float, y:Float, length:Float, width:Float}> {
    var centreY = BRACKET_Y + BRACKET_THICKNESS + HUB_GAP + WHEEL_GEARBOX.length + wheel.hubLength + WHEEL_WIDTH / 2;
    var length = 2 * Math.sqrt(Math.pow(wheel.radius + 4, 2) - Math.pow(BASE_Z - wheel.radius, 2));
    return [for (side in SIDES) {
      x: 0, y: side.sign * centreY, length: length, width: WHEEL_WIDTH + 12
    }];
  }

  /** Frame at (x, y, z) with +Y up and +Z along `sign`·Y: the axes of a bracket whose motor points that way. */
  static function frameFacing(x:Float,
      y:Float, z:Float, sign:Int):AssemblyFrame return AssemblyFrames.fromRotationMatrix(x,
    y,
    z,
    [-sign, 0, 0, 0, 0, sign, 0, 1, 0]);

  /** Distance between the wheels' mid-tread planes, measured from the solved assembly. */
  public function trackWidth():Float {
    var poses = solvedPoses();
    var leftPose = poses.get("wheelLeft");
    var rightPose = poses.get("wheelRight");
    if (leftPose == null || rightPose == null) throw "Mobile base has no solved wheel poses";
    var left = AssemblyFrames.compose(leftPose, memberConnectorFrame("wheelLeft", "centre"));
    var right = AssemblyFrames.compose(rightPose, memberConnectorFrame("wheelRight", "centre"));
    return left.y - right.y;
  }

  /** Outline of the chassis on the floor, counter-clockwise, in millimetres from the assembly origin. */
  public function footprint():Array<{x:Float, y:Float}> {
    var hx = length / 2, hy = width / 2;
    return [{x: hx, y: hy}, {x: -hx, y: hy}, {x: -hx, y: -hy}, {x: hx, y: -hy}];
  }
}
