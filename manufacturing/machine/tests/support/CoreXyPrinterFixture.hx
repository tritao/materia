package materia.machine.testing;

import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.machine.assembly.AxisBuilder;
import materia.machine.assembly.Sense.SenseTools;
import materia.machine.assembly.Transmission;
import materia.machine.gantry.GantryParts.GantryExtrusion;
import materia.machine.gantry.GantryParts.GantryIdlerPin;
import materia.machine.gantry.GantryParts.GantryPlate;
import materia.machine.motion.LeadScrew;
import materia.machine.motion.LeadScrewThread;
import materia.machine.motion.LinearRail;
import materia.machine.motion.LinearRailBlock;
import materia.machine.motion.MotorDriver;
import materia.machine.motion.NemaStepper;
import materia.machine.motion.PowerSupply;
import materia.machine.motion.ProximitySwitch;
import materia.machine.printing.Extruder;
import materia.machine.printing.Fan;
import materia.machine.printing.HeatedBed;
import materia.machine.printing.HeaterCartridge;
import materia.machine.printing.Hotend;
import materia.machine.printing.Nozzle;
import materia.machine.printing.PrintedPart;
import materia.machine.printing.Thermistor;
import materia.machine.structural.TSlotExtrusion;
import materia.machine.motion.transmission.SpurGear;
import materia.machine.motion.transmission.TimingBelt;
import materia.machine.motion.transmission.TimingBelt.BeltWrap;
import materia.machine.motion.transmission.TimingPulley;

private typedef PrinterHomingLayout = {
  xSpec:PrinterAxisSpec,
  ySpec:PrinterAxisSpec,
  zSpec:PrinterAxisSpec,
  gy:Float,
  xc:Float,
  railZ:Float,
  plateY:Float,
  blockTop:Float
}

/**
 * A CoreXY FDM printer: a 2020 T-slot frame, a gantry on two MGN12 rails along Y carrying an MGN12 rail
 * along X with the toolhead, two GT2 belts closing through the carriage so that two stepper motors move
 * the head in X and Y, and a bed that moves up and down on three T8 lead screws, each with its own motor.
 *
 * Joints `x`, `y` and `z` are prismatic and read in machine coordinates, in millimetres, as a printer's
 * G-code does: x and y are the nozzle's distance from the bed's front left corner (the bed is 220 mm
 * square, so 0 to 220 is the bed), and z is the distance of the bed below the nozzle tip: 0 has them
 * touching, 220 is the whole build height. The assembly frame has the floor at z = 0 and the middle of
 * the bed over the origin.
 *
 * Like the CoreXY plotter, the belts are drawn at the joints' zero, and each pulley follows x and y
 * through the strands of its belt, so a motor's pulley sums both axes. The extruder is a revolute joint
 * `e`: the angle of the hobbed gear that grips the filament, driven by a pancake stepper through a 3:1 gear
 * pair. The rest of the toolhead is a hotend, a nozzle, a heater cartridge and a thermistor, a blower
 * for the part and a fan for the heatsink; the bed has its own heater and thermistor.
 *
 * Homing is by switches: X and Y by roller switches that the carriage and the gantry press, Z by an
 * inductive probe on the toolhead that senses the bed; Z homes after X and Y.
 */
