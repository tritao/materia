package materia.machine.testing;

import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentDetail;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.motion.CasterWheel;
import materia.machine.motion.DriveWheel;
import materia.machine.motion.Gearbox;
import materia.machine.motion.MotorDriver;
import materia.machine.motion.NemaStepper;
import materia.machine.control.power.BatteryPack;
import materia.machine.control.power.IsolatedDcConverter;
import materia.machine.structural.RectTube;
import materia.machine.structural.SeatedPlate;
import materia.machine.structural.SeatedPlate.PlateSeat;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** Dimensions of an L-shaped `MotorBracket`, in mm. */
typedef MotorBracketDimensions = {
  width:Float,
  below:Float,
  above:Float,
  thickness:Float,
  flangeDepth:Float,
  flangeThickness:Float
}

/**
 * L-shaped motor bracket hanging under the base plate.
 */
class MotorBracket extends MachineComponent {
  public final holeOffset:Float = 25;
  public final holeDiameter:Float = 5.5;
  public final width:Float;
  public final below:Float;
  public final above:Float;
  public final thickness:Float;
  public final flangeDepth:Float;
  public final flangeThickness:Float;

  public function new(drawing:String,
      public final motor:NemaStepper,
      dimensions:MotorBracketDimensions) {
    final width = dimensions.width;
    final below = dimensions.below;
    final above = dimensions.above;
    final thickness = dimensions.thickness;
    final flangeDepth = dimensions.flangeDepth;
    final flangeThickness = dimensions.flangeThickness;
    if (!(width > motor.variant.bodyFace)
      || !(below > motor.variant.bodyFace / 2) || !(above - flangeThickness > motor.variant.bodyFace / 2)
      || !(thickness > 0) || !(flangeDepth > 0)) {
      throw "Motor bracket must clear its motor's body";
    }
    super('MOTOR-BRACKET-${motor.spec.frame}-${Dimension.format(width)}x${Dimension.format(below + above)}x${Dimension.format(thickness)}',
      'Motor bracket for NEMA ${motor.spec.frame}',
      "aluminium 6061",
      true);
    this.width = width;
    this.below = below;
    this.above = above;
    this.thickness = thickness;
    this.flangeDepth = flangeDepth;
    this.flangeThickness = flangeThickness;
    declareDrawingNumber(drawing);
    addFacet(materia.machine.component.ProcurementIntent(Make("CNC machining")));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("motorSeat", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("top", Mount, AssemblyFrames.translation(0, above, 0));
  }

  public function flangeHoleZ():Float return (thickness - flangeDepth) / 2;

  override public function revisionFingerprint():Null<String> {
    final motorRevision = motor.bom.fingerprint;
    if (motorRevision == null) return null;
    final number = materia.machine.component.ComponentNumberKey.encode;
    return materia.machine.component.BomRevision.fingerprint([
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

  override public function record(b:DocumentBuilder,
      detail:ComponentDetail):Null<Feature> {
    final plate = b.label(b.boxBetween(-width / 2, width / 2, -below, above, 0, thickness), "Plate");
    final flange = b.label(b.boxBetween(-width / 2, width / 2, above - flangeThickness, above, -flangeDepth, thickness),
      "Flange");
    final body = b.label(b.unionAll([plate, flange]), "Bracket");
    if (detail == Envelope) return body;
    final bolts:Array<Feature> = [for (x in [-holeOffset, holeOffset])
      b.cylinderAlong(materia.cad.modeling.Vector(x, 0, flangeHoleZ()), materia.cad.modeling.Vector.Y(),
      holeDiameter / 2,
      above - flangeThickness - 1, above + 1)];
    final drilled = b.label(b.cutAll(body, bolts, ["Flange hole 1", "Flange hole 2"]), "Drilled bracket");
    final holes = materia.machine.component.MountingHoles.placed(motor.mountingHoles(thickness + 0.2),
      AssemblyFrames.translation(0, 0, -0.1));
    return b.label(b.holes(drilled, holes), "Motor mounting");
  }
}

/** A cut length of rectangular tube standing along local +Z from its `base` (z=0) to its `top`, its section centred. */
class TubePost extends MachineComponent {

  public function new(public final profile:RectTube, public final length:Float) {
    if (!(length > 0)) throw "Tube post needs a positive length";
    super('${profile.designation}-L${Dimension.format(length)}',
      '${profile.description}, ${Dimension.format(length)} mm long',
      "aluminium 6061",
      true);
    addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null), [
      materia.machine.component.Procurement.ProcurementCodec.requirement("width", "mm", null, null, profile.width),
      materia.machine.component.Procurement.ProcurementCodec.requirement("height", "mm", null, null, profile.height),
      materia.machine.component.Procurement.ProcurementCodec.requirement("wall", "mm", null, null, profile.wall),
      materia.machine.component.Procurement.ProcurementCodec.requirement("length", "mm", null, null, length),
      materia.machine.component.Procurement.ProcurementCodec.choice("material", "aluminium 6061")
    ]));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("base", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("top", Mount, AssemblyFrames.axial(0, 0, length));
  }

  override public function revisionFingerprint():Null<String> {
    final number = materia.machine.component.ComponentNumberKey.encode;
    return materia.machine.component.BomRevision.fingerprint([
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
    final x = profile.width / 2;
    final y = profile.height / 2;
    return b.label(b.boxBetween(-x, x, -y, y, 0, length), "Envelope");
  }
}

/**
 * Planar scanning lidar: a puck standing on its `base` (z=0) with a window band.
 */
class LidarPuck extends MachineComponent {
  public static inline final DIAMETER:Float = 76;
  public static inline final HEIGHT:Float = 70;
  public static inline final SCAN_HEIGHT:Float = 50;
  public static inline final RAYS:Int = 360;
  public static inline final RANGE:Float = 6;
  public static inline final RATE:Float = 10;

  public function new() {
    super("LIDAR-D76-H70", "Planar scanning lidar", "plastic", true);
    addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null), [
      materia.machine.component.Procurement.ProcurementCodec.requirement("range", "m", RANGE),
      materia.machine.component.Procurement.ProcurementCodec.requirement("scanRate", "Hz", RATE),
      materia.machine.component.Procurement.ProcurementCodec.requirement("samplesPerScan", "1", RAYS),
      materia.machine.component.Procurement.ProcurementCodec.requirement("diameter", "mm", null, null, DIAMETER),
      materia.machine.component.Procurement.ProcurementCodec.requirement("height", "mm", null, null, HEIGHT)
    ]));
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("base", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("scan", Mount, AssemblyFrames.translation(0, 0, SCAN_HEIGHT));
    addFacet(materia.machine.sensing.PlanarScannerFacet("scan", RAYS, RANGE, RATE));
  }

  override public function revisionFingerprint():Null<String> {
    final number = materia.machine.component.ComponentNumberKey.encode;
    final inputs = [
      "LidarPuck",
      materialSpec(),
      number(DIAMETER),
      number(HEIGHT),
      number(SCAN_HEIGHT),
      '$RAYS',
      number(RANGE),
      number(RATE)
    ];
    return materia.machine.component.BomRevision.fingerprint(inputs.join("|"), 1);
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

/** Differential-drive mobile base fixture. */
class MobileBaseFixture extends MachineAssembly {
  public static inline final LENGTH:Float = 600;
  public static inline final MINIMUM_WEB:Float = 10;
  public static inline final WHEEL_HUB_LENGTH:Float = 10;
  public static inline final WHEEL_DIAMETER:Float = 150;
  public static inline final WHEEL_WIDTH:Float = 40;
  public static inline final BASE_Z:Float = 110;
  public static inline final BASE_THICKNESS:Float = 10;
  public static inline final DECK_Z:Float = 320;
  public static inline final DECK_THICKNESS:Float = 8;
  public static inline final BRACKET_Y:Float = 110;
  public static inline final BRACKET_THICKNESS:Float = 8;
  public static inline final HUB_GAP:Float = 2;
  public static inline final CASTER_X:Float = 230;
  public static inline final LIDAR_X:Float = 220;
  public static inline final PAYLOAD_X:Float = 0;
  public static inline final POST_X:Float = 260;
  public static inline final POST_Y:Float = 180;
  public static final WHEEL_GEARBOX = Gearbox(10, 0.9, 60, 40, 6.35, true);
  public static inline final WHEEL_SUPPLY:Float = 24;
  public static final WIDTH:Float = 2 * (BRACKET_Y
    + BRACKET_THICKNESS + HUB_GAP + WHEEL_GEARBOX.length + WHEEL_HUB_LENGTH + WHEEL_WIDTH + 6 + MINIMUM_WEB);
  static function wheelDriver():MotorDriver return MotorDriver("GENERIC-DM542",
    materia.machine.control.power.PhaseRmsCurrent(2.8),
    16);
  public function wheelSpeed():Float {
    return actuatorFor("driveLeft").maxRate / WHEEL_GEARBOX.ratio;
  }
  public function wheelTorque():Float {
    return actuatorFor("driveLeft").maxEffort * WHEEL_GEARBOX.ratio * WHEEL_GEARBOX.efficiency;
  }
  public static inline final MAX_LINEAR_SPEED:Float = 0.8;
  public static inline final MAX_ANGULAR_SPEED:Float = 2.0;
  public static inline final MAX_LINEAR_ACCELERATION:Float = 0.5;
  public static inline final MAX_ANGULAR_ACCELERATION:Float = 1.5;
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
  public final lidar = LidarPuck();
  public final arm:Null<RobotArmFixture>;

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

  public function new(?arm:RobotArmFixture, supplyVoltage:Float = WHEEL_SUPPLY, ?layout:MobileBaseLayout) {
    super();
    this.arm = arm;
    length = layout?.length ?? LENGTH;
    width = layout?.width ?? WIDTH;
    payloadX = layout?.payloadX ?? PAYLOAD_X;
    batteryX = layout?.batteryX ?? 0;
    driveSupply = layout?.driveSupply;
    battery = layout?.battery ?? BatteryPack(supplyVoltage, 480, 260, 180, 110, 5.148, 2);
    if (!Math.isFinite(length) || !Math.isFinite(width) || length < LENGTH || width < WIDTH || !Math.isFinite(payloadX)
      || !Math.isFinite(batteryX) || battery == null || battery.outlets < 2) {
      throw "Invalid mobile base payload layout";
    }
    if (Math.abs(batteryX) + battery.length / 2 > length / 2 - MINIMUM_WEB
      || battery.width > width - 2 * MINIMUM_WEB || battery.height
      > DECK_Z - BASE_Z - BASE_THICKNESS) {
      throw "Battery enclosure does not fit between the chassis plates";
    }
    motor = NemaStepper.frame(23);
    wheel = DriveWheel(WHEEL_DIAMETER, WHEEL_WIDTH, motor.variant.shaftDiameter, 40, WHEEL_HUB_LENGTH);
    caster = CasterWheel(75, 25, BASE_Z, 30, 60);
    final axleZ = wheel.radius;
    bracket = MotorBracket("MOBILE-MOTOR-BRACKET", motor, {
      width: 80,
      below: axleZ - 40,
      above: BASE_Z - axleZ,
      thickness: BRACKET_THICKNESS,
      flangeDepth: 40,
      flangeThickness: 5
    });
    post = TubePost(RectTube(40, 40, 3), DECK_Z - BASE_Z - BASE_THICKNESS);
    group("Chassis");

    for (slot in wheelSlots()) {
      if (width / 2 - Math.abs(slot.y) - slot.width / 2
        < MINIMUM_WEB) {
        throw "Base plate needs its minimum wheel-slot web";
      }
    }
    addComponent("basePlate",
      SeatedPlate("MOBILE-BASE-PLATE", length, width, BASE_THICKNESS, "Base plate", baseSeats(),
      {slots: wheelSlots()}),
      AssemblyFrames.translation(0, 0, BASE_Z));

    group("Electrical");
    addComponent("battery", battery);
    addMate("battery-mount", "fixed", "basePlate", "battery", "battery", "base");
    if (driveSupply != null) {
      if (driveSupply.inputVolts != battery.nominalVolts
        || driveSupply.outlets < 2) {
        throw "Drive supply must match the pack and feed both wheel drivers";
      }
      addComponent("driveSupply", driveSupply);
      addMemberConnector("basePlate", "driveSupply", AssemblyFrames.axial(200, -180, BASE_THICKNESS));
      addMate("drive-supply-mount", "fixed", "basePlate", "driveSupply", "driveSupply", "mount");
      connectPorts("pack-drive", "battery", "power1", "driveSupply", "dc");
    }

    for (side in SIDES) {
      group(side.name + " drive");
      addComponent('bracket${side.name}', bracket);
      addMate('bracket${side.name}-mount', "fixed", "basePlate", 'bracket${side.name}', 'bracket${side.name}', "top");
      addComponent('motor${side.name}', side.sign > 0 ? motor : NemaStepper.frame(23));
      addMate('motor${side.name}-mount', "fixed", 'bracket${side.name}', "motorSeat", 'motor${side.name}', "mountFace");
      addMemberConnector('motor${side.name}', "wheelSeat", AssemblyFrames.axial(0, 0, BRACKET_THICKNESS + HUB_GAP));
      final gearbox = 'gearbox${side.name}';
      addComponent(gearbox, WHEEL_GEARBOX);
      addMate('$gearbox-mount', "fixed", 'motor${side.name}', "wheelSeat", gearbox, "input");
      addComponent('wheel${side.name}', wheel);
      addMateOnAxis(side.joint,
        "continuous",
        gearbox,
        "output",
        'wheel${side.name}',
        "bore",
        {
          axis: AssemblyVector(0, 1, 0),
          value: 0,
          limits: {lower: null, upper: null, velocity: null, effort: null}
        });
      final driver = 'driver${side.name}';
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
      addMotor('drive${side.name}', side.joint, 'motor${side.name}', driver, 0.5, {gearbox: gearbox});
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
    addComponent("deck", SeatedPlate("MOBILE-DECK", length, width, DECK_THICKNESS, "Deck", deckSeats()));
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
      for (name in arm.portNames()) {
        final inlet = arm.port(name, "arm");
        exposePort(name, inlet.instanceId, inlet.portName);
      }
    }
  }

  function baseSeats():Array<PlateSeat> {
    final seats:Array<PlateSeat> = [];
    for (side in SIDES) {
      final y = side.sign * BRACKET_Y;
      final holeY = y + side.sign * bracket.flangeHoleZ();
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
    final casterHoles = caster.plateSize / 2 - 8;
    for (end in [{name: "Front", x: length / 2 - 70},
      {name: "Rear", x: -length / 2 + 70}]) {
      seats.push({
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
    }
    seats.push({name: "battery", frame: SeatedPlate.onTop(batteryX, 0, BASE_THICKNESS), holes: []});
    for (corner in CORNERS) {
      final x = corner.x * (length / 2 - 40);
      final y = corner.y * (width / 2 - (WIDTH / 2 - POST_Y));
      seats.push({
        name: 'post${corner.name}',
        frame: SeatedPlate.onTop(x, y, BASE_THICKNESS),
        holes: [{x: x, y: y, diameter: 8.4}]
      });
    }
    return seats;
  }

  function deckSeats():Array<PlateSeat> {
    final seats:Array<PlateSeat> = [for (corner in CORNERS) {
      name: 'post${corner.name}', frame: SeatedPlate.underneath(corner.x * (length / 2 - 40),
        corner.y * (width / 2 - (WIDTH / 2 - POST_Y))), holes: [{
          x: corner.x * (length / 2 - 40),
          y: corner.y * (width / 2 - (WIDTH / 2 - POST_Y)),
          diameter: 8.4
        }]
    }];
    seats.push({name: "lidar", frame: SeatedPlate.onTop(length / 2 - 80, 0, DECK_THICKNESS), holes: []});
    seats.push({
      name: "payload",
      frame: AssemblyFrames.compose(SeatedPlate.onTop(payloadX, 0, DECK_THICKNESS), AssemblyFrames.turnY(ARM_TURN)),
      holes: []
    });
    return seats;
  }

  function wheelSlots():Array<{x:Float, y:Float, length:Float, width:Float}> {
    final centreY = BRACKET_Y + BRACKET_THICKNESS + HUB_GAP + WHEEL_GEARBOX.length + wheel.hubLength + WHEEL_WIDTH / 2;
    final length = 2 * Math.sqrt(Math.pow(wheel.radius + 4, 2) - Math.pow(BASE_Z - wheel.radius, 2));
    return [for (side in SIDES) {
      x: 0, y: side.sign * centreY, length: length, width: WHEEL_WIDTH + 12
    }];
  }

  static function frameFacing(x:Float,
      y:Float, z:Float, sign:Int):AssemblyFrame return AssemblyFrames.fromRotationMatrix(x,
    y,
    z,
    [-sign, 0, 0, 0, 0, sign, 0, 1, 0]);

  public function trackWidth():Float {
    final poses = solvedPoses();
    final leftPose = poses.get("wheelLeft");
    final rightPose = poses.get("wheelRight");
    if (leftPose == null || rightPose == null) throw "Mobile base has no solved wheel poses";
    final left = AssemblyFrames.compose(leftPose, memberConnectorFrame("wheelLeft", "centre"));
    final right = AssemblyFrames.compose(rightPose, memberConnectorFrame("wheelRight", "centre"));
    return left.y - right.y;
  }

  public function footprint():Array<{x:Float, y:Float}> {
    final hx = length / 2, hy = width / 2;
    return [{x: hx, y: hy}, {x: -hx, y: hy}, {x: -hx, y: -hy}, {x: hx, y: -hy}];
  }
}