class CoreXyPrinterFixture extends AxisBuilder {
  public static inline final PROFILE:String = "HFS5-2020";
  public static inline final RAIL:String = "MGN12C";
  public static inline final CARRIAGE_RAIL:String = "MGN12H";
  public static inline final Z_RAIL:String = "MGN9C";
  /** The bed's travel in X and Y, and its machine zero: the nozzle at the bed's front left corner. */
  public static inline final BED:Float = 220;
  public static inline final MACHINE_ZERO_X:Float = -110;
  public static inline final MACHINE_ZERO_Y:Float = -110;
  /** Height of the nozzle tip above the floor, and the bed's travel below it. */
  public static inline final NOZZLE_Z:Float = 400;
  public static inline final Z_TRAVEL:Float = 220;
  /** The nozzle hangs this far in front of the gantry's middle line. */
  public static inline final TOOL_OFFSET_Y:Float = 30;
  /** Frame: Y members at x = ±RAIL_X, X members at the front and rear, between y = -170 and 230. */
  public static inline final RAIL_X:Float = 198;
  public static inline final FRONT_Y:Float = -160;
  public static inline final REAR_Y:Float = 220;
  public static inline final RING_TOP:Float = NOZZLE_Z + 48;
  /** GT2 belts, 20-tooth pulleys. */
  public static inline final TEETH:Int = 20;
  public static inline final BELT_WIDTH:Float = 6;
  public static inline final COLUMN_X:Float = 170;
  public static inline final INNER_X:Float = 145;
  /** Supply of the stepper drivers and the heaters. */
  public static inline final SUPPLY_VOLTS:Float = 24;
  public static inline final MICROSTEPS:Int = 16;
  public static inline final STEP_TICK_HZ:Int = 40000;
  /** What the stepper drivers are set to (amperes per phase): the belt and screw motors', and the extruder's. */
  public static inline final DRIVER_CURRENT:Float = 1.68;
  public static inline final EXTRUDER_DRIVER_CURRENT:Float = 1.0;
  /** Belt damping assumption; fixed EI shaping is derived from the complete physical stiffness range in the preview. */
  public static inline final SHAPER_DAMPING:Float = 0.1;
  /** The bed's screws: a Tr8x2 thread of four starts, so one turn lifts the bed 8 mm. */
  public static function zThread():LeadScrewThread return LeadScrewThread(MetricTrapezoidal, 8, 2, 4);
  /** Where the three bed screws stand. */
  public static final SCREWS:Array<{id:String, x:Float, y:Float}> = [
    {id: "screwZRearLeft", x: -140, y: 130},
    {id: "screwZRearRight", x: 140, y: 130},
    {id: "screwZFront", x: 0, y: -130}
  ];

  public final motor:NemaStepper;
  public final specs:Array<PrinterAxisSpec> = [
    {id: "x", lower: 0, upper: BED, initial: BED / 2},
    {id: "y", lower: 0, upper: BED, initial: BED / 2},
    {id: "z", lower: 0, upper: Z_TRAVEL, initial: 10}
  ];
  /** Pitch radius of the belt pulleys, in millimetres. */
  public final pulleyRadius:Float;
  public final hotend = Hotend();
  public final printMaterial:materia.machine.printing.PrintMaterialSpec;
  public final nozzle = Nozzle();
  public final extruder = Extruder();
  public final bed = HeatedBed();
  /** The hotend's heater cartridge and thermistor, and the bed's thermistor: the parts the print job's heaters are read from. */
  public final cartridge = HeaterCartridge();
  public final hotendThermistor = Thermistor();
  public final bedThermistor = Thermistor();
  public static inline final HOTEND_THERMISTOR_CHANNEL:Int = 0;
  public static inline final BED_THERMISTOR_CHANNEL:Int = 1;
  /** Assumed controller NTC input circuit; 30 x 20 x 4 mm is its generic envelope. */
  public final thermistorInput:materia.machine.control.ThermistorInput;
  /** Pinion on the extruder motor and the gear on the hobbed shaft: a 3:1 reduction. */
  public final pinion = SpurGear(0.5, 18, 6, SpurGear.STANDARD_PRESSURE_ANGLE, 0, 0, 5);
  public final bigGear = SpurGear(0.5, 54, 6, SpurGear.STANDARD_PRESSURE_ANGLE, 0, 0, 5);
  /** Belt levels (pulley bottoms) of belts A and B, and the carriage's belt clamp. */
  public final levelA:Float;
  public final levelB:Float;
  var driverIndex:Int = 0;
  var supplyAdded:Bool = false;

  public function new(?frontEnd:materia.machine.control.ThermistorInput,
      ?material:materia.machine.printing.PrintMaterialSpec) {
    super();
    printMaterial = material ?? materia.machine.printing.PrintMaterialSpec.assumedPla175();
    thermistorInput = frontEnd ?? materia.machine.control.ThermistorInput(4700,
      materia.machine.control.power.DcVoltage(3.3),
      2,
      30,
      20,
      4);
    thermistorInput.inputName(BED_THERMISTOR_CHANNEL);
    motor = NemaStepper.frame(17);
    final shaft = motor.variant.shaftLength;
    pulleyRadius = TimingPulley.profileDimensions(GT2).pitch * TEETH / (2 * Math.PI);
    final motorPlateTop = RING_TOP + 6;
    final motorFace = motorPlateTop + motor.bodyLength;
    levelA = motorFace + shaft - BELT_WIDTH - 1;
    levelB = levelA - BELT_WIDTH - 1;
    group("Frame");
    final R = pulleyRadius;
    final profile = TSlotExtrusion.forProfile(PROFILE);
    final up = [0.0, 0, 1];
    final alongX = [1.0, 0, 0];
    final alongY = [0.0, 1, 0];
    final front = [0.0, -1, 0];
    final vertical = [0.0, 0, 1];
    final railSpec = LinearRailBlock.metric(RAIL).spec;
    final zSpec = LinearRailBlock.metric(Z_RAIL).spec;
    final carriageSpec = LinearRailBlock.metric(CARRIAGE_RAIL).spec;
    final memberY0 = FRONT_Y - 10;
    final memberLength = REAR_Y - FRONT_Y + 20;

    // ---- Frame: two rings and four posts, a base plate under the bed's motors. -------------------------------
    final postLength = RING_TOP - 20 - 20;
    for (level in [{name: "Bottom", z: 0.0}, {name: "Top", z: RING_TOP - 20}]) {
      for (side in [-1, 1]) {
        final name = side < 0 ? "Left" : "Right";
        place('side${level.name}$name',
          GantryExtrusion(profile, memberLength),
          AxisBuilder.orient(side * RAIL_X, memberY0, level.z + 10, up, alongY));
      }
      for (entry in [{name: "Front", y: FRONT_Y}, {name: "Rear", y: REAR_Y}]) {
        place('cross${level.name}${entry.name}',
          GantryExtrusion(profile, 2 * (RAIL_X - 10)),
          AxisBuilder.orient(-(RAIL_X - 10), entry.y, level.z + 10, up, alongX));
      }
    }
    for (x in [-1, 1]) {
      for (entry in [{name: "Front", y: FRONT_Y}, {name: "Rear", y: REAR_Y}]) {
        place('post${x < 0 ? "Left" : "Right"}${entry.name}',
          GantryExtrusion(profile, postLength),
          AxisBuilder.orient(x * RAIL_X, entry.y, 20, front, vertical));
      }
    }
    final baseDepth = REAR_Y - FRONT_Y - 20;
    place("basePlate",
      GantryPlate("PRINTER-BASE", "Base plate", 2 * (RAIL_X - 10), baseDepth, 6),
      AssemblyFrames.translation(0, (FRONT_Y + REAR_Y) / 2, 20));

    // ---- Y: the gantry on two rails on the top ring. ------------------------------------------------------------
    final railTop = RING_TOP + railSpec.railHeight;
    final railLength = 350.0;
    final railStart = (FRONT_Y + REAR_Y) / 2 - railLength / 2;
    for (side in [-1, 1]) {
      final name = side < 0 ? "Left" : "Right";
      place('railY$name',
        LinearRail.metric(RAIL, railLength),
        AxisBuilder.orient(side * RAIL_X, railStart, railTop, up, alongY));
    }
    final gy = MACHINE_ZERO_Y + TOOL_OFFSET_Y;
    final ySpec = specs[1];
    final xSpec = specs[0];
    final zAxis = specs[2];
    slide(ySpec,
      "railYLeft",
      "blockYLeft",
      LinearRailBlock.metric(RAIL),
      AxisBuilder.orient(-RAIL_X, gy, railTop, up, alongY),
      {x: 0, y: 1, z: 0});
    final blockTop = RING_TOP + railSpec.blockHeight;
    final bracketHeight = 6.0;
    attach("bracketLeft",
      GantryPlate("PRINTER-GANTRY-BRACKET", "Gantry bracket", 72, 36, bracketHeight),
      AssemblyFrames.translation(-RAIL_X + 15, gy, blockTop),
      "blockYLeft");
    final barHeight = 40.0;
    final barBase = blockTop;
    final barLength = 2 * RAIL_X - 40;
    attach("crossbar",
      GantryExtrusion(TSlotExtrusion.forProfile("HFS5-2040"), barLength),
      AxisBuilder.orient(-barLength / 2, gy + 20, barBase + barHeight / 2, up, alongX),
      "bracketLeft");
    attach("bracketRight",
      GantryPlate("PRINTER-GANTRY-BRACKET", "Gantry bracket", 72, 36, bracketHeight),
      AssemblyFrames.translation(RAIL_X - 15, gy, blockTop),
      "crossbar");
    attach("blockYRight",
      LinearRailBlock.metric(RAIL),
      AxisBuilder.orient(RAIL_X, gy, railTop, up, alongY),
      "bracketRight");

    // ---- The belts and their motors, as on the plotter: one belt each, on two levels, A above B. ---------------
    final beltA = TimingBelt(GT2,
      BELT_WIDTH,
      [
        BeltWrap(-INNER_X, gy, R, 1),
        BeltWrap(COLUMN_X - 2 * R, gy - 2 * R, R, -1),
        BeltWrap(COLUMN_X, FRONT_Y, R, 1),
        BeltWrap(COLUMN_X, REAR_Y, R, 1),
        BeltWrap(-INNER_X, REAR_Y, R, 1)
      ],
      null,
      0.0,
      SHAPER_DAMPING);
    final beltB = TimingBelt(GT2,
      BELT_WIDTH,
      [
        BeltWrap(INNER_X, gy, R, -1),
        BeltWrap(-(COLUMN_X - 2 * R), gy - 2 * R, R, 1),
        BeltWrap(-COLUMN_X, FRONT_Y, R, -1),
        BeltWrap(-COLUMN_X, REAR_Y, R, -1),
        BeltWrap(INNER_X, REAR_Y, R, -1)
      ],
      null,
      0.0,
      SHAPER_DAMPING);
    group("XY motion");
    attach("beltA", beltA, AssemblyFrames.translation(0, 0, levelA), "sideTopLeft");
    attach("beltB", beltB, AssemblyFrames.translation(0, 0, levelB), "sideTopLeft");
    for (entry in [{id: "A", x: COLUMN_X}, {id: "B", x: -COLUMN_X}]) {
      final plate = 'motorPlate${entry.id}';
      attach(plate,
        GantryPlate("PRINTER-MOTOR-PLATE", "Motor plate", 60, 60, 6),
        AssemblyFrames.translation(entry.x, REAR_Y - 5, RING_TOP),
        "crossTopRear");
      attach('motor${entry.id}',
        entry.id == "A" ? motor : NemaStepper.frame(17),
        AxisBuilder.orient(entry.x, REAR_Y, motorFace, [0.0, 1, 0], up),
        plate);
    }
    final pinLength = levelA + BELT_WIDTH + 2 - RING_TOP;
    final wraps = [beltA.wraps(), beltB.wraps()];
    final beltIds = ["A", "B"];
    final belts = [beltA, beltB];
    final levels = [levelA, levelB];
    // Wrap 0 and 1 of each belt are the gantry's idlers, 2 the front idler, 3 the driving pulley, 4 the rear idler.
    final frameWraps = [2, 3, 4];
    final initialX = specs[0].initial;
    final initialY = specs[1].initial;
    for (b in 0...2) {
      final letter = beltIds[b];
      final belt = belts[b];
      final level = levels[b];
      final loop = wraps[b];
      for (w in frameWraps) {
        final wrap = loop[w];
        final id = if (w == 3) 'pulley$letter' else 'idler$letter${w == 2 ? "Front" : "Rear"}';
        final pose = AssemblyFrames.translation(wrap.x, wrap.y, level);
        var parent = 'motor$letter';
        if (w != 3) {
          parent = '${id}Pin';
          attach(parent,
            GantryIdlerPin("PRINTER-IDLER-PIN", motor.variant.shaftDiameter, pinLength),
            AssemblyFrames.translation(wrap.x, wrap.y, RING_TOP),
            w == 2 ? "crossTopFront" : "crossTopRear");
        }
        hang(id, beltPulley(), pose, parent);
        turnCoreXyPulley({
          id: id,
          parent: parent,
          beltId: 'belt$letter',
          belt: belt,
          wrap: wrap,
          onFrame: true,
          driving: w == 3,
          initialX: initialX,
          initialY: initialY
        });
      }
    }
    // Each stepper turns its belt's driving pulley.
    for (letter in beltIds) addMotor('motor$letter', 'pulley$letter-turn', 'motor$letter', addDriver('motor$letter'));
    // The gantry's brackets carry the idlers of both belts at that end.
    for (b in 0...2) {
      final letter = beltIds[b];
      final loop = wraps[b];
      final level = levels[b];
      for (w in 0...2) {
        final wrap = loop[w];
        final id = 'idler$letter${w == 0 ? "Start" : "End"}';
        final pin = '${id}Pin';
        final bracket = wrap.x < 0 ? "bracketLeft" : "bracketRight";
        attach(pin,
          GantryIdlerPin("PRINTER-CORNER-IDLER-" + letter, motor.variant.shaftDiameter,
          level + BELT_WIDTH + 2 - (blockTop + bracketHeight)),
          AssemblyFrames.translation(wrap.x, wrap.y, blockTop + bracketHeight),
          bracket);
        hang(id, beltPulley(), AssemblyFrames.translation(wrap.x, wrap.y, level), pin);
        turnCoreXyPulley({
          id: id,
          parent: pin,
          beltId: 'belt$letter',
          belt: belts[b],
          wrap: wrap,
          onFrame: false,
          driving: false,
          initialX: initialX,
          initialY: initialY
        });
      }
    }

    // ---- X: the carriage on a rail along the crossbar's front face. -----------------------------------------------
    final xc = MACHINE_ZERO_X;
    final railXFace = gy + 10 - railSpec.railHeight;
    final railXLength = barLength - 20;
    final railZ = barBase + barHeight / 2;
    attach("railX",
      LinearRail.metric(RAIL, railXLength),
      AxisBuilder.orient(-railXLength / 2, railXFace, railZ, front, alongX),
      "crossbar");
    slide(xSpec,
      "railX",
      "blockX",
      LinearRailBlock.metric(CARRIAGE_RAIL),
      AxisBuilder.orient(xc, railXFace, railZ, front, alongX),
      {x: 1, y: 0, z: 0});
    final blockFront = railXFace - (carriageSpec.blockHeight - railSpec.railHeight);
    final plateBase = NOZZLE_Z + 35;
    final plateHeight = levelB - 3 - plateBase;
    final plateY = blockFront - 3;
    attach("carriagePlate",
      GantryPlate("PRINTER-CARRIAGE", "Carriage plate", 30, 6, plateHeight),
      AssemblyFrames.translation(xc, plateY, plateBase),
      "blockX");
    final padBase = plateBase + plateHeight;
    final padTop = levelA + BELT_WIDTH + 2;
    attach("clamp",
      GantryPlate("PRINTER-BELT-CLAMP", "Belt clamp", 24, 9, padTop - padBase),
      AssemblyFrames.translation(xc, blockFront - 4.5, padBase),
      "carriagePlate");
    for (b in 0...2) {
      final letter = b == 0 ? "A" : "B";
      final clampPose = zeroPoses.get("clamp");
      if (clampPose == null) throw "CoreXY printer has no zero pose for clamp";
      addMemberConnector("clamp",
        "belt" + letter,
        AssemblyFrames.compose(AssemblyFrames.inverse(clampPose),
        AssemblyFrames.translation(xc, gy - R, b == 0 ? levelA : levelB)));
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

    // ---- The toolhead: nozzle, hotend, heater, thermistor, extruder, fans and the probe. -----------------------------
    final nx = xc;
    final ny = gy - TOOL_OFFSET_Y;
    final nozzleHeight = nozzle.spec.coneHeight + nozzle.spec.hexHeight;
    final blockBottom = NOZZLE_Z + nozzleHeight;
    final blockHeight = hotend.spec.blockHeight;
    final mountZ = blockBottom + blockHeight + hotend.spec.heatsinkLength - 12;
    attach("toolheadMount",
      GantryPlate("PRINTER-HOTEND-MOUNT", "Hotend mount", 30, plateY - 3 - (ny - 13), 20),
      AssemblyFrames.translation(nx, (plateY - 3 + ny - 13) / 2, mountZ),
      "carriagePlate");
    group("Toolhead");
    attach("hotend", hotend, AssemblyFrames.translation(nx, ny, blockBottom), "toolheadMount");
    attach("nozzle", nozzle, AssemblyFrames.translation(nx, ny, NOZZLE_Z), "hotend");
    attach("cartridge",
      cartridge, AxisBuilder.orient(nx, ny - 10, blockBottom + blockHeight / 2, up, alongY), "hotend");
    attach("thermistor",
      hotendThermistor,
      AxisBuilder.orient(nx - 20, ny, blockBottom + blockHeight / 2 + 3, up, alongX),
      "hotend");
    // The heatsink fan blows across the heatsink from the right; the blower lies beside the block, its outlet towards the nozzle.
    attach("hotendFan",
      Fan("FAN-4010-24V"),
      AxisBuilder.orient(nx + 11, ny, blockBottom + blockHeight + 10, up, alongX),
      "toolheadMount");
    attach("partBlower",
      Fan("BLOWER-5015-24V"),
      AxisBuilder.orient(nx - 50, ny, blockBottom + 6, alongY, up),
      "toolheadMount");
    addExtruder(nx, ny, mountZ + 34.5, plateY - 3);

    // ---- Z: the bed on three screws and two MGN9 rails on the rear posts. --------------------------------------------
    addBed(zAxis, zSpec, shaft);
    withGroup("Electrical",
      () -> attach("thermistorInput", thermistorInput, AssemblyFrames.translation(140, FRONT_Y + 80, 26), "basePlate"));
    connectPorts("hotend-thermistor-input",
      "thermistor",
      "signal",
      "thermistorInput",
      thermistorInput.inputName(HOTEND_THERMISTOR_CHANNEL));
    connectPorts("bed-thermistor-input",
      "bedThermistor",
      "signal",
      "thermistorInput",
      thermistorInput.inputName(BED_THERMISTOR_CHANNEL));

    // ---- Switches, drivers and the supply. -----------------------------------------------------------------------------
    group("Homing");
    addHoming({
      xSpec: xSpec,
      ySpec: ySpec,
      zSpec: zAxis,
      gy: gy,
      xc: xc,
      railZ: railZ,
      plateY: plateY,
      blockTop: blockTop
    });
    homeAfter("x", ["z"]);
    homeAfter("y", ["z"]);
    exposeConnector("nozzleTip", "nozzle", "tip");
    exposeConnector("bedSurface", "bed", "surface");
  }

  /** A GT2 pulley of the printer's size, bored for the motor shaft. */
  function beltPulley():TimingPulley return TimingPulley(GT2, TEETH, motor.variant.shaftDiameter, BELT_WIDTH);

  // ---- the extruder --------------------------------------------------------------------------------------------------

  /**
   * The extruder housing sits in front of the hotend's mount on the filament axis; its pancake motor is on its front
   * face, beside the hobbed shaft, and a small pinion drives the gear on that shaft. The gear's angle is the
   * extruder joint `e`; the motor's shaft follows it, three times as far, through the gear mesh.
   */
  function addExtruder(nx:Float, ny:Float, zE:Float, plateFront:Float):Void {
    group("Extruder");
    final up = [0.0, 0, 1];
    final alongY = [0.0, 1, 0];
    final spec = extruder.spec;
    final shaftX = nx + spec.hobDiameter / 2 + spec.filamentDiameter / 2;
    final distance = (pinion.pitchDiameter + bigGear.pitchDiameter) / 2;
    attach("extruderMountPlate",
      GantryPlate("PRINTER-EXTRUDER-MOUNT", "Extruder mount", 42, plateFront - (ny + 11), spec.height),
      AssemblyFrames.translation(nx, (plateFront + ny + 11) / 2, zE - spec.height / 2),
      "carriagePlate");
    attach("extruder", extruder, AssemblyFrames.translation(nx, ny, zE), "extruderMountPlate");
    final pancake = NemaStepper.model("17HS08-1004S");
    final motorShaft = shaftX + distance;
    final gearFront = ny - 11 - 6;
    // The motor stands on the front of the gears with its shaft pointing back into the housing.
    attach("motorE", pancake, AxisBuilder.orient(motorShaft, gearFront - 1, zE, up, [0.0, 1, 0]), "extruder");
    // The gear on the hobbed shaft: the joint `e`.
    hang("extruderGear", bigGear, AxisBuilder.orient(shaftX, gearFront, zE, up, alongY), "extruder");
    addMateOnAxis("e",
      "continuous",
      "extruder",
      "to-extruderGear",
      "extruderGear",
      "attach-extruderGear",
      {axis: AssemblyVector(0, 1, 0)});
    hang("extruderPinion", pinion, AxisBuilder.orient(motorShaft, gearFront, zE, up, alongY), "motorE");
    addMateOnAxis("motorE-turn",
      "continuous",
      "motorE",
      "to-extruderPinion",
      "extruderPinion",
      "attach-extruderPinion",
      {axis: AssemblyVector(0, 1, 0)});
    addTransmission("extruder-gear",
      "e",
      "motorE-turn",
      Transmission.GearMesh("extruderGear", "extruderPinion"),
      SenseTools.fromAlignment(1));
    addMotor("motorE", "motorE-turn", "motorE", addDriver("motorE"));
  }

  // ---- the bed ------------------------------------------------------------------------------------------------------

  function addBed(axis:PrinterAxisSpec,
      railSpec:materia.machine.motion.LinearRailProfile.LinearRailProfileSpec, _shaft:Float):Void {
    group("Z bed");
    final up = [0.0, 0, 1];
    final vertical = [0.0, 0, 1];
    final alongY = [0.0, 1, 0];
    final thread = zThread();
    final bedTop = NOZZLE_Z;
    final supportBottom = bedTop - bed.thickness() - 6;
    final carrierBottom = supportBottom - 8;
    // Two MGN9 rails on the faces of the rear posts, and the blocks that carry the bed's frame.
    final postFront = REAR_Y - 10;
    final railLength = 360.0;
    final railBottom = 62.0;
    final blockMid = carrierBottom + 4;
    var first = true;
    for (side in [-1, 1]) {
      final name = side < 0 ? "Left" : "Right";
      final rail = 'railZ$name';
      place(rail,
        LinearRail.metric(Z_RAIL, railLength),
        AxisBuilder.orient(side * RAIL_X, postFront, railBottom, [0.0, -1, 0], vertical));
      if (first) {
        slide(axis,
          rail,
          'blockZ$name',
          LinearRailBlock.metric(Z_RAIL),
          AxisBuilder.orient(side * RAIL_X, postFront, blockMid, [0.0, -1, 0], vertical),
          {x: 0, y: 0, z: -1});
        first = false;
      }
    }
    // Each wing butts against its block's mounting face (the block stands `blockHeight` in front of the post's face), so it
    // reaches forward under the carrier and stays clear of the post and the rail behind the block.
    final wingWidth = 40.0;
    final wingDepth = 70.0;
    final wingRear = postFront - railSpec.blockHeight;
    attach("wingLeft",
      GantryPlate("PRINTER-BED-WING", "Bed wing", wingWidth, wingDepth, 8),
      AssemblyFrames.translation(-RAIL_X, wingRear - wingDepth / 2, carrierBottom),
      "blockZLeft");
    attach("carrier",
      GantryPlate("PRINTER-BED-CARRIER", "Bed carrier", 360, 300, 8),
      AssemblyFrames.translation(0, -10, carrierBottom),
      "wingLeft");
    attach("wingRight",
      GantryPlate("PRINTER-BED-WING", "Bed wing", wingWidth, wingDepth, 8),
      AssemblyFrames.translation(RAIL_X, wingRear - wingDepth / 2, carrierBottom),
      "carrier");
    attach("blockZRight",
      LinearRailBlock.metric(Z_RAIL),
      AxisBuilder.orient(RAIL_X, postFront, blockMid, [0.0, -1, 0], vertical),
      "wingRight");
    attach("bedSupport",
      GantryPlate("PRINTER-BED-SUPPORT", "Bed support", 250, 250, 6),
      AssemblyFrames.translation(0, 0, supportBottom),
      "carrier");
    attach("bed", bed, AssemblyFrames.translation(0, 0, bedTop), "bedSupport");
    // Where the print is laid: at the machine's zero, the bed's front left corner at its surface.
    attach("printed", PrintedPart(), AssemblyFrames.translation(MACHINE_ZERO_X, MACHINE_ZERO_Y, bedTop), "bed");
    attach("bedThermistor",
      bedThermistor,
      AxisBuilder.orient(110, 0, bedTop - bed.thickness(), up, alongY),
      "bedSupport");
    // Three screws, each on its own motor standing on the base plate.
    final motorBase = 26.0;
    final motorBody = motor.bodyLength;
    final screwBottom = motorBase + motorBody + motor.variant.shaftLength;
    final screwLength = carrierBottom + 8 + 6 - screwBottom + 12;
    final driverFor = addDriver;
    for (entry in SCREWS) {
      final motorId = 'motor' + entry.id.removePrefix("screw");
      attach(motorId,
        NemaStepper.frame(17),
        AxisBuilder.orient(entry.x, entry.y, motorBase, [0.0, 1, 0], up),
        "basePlate");
      driveScrew({
        axis: axis,
        id: entry.id,
        motor: motorId,
        screw: LeadScrew(thread, screwLength),
        pose: AxisBuilder.orient(entry.x, entry.y, screwBottom, [0.0, 1, 0], up),
        along: up,
        flangedNut: false,
        driverForMotor: driverFor
      });
      mountNut(entry.id, "carrier", AxisBuilder.orient(entry.x, entry.y, carrierBottom + 8, [0.0, 1, 0], up));
    }
  }

  // ---- homing -------------------------------------------------------------------------------------------------------

  /**
   * X: a roller switch on the crossbar at the carriage's left, pressed by a flag on the carriage plate. Y: a roller
   * switch beside the left rail, pressed by a flag on the gantry's left bracket. Z: an inductive probe on the toolhead,
   * over the bed's middle at the joints' start, whose trip is the bed surface 1 mm below the nozzle tip.
   */
  function addHoming(layout:PrinterHomingLayout):Void {
    addHomeSwitch({
      drawingNamespace: "PRINTER",
      axis: layout.xSpec,
      suffix: "X",
      fixed: "crossbar",
      moving: "carriagePlate",
      point: [layout.xc - 24.0, layout.plateY, layout.railZ - 6.0],
      size: [8.0, 8.0, 12.0],
      direction: [1.0, 0, 0],
      side: -1,
      transverse: [0.0, 1, 0]
    });
    addHomeSwitch({
      drawingNamespace: "PRINTER",
      axis: layout.ySpec,
      suffix: "Y",
      fixed: "sideTopLeft",
      moving: "bracketLeft",
      point: [-RAIL_X - 2.0, layout.gy - 22.0, layout.blockTop + 6.0],
      size: [8.0, 8.0, 10.0],
      direction: [0.0, 1, 0],
      side: -1,
      transverse: [1.0, 0, 0]
    });
    // Z homes with the bed lowered, so that X and Y never find the nozzle over a bed that is up: an inductive
    // sensor on a pillar from the base plate senses a steel flag under the bed's carrier. Pre-homing the bed
    // away from the nozzle is also why a probe at the nozzle cannot be the home switch: it would trip inside
    // the travel, and a home switch must trip beyond it, in the room before the end stop.
    addHomeSwitch({
      drawingNamespace: "PRINTER",
      axis: layout.zSpec,
      suffix: "Z",
      fixed: "basePlate",
      moving: "carrier",
      point: [60.0, -60.0, carrierBottomZero() - 6.0],
      size: [12.0, 12.0, 6.0],
      direction: [0.0, 0, -1],
      side: 1,
      transverse: [1.0, 0, 0],
      inductive: true
    });
    // A probe beside the nozzle for levelling the bed: its face is a millimetre above the nozzle tip.
    final probe = ProximitySwitch();
    final nx = layout.xc;
    final ny = layout.gy - TOOL_OFFSET_Y;
    final face = NOZZLE_Z + PROBE_FACE_ABOVE_TIP;
    attach("probeMount",
      GantryPlate("PRINTER-PROBE-MOUNT", "Probe mount", 30, 20, 6),
      AssemblyFrames.translation(nx + PROBE_X - 5, ny + PROBE_Y, face + probe.spec.length - 6),
      "toolheadMount");
    attach("probe",
      probe,
      AxisBuilder.orient(nx + PROBE_X, ny + PROBE_Y, face + probe.spec.length, [1.0, 0, 0], [0.0, 0, -1]),
      "probeMount");
  }

  /** Underside of the bed's carrier with the bed up. */
  static function carrierBottomZero():Float return NOZZLE_Z - 5.5 - 6 - 8;

  /** How far above the nozzle tip the probe's face sits; the probe trips when the bed is its sensing distance below. */
  public static inline final PROBE_FACE_ABOVE_TIP:Float = 1.0;
  /** Where the probe stands relative to the nozzle, millimetres: to the right of it and a little in front. */
  public static inline final PROBE_X:Float = 38;
  public static inline final PROBE_Y:Float = -4;

  // ---- electronics --------------------------------------------------------------------------------------------------

  /** Drivers live on the base plate, apart from the carriage. */
  function addDriver(motorId:String):String {
    final id = motorId + "Driver";
    if (!supplyAdded) {
      withGroup("Electrical", () -> attach("powerSupply",
        PowerSupply(materia.machine.control.power.DcVoltage(SUPPLY_VOLTS), materia.machine.control.power.DcCurrent(20),
        8),
        AssemblyFrames.translation(0, FRONT_Y + 40, 26),
        "basePlate"));
      supplyAdded = true;
    }
    final extruderMotor = motorId == "motorE";
    withGroup("Electrical", () -> attach(id,
      MotorDriver("GENERIC-TMC2209",
      materia.machine.control.power.PhaseRmsCurrent(extruderMotor ? EXTRUDER_DRIVER_CURRENT : DRIVER_CURRENT),
      MICROSTEPS),
      AssemblyFrames.translation(-120 + 40 * driverIndex++, FRONT_Y + 80, 26),
      "basePlate"));
    connectPorts('$id-power', "powerSupply", 'power$driverIndex', id, "power");
    return id;
  }

  public static function noseAt(x:Float, y:Float, z:Float):{x:Float, y:Float, z:Float} return {
    x: MACHINE_ZERO_X + x,
    y: MACHINE_ZERO_Y + y,
    z: NOZZLE_Z + z
  };
}

/** Travel of one axis, in millimetres. */
typedef PrinterAxisSpec = materia.machine.assembly.AxisBuilder.AxisSpec;
