package materia.machine.testing;

import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.assembly.AxisBuilder;
import materia.machine.assembly.AxisBuilder.AxisSpec;
import materia.machine.assembly.AxisBuilder.AxisSwitchRole;
import materia.machine.assembly.MachineAssembly.AssemblyBomMass;
import materia.machine.assembly.RackMount;
import materia.machine.assembly.Transmission;
import materia.machine.component.BomRevision;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentNumberKey;
import materia.machine.component.Dimension;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.component.Procurement.ProcurementCodec;
import materia.machine.component.ProcurementIntent;
import materia.machine.control.CncController;
import materia.machine.foam.HotWire;
import materia.machine.foam.TensionSpring;
import materia.machine.foam.WireComb;
import materia.machine.foam.WireSupply;
import materia.machine.hmi.EmergencyStop;
import materia.machine.motion.BallNut;
import materia.machine.motion.BallScrew;
import materia.machine.motion.CableChain;
import materia.machine.motion.CableChainTrough;
import materia.machine.motion.LinearRail;
import materia.machine.motion.LinearRailBlock;
import materia.machine.motion.MotorDriver;
import materia.machine.motion.NemaStepper;
import materia.machine.motion.PowerSupply;
import materia.machine.motion.ScrewSupportUnit;
import materia.machine.motion.ShaftCoupling;
import materia.machine.control.power.PowerCable;
import materia.machine.control.power.PowerSwitch;
import materia.machine.standard.ClearanceFit;
import materia.machine.structural.FlatBar;
import materia.machine.structural.FrameAssembly;
import materia.machine.structural.FrameAssembly.StructuralProfile;
import materia.machine.structural.RectTube;
import materia.machine.structural.RectTubeMember;
import materia.machine.structural.SeatedPlate;
import materia.machine.structural.SeatedPlate.PlateSeat;
import materia.machine.structural.StructuralFrame;
import materia.machine.structural.StructuralFrame.FrameJoining;
import materia.machine.structural.StructuralFrame.FrameJoint;
import materia.machine.structural.TSlotExtrusion;
import materia.machine.structural.WeldedFrame.FrameSeat;
import materia.machine.motion.transmission.Rack;
import materia.machine.motion.transmission.SpurGear;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** SFU1605 ball screw with a 12 mm BK12 input journal and a 10 mm BF12 floating journal. */
class FoamBallScrew extends BallScrew {
  public function new(length:Float) {
    super(length);
    declareDrawingNumber('FOAM-SFU1605-BF12-L${Dimension.format(length)}');
    addFacet(ProcurementIntent(Buy(null, null, null), [
      ProcurementCodec.requirement("diameter", "mm", null, null, 16),
      ProcurementCodec.requirement("lead", "mm", null, null, 5),
      ProcurementCodec.requirement("length", "mm", null, null, length),
      ProcurementCodec.requirement("floatingJournalDiameter", "mm", null, null, 10)
    ]));
  }

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final jIn = BallScrew.JOURNAL_DIAMETER / 2;
    final jOut = ScrewSupportUnit.bf12().boreDiameter / 2;
    final input = inputJournalLength;
    final output = totalLength - outputJournalLength;
    final end = totalLength;
    final race = thread.screwDiameter / 2;
    if (detail == Envelope) {
      return threadedRace(b, materia.machine.motion.LeadScrew.turnedSections([
        {r: jIn, z1: input, name: "input-journal"},
        {r: race, z1: output, name: "race"},
        {r: jOut, z1: end, name: "output-journal"}
      ]).turned(b), detail);
    }
    final section = materia.cad.parametric.recording.Outline(0, 0).line(jIn - 0.6, 0).line(jIn, 0.6).to("input-journal",
      jIn, input - 1.2).line(jIn - 0.3, input - 0.8).line(jIn - 0.3, input).line(race, input).to("race", race,
      output).line(jOut - 0.3, output).line(jOut - 0.3, output + 0.8).line(jOut, output + 1.2).to("output-journal",
      jOut, end - 4.2).line(jOut - 0.4, end - 4.2).to("ring-groove", jOut - 0.4, end - 3.2).line(jOut,
      end - 3.2).line(jOut, end - 0.6).line(jOut - 0.6, end).line(0, end).close();
    return threadedRace(b, section.turned(b), detail);
  }

  override public function revisionFingerprint():Null<String>
    return BomRevision.fingerprint(["FOAM-SFU1605-BF12", materialSpec(), ComponentNumberKey.encode(totalLength)]
      .join("|"), 1);

  override public function componentType():Null<materia.machine.component.ComponentType> return null;
}

/**
 * Surface-mount 68 mm enclosure box carrying a panel-mounted `materia.machine.hmi.EmergencyStop` on its top lid and wired
 * into the enable signal chain (`in` -> `out`). Its 60 x 60 x 61 mm interior leaves clear room for the E-stop's
 * latching base and NC contact block behind the 3 mm lid.
 */
class EmergencyStopBox extends MachineComponent {
  public static inline final SIZE:Float = 68;
  public static inline final WALL:Float = 4;
  public static inline final LID:Float = 3;
  public static inline final PANEL_HOLE:Float = 22.3;

  public function new() {
    super("FOAM-ESTOP-BOX-68", "Surface-mount emergency stop enclosure, 68 mm cube", "plastic", true);
    declareDrawingNumber("FOAM-ESTOP-BOX-68");
    addFacet(ProcurementIntent(Buy(null, null, null), [
      ProcurementCodec.requirement("size", "mm", null, null, SIZE),
      ProcurementCodec.requirement("panelHole", "mm", null, null, PANEL_HOLE)
    ]));
    addFacet(EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("panel", Mount, AssemblyFrames.axial(0, 0, SIZE));
    addPort({name: "in", kind: Signal, role: Consumer, iface: Unspecified, required: true});
    addPort({name: "out", kind: Signal, role: Supply, iface: Unspecified, required: false});
    addBridge("in", "out");
  }

  override public function revisionFingerprint():Null<String>
    return BomRevision.fingerprint("FOAM-ESTOP-BOX-68|" + materialSpec(), 1);

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final half = SIZE / 2;
    final outer = b.label(b.boxBetween(-half, half, -half, half, 0, SIZE), "Box");
    if (detail == Envelope) return outer;
    final inner = half - WALL;
    return b.label(b.cutAll(outer, [
      b.boxBetween(-inner, inner, -inner, inner, WALL, SIZE - LID),
      b.cylinderZ(PANEL_HOLE / 2, SIZE - LID - 1, SIZE + 1)
    ], [
      "Cavity",
      "Panel hole"
    ]), "Enclosure");
  }
}

/**
 * A 4-axis hot-wire foam cutter of the cheap Chinese EPS cutter class (reference: the Rhino R-E1330 listing): a welded
 * steel tube frame with a foam table in the middle, and on each side a carriage running along the frame on two rails,
 * driven by a stepper through a rack and pinion, carrying a column whose vertical slide a stepper drives through a ball
 * screw. Each slide holds a toothed copper comb bar on two arms; the wires run between the two combs' slits, and on the
 * right side each wire ends on a tension spring behind the comb.
 *
 * Joints `x` and `y` move the left (-Y) end of the wires, `u` and `v` the right (+Y) end, in machine millimetres: `x` and
 * `u` along the machine from the start of travel, `y` and `v` the height of slot 0's wire above the table. The assembly
 * frame has the floor at z = 0, the machine's length along X and the wires along Y, centred on the origin.
 *
 * Every part mounts on a seat of what carries it, by its own connector (a rail by its base, a carriage plate on its
 * blocks' tops, a motor by its face): the plates, the frame and the column own the layout, and a part's pose follows from
 * its seat. Parts a mechanism places keep that place: a rack under its pinion (`driveRack`), a screw on its motor's
 * coupling, home switches beyond the travel. `AssemblyIntegrity` checks that each of them touches what holds it.
 *
 * The wires are not rigid members: each runs straight between its two combs wherever the axes put them, and its spring
 * takes up the change in length. They are BOM lines (`HotWire`) whose mass rides on the left comb. The combs' front faces
 * (`wirePlaneY`) are the planes the wires pivot in.
 */
class FoamCutterFixture extends AxisBuilder {
  /** Travel along the machine and in height, millimetres (assumed from the class's effective cut). */
  public static inline final X_TRAVEL:Float = 2000;
  public static inline final Y_TRAVEL:Float = 1200;
  /** Where a carriage's middle is at `x = 0`. */
  public static inline final X_ZERO:Float = -1000;
  /** The side beams: centre line, section and top. */
  public static inline final SIDE_Y:Float = 1080;
  public static inline final BEAM_WIDTH:Float = 120;
  public static inline final BEAM_HEIGHT:Float = 80;
  public static inline final BEAM_TOP:Float = 420;
  public static inline final FRAME_LENGTH:Float = 2700;
  public static inline final TUBE_WALL:Float = 4;
  /**
   * The side beams' wall: thicker than the other tubes', as their twist under the columns' moment is the frame's largest
   * give (at 4 mm the cut moved 0.10 mm at the steepest taper).
   */
  public static inline final BEAM_WALL:Float = 6;
  /** The foam table on the cross members: its thickness, top (slot 0's wire at `y = 0` lies on it), length and width. */
  public static inline final TABLE_THICKNESS:Float = 40;
  public static inline final TABLE_TOP:Float = 460;
  public static inline final TABLE_LENGTH:Float = 2200;
  public static inline final TABLE_WIDTH:Float = 1300;
  /**
   * The block's locating stop: an L at the table's start corner, outside the wire's travel (the wire reaches down to the
   * table, so nothing may stand on it where the wire goes). Its fence's face along Y is the block's X datum, its arm's
   * face along X the Y datum; their corner is the stock origin. The stop stands `STOP_HEIGHT` and ends `STOP_CLEARANCE`
   * short of the wire's lowest X.
   */
  public static inline final STOCK_ORIGIN_X:Float = -1075;
  public static inline final STOCK_ORIGIN_Y:Float = -620;
  public static inline final STOP_HEIGHT:Float = 30;
  public static inline final STOP_CLEARANCE:Float = 5;
  public static inline final RAIL:String = "HGH15CA";
  /** The two rails of a side stand this far either side of the beam's centre line. */
  public static inline final RAIL_SPREAD:Float = 40;
  /** A carriage's blocks stand this far either side of its middle. */
  public static inline final BLOCK_OFFSET:Float = 110;
  public static inline final CARRIAGE_LENGTH:Float = 320;
  public static inline final CARRIAGE_WIDTH:Float = 200;
  public static inline final CARRIAGE_THICKNESS:Float = 20;
  /** The carriage plate sits this far outboard of the beam's centre line, clear of the slide plate below its top. */
  public static inline final CARRIAGE_OUTSET:Float = 15;
  /** The column: section along X and Y, wall; its middle stands this far inboard of the beam's centre line. */
  public static inline final COLUMN_X:Float = 140;
  public static inline final COLUMN_Y:Float = 100;
  public static inline final COLUMN_WALL:Float = 5;
  public static inline final COLUMN_INSET:Float = 20;
  /** The vertical rails stand this far either side of the column's middle. */
  public static inline final VERTICAL_RAIL_SPREAD:Float = 45;
  /** The slide plate: from this far behind the column's middle to this far ahead of it along X, and its thickness. */
  public static inline final SLIDE_BACK:Float = 100;
  public static inline final SLIDE_FRONT:Float = 150;
  public static inline final SLIDE_THICKNESS:Float = 15;
  /** The comb's arms: the gap they bridge between the slide plate and the comb's back, and their section. */
  public static inline final ARM_REACH:Float = 180;
  public static inline final ARM_WIDTH:Float = 40;
  public static inline final ARM_THICKNESS:Float = 15;
  /**
   * The phenolic blocks between a comb and its arms: the combs carry the wires' current, and on bare metal arms the whole
   * machine would be live.
   */
  public static inline final INSULATOR_THICKNESS:Float = 10;
  /** The mains switchgear's rating, A (the transformer draws about 3.5 A at full power; 25 A is the common size). */
  public static inline final MAINS_SWITCH_AMPS:Float = 25;
  /** The cable from each transformer terminal to its comb: 2.5 mm² (25 A against six wires' 11 A), 3 m (assumed run). */
  public static inline final WIRE_CABLE_AREA:Float = 2.5;
  public static inline final WIRE_CABLE_LENGTH:Float = 3000;
  /** The vertical screw stands this far outboard of the column's inner face; its bearings bolt to the column's front side. */
  public static inline final SCREW_INSET:Float = 30;
  public static inline final SCREW_LENGTH:Float = 1420;
  public static inline final MOTOR_PLATE:Float = 8;
  /** Rack and pinion of the long axes: module, pinion teeth, face width and the rack's bar under its teeth. */
  public static inline final RACK_MODULE:Float = 1.5;
  public static inline final PINION_TEETH:Int = 20;
  public static inline final PINION_WIDTH:Float = 12;
  public static inline final RACK_BAR:Float = 10;
  /** Stepper drivers' supply and microstepping. */
  public static inline final SUPPLY_VOLTS:Float = 48;
  public static inline final MICROSTEPS:Int = 16;
  public static inline final STEP_TICK_HZ:Int = 40000;
  public static inline final WIRE:String = "NICR80-0.4";
  /**
   * The frame's budgets, assumed: the wires' pull may move the cut a fifth of the ±0.5 mm accuracy, and a column's
   * first mode must stay well above the moves' content (a few hertz at 200 mm/s²).
   */
  public static inline final CUT_ERROR_BUDGET:Float = 0.1;
  public static inline final FIRST_MODE_MIN_HZ:Float = 15;
  /** The wire's temperature when cutting EPS (assumed until calibrated), at which the springs hold initial tension. */
  public static inline final WORKING_CELSIUS:Float = 400;
  /** The electronics base stands on the floor off the machine's start end. */
  public static inline final CABINET_X:Float = -1900;
  public static inline final CABINET_Y:Float = -600;

  public final specs:Array<AxisSpec> = [
    {id: "x", lower: 0, upper: X_TRAVEL, initial: X_TRAVEL / 2},
    {id: "y", lower: 0, upper: Y_TRAVEL, initial: 300},
    {id: "u", lower: 0, upper: X_TRAVEL, initial: X_TRAVEL / 2},
    {id: "v", lower: 0, upper: Y_TRAVEL, initial: 300}
  ];
  public final comb = WireComb();
  /** The slots that carry a wire; slot 0 is the base wire the program drives. */
  public final wireSlots:Array<Int>;
  /** What the frame is built from: the reference machine's welded steel, or bolted aluminium extrusion. */
  public final frameFamily:FrameFamily;
  /** The two cables from the transformer to the combs. */
  public final wireCables:Array<PowerCable> = [];
  /** The wires, one per slot in `wireSlots`, cut to the length between the combs. */
  public final wires:Array<HotWire> = [];
  public final spring = TensionSpring();
  public final motor:NemaStepper;
  public final pinion:SpurGear;
  /** |y| of the combs' front faces: the planes the wires pivot in on each side. */
  public final wirePlaneY:Float;
  /** Heights: a carriage's underside and top, a column's top, the slide plate's foot and its blocks' middle at `y = 0`. */
  public final carriageBottom:Float;
  public final carriageTop:Float;
  public final columnTop:Float;
  public final slideFoot:Float;
  public final blockZero:Float;
  final railSpec:materia.machine.motion.LinearRailProfile.LinearRailProfileSpec;
  /** |y| of a column's inner face, of the slide plate's back and front, and of the comb's back. */
  final columnFace:Float;
  final slideBack:Float;
  final slideFront:Float;
  final combBack:Float;
  final slideHeight:Float;
  /** The X motor: its face's |y| and height; the pinion's near face's |y|. */
  final faceY:Float;
  final faceZ:Float;
  final pinionY:Float;
  var driverIndex:Int = 0;

  public function new(?wireSlots:Array<Int>, ?family:FrameFamily) {
    super();
    frameFamily = family ?? WeldedSteel;
    this.wireSlots = wireSlots?.copy() ?? [0];
    if (this.wireSlots.length == 0 || this.wireSlots[0] != 0)
      throw "A foam cutter's first wire is slot 0, the base wire";
    for (index in 1...this.wireSlots.length) {
      if (this.wireSlots[index] <= this.wireSlots[index - 1])
        throw "A foam cutter's wire slots must rise";
    }
    if (TABLE_TOP != BEAM_TOP + TABLE_THICKNESS)
      throw "The foam table lies on the cross members, which are flush with the beams' tops";
    motor = NemaStepper.frame(23);
    pinion = pinionPart();
    railSpec = LinearRailBlock.metric(RAIL).spec;
    carriageBottom = BEAM_TOP + railSpec.blockHeight;
    carriageTop = carriageBottom + CARRIAGE_THICKNESS;
    columnFace = SIDE_Y - COLUMN_INSET - COLUMN_Y / 2;
    slideBack = columnFace - railSpec.blockHeight;
    slideFront = slideBack - SLIDE_THICKNESS;
    combBack = slideFront - ARM_REACH;
    wirePlaneY = combBack - comb.thickness;
    slideFoot = TABLE_TOP - comb.firstSlot - ARM_THICKNESS - INSULATOR_THICKNESS;
    slideHeight = comb.height + 2 * (ARM_THICKNESS + INSULATOR_THICKNESS);
    blockZero = slideFoot + slideHeight / 2;
    final nut = BallNut();
    final screwStart = blockZero + Y_TRAVEL + nut.bodyLength / 2 + 65 + BallScrew.INPUT_JOURNAL_LENGTH;
    // The vertical motor stands on a plate on the column's top, its shaft down through the plate to the screw.
    columnTop = screwStart + motor.variant.shaftLength - MOTOR_PLATE;
    // The X motor hangs outboard of the beam, its shaft inboard over the rack on the frame's ledge.
    faceY = SIDE_Y + BEAM_WIDTH / 2 + 20 + motor.variant.shaftLength;
    faceZ = BEAM_TOP - 40;
    pinionY = faceY - (motor.variant.shaftLength - PINION_WIDTH);
    if (motor.variant.shaftLength - 6 - 2 < PINION_WIDTH) throw "The X motor's shaft is too short for its pinion";

    addFrame();
    addElectronicsBase();
    for (sign in [-1, 1]) {
      addCarriage(sign, side(sign), specs[sign < 0 ? 0 : 2]);
      addColumn(sign, side(sign), specs[sign < 0 ? 1 : 3], screwStart);
    }
    addWires();
    addElectronics();
    addHoming();
    addCableChains();
  }

  static function side(sign:Int):String return sign < 0 ? "Left" : "Right";

  static function pinionPart():SpurGear
    return SpurGear(RACK_MODULE, PINION_TEETH, PINION_WIDTH, SpurGear.STANDARD_PRESSURE_ANGLE, 0, 0,
      NemaStepper.frame(23).variant.shaftDiameter);

  // ---- frame and table ------------------------------------------------------------------------------------------------

  /** The frame: two side beams, cross members, legs and a rack ledge along each beam, welded into one part. */
  function addFrame():Void {
    final frame = FrameAssembly();
    final members:Array<String> = [];
    final joints:Array<FrameJoint> = [];
    final steel = frameFamily == WeldedSteel;
    // The frame family: rectangular steel tube welded, or aluminium T-slot extrusion of the same outer sizes
    // bolted through brackets, so every seat stays where it is.
    function section(width:Float, height:Float, wall:Float):StructuralProfile
      return steel ? RectTube(width, height, wall) : TSlotExtrusion.generic(width, height);
    function joining(leg:Float):FrameJoining return steel ? Welded(leg) : Bolted;
    final beamZ = BEAM_TOP - BEAM_HEIGHT / 2;
    final up = Vector(0, 0, 1);
    final crossLength = 2 * (SIDE_Y - BEAM_WIDTH / 2);
    // Cross members restrain the beams' twist under the columns' moment: with crossings only at the table's
    // ends and sixths the cut moved 0.12 mm at the steepest taper, so the long spans each get one more.
    final crossings = [
      -FRAME_LENGTH / 2 + 40,
      -TABLE_LENGTH / 2 + 100,
      -(TABLE_LENGTH / 2 - 100 + TABLE_LENGTH / 6) / 2,
      -TABLE_LENGTH / 6,
      TABLE_LENGTH / 6,
      (TABLE_LENGTH / 2 - 100 + TABLE_LENGTH / 6) / 2,
      TABLE_LENGTH / 2 - 100,
      FRAME_LENGTH / 2 - 40
    ];
    final rackBottom = faceZ - pinion.pitchDiameter / 2 - 1.25 * RACK_MODULE - RACK_BAR;
    final ledgeWidth = pinionY - (SIDE_Y + BEAM_WIDTH / 2);
    final ledgeThickness = 10.0;
    for (sign in [-1, 1]) {
      final beam = 'beam${side(sign)}';
      frame.point('$beam-start', -FRAME_LENGTH / 2, sign * SIDE_Y, beamZ);
      frame.point('$beam-end', FRAME_LENGTH / 2, sign * SIDE_Y, beamZ);
      frame.member(beam, '$beam-start', '$beam-end', section(BEAM_WIDTH, BEAM_HEIGHT, BEAM_WALL), up);
      members.push(beam);
      for (index in 0...3) {
        final leg = 'leg${side(sign)}$index';
        final x = [-FRAME_LENGTH / 2 + 40, 0.0, FRAME_LENGTH / 2 - 40][index];
        frame.point('$leg-foot', x, sign * SIDE_Y, 0);
        frame.point('$leg-top', x, sign * SIDE_Y, BEAM_TOP - BEAM_HEIGHT);
        frame.member(leg, '$leg-foot', '$leg-top', section(80, 80, TUBE_WALL), Vector(1, 0, 0));
        members.push(leg);
        joints.push({a: leg, b: beam, joining: joining(5)});
      }
      // The rack ledge: a flat bar along the beam's outer face, its top where the rack's bar sits under the pinion.
      final ledge = 'ledge${side(sign)}';
      final ledgeY = sign * (SIDE_Y + BEAM_WIDTH / 2 + ledgeWidth / 2);
      frame.point('$ledge-start', -FRAME_LENGTH / 2, ledgeY, rackBottom - ledgeThickness / 2);
      frame.point('$ledge-end', FRAME_LENGTH / 2, ledgeY, rackBottom - ledgeThickness / 2);
      frame.member(ledge, '$ledge-start', '$ledge-end', FlatBar(ledgeWidth, ledgeThickness), up);
      members.push(ledge);
      joints.push({a: ledge, b: beam, joining: joining(4)});
    }
    for (index in 0...crossings.length) {
      final cross = 'cross$index';
      frame.point('$cross-start', crossings[index], -crossLength / 2, beamZ);
      frame.point('$cross-end', crossings[index], crossLength / 2, beamZ);
      frame.member(cross, '$cross-start', '$cross-end', section(80, BEAM_HEIGHT, TUBE_WALL), up);
      members.push(cross);
      joints.push({a: cross, b: "beamLeft", joining: joining(5)});
      joints.push({a: cross, b: "beamRight", joining: joining(5)});
    }
    // Seats, each where the part's own mounting connector lies: the rails' bases on the beams' tops, the table's
    // underside on the cross members (the frame stands at the assembly's origin, so its coordinates are the assembly's).
    final table = SeatedPlate("FOAM-TABLE", TABLE_LENGTH, TABLE_WIDTH, TABLE_THICKNESS, "Foam table", [
      {name: "base", frame: SeatedPlate.underneath(0, 0), holes: []},
      {
        name: "stockOrigin",
        frame: AssemblyFrames.translation(STOCK_ORIGIN_X, STOCK_ORIGIN_Y, TABLE_THICKNESS),
        holes: []
      }
    ], {material: "birch plywood"});
    final seats:Array<FrameSeat> = [
      {name: "table", frame: connectorAt(AssemblyFrames.translation(0, 0, BEAM_TOP), table, "base")}
    ];
    final railTop = BEAM_TOP + railSpec.railHeight;
    for (sign in [-1, 1]) {
      for (lane in ["Outer", "Inner"]) {
        seats.push({
          name: 'rail${side(sign)}$lane',
          frame: connectorAt(AxisBuilder.orient(railStart(), laneY(sign, lane), railTop, [0.0, 0, 1], [1.0, 0, 0]),
            LinearRail.metric(RAIL, railLength()), "base")
        });
      }
    }
    place("frame", StructuralFrame("Foam cutter frame", frame, members, seats, joints,
      steel ? "steel" : "aluminium 6061", steel ? "FOAM-FRAME-STEEL" : "FOAM-FRAME-AL"), AssemblyFrames.identity());
    mount("table", table, "base", "frame", "table");
    // The fence is 20 mm thick and 530 mm long from the table's edge; the arm reaches to the wire's travel.
    final fence = 20.0;
    final fenceLength = 530.0;
    final z = TABLE_TOP;
    attach("blockStop", materia.machine.structural.BlockBracket("Block stop", [
      {min: [-fence, -fence, 0.0], max: [0.0, fenceLength - fence, STOP_HEIGHT]},
      {min: [0.0, -fence, 0.0], max: [X_ZERO - STOP_CLEARANCE - STOCK_ORIGIN_X, 0.0, STOP_HEIGHT]}
    ]), AssemblyFrames.translation(STOCK_ORIGIN_X, STOCK_ORIGIN_Y, z), "table");
  }

  function columnTube():RectTubeMember return RectTubeMember(COLUMN_X, COLUMN_Y, COLUMN_WALL,
    columnTop - carriageTop);

  /** A column's section: X along the machine, Y across it. */
  public static function columnProfile():RectTube return RectTube(COLUMN_X, COLUMN_Y, COLUMN_WALL);

  function laneY(sign:Int, lane:String):Float return sign * SIDE_Y + (lane == "Outer" ? sign : -sign) * RAIL_SPREAD;

  function railReach():Float return railSpec.railEndMargin + railSpec.blockLength / 2;

  function railStart():Float return X_ZERO - BLOCK_OFFSET - railReach() - 20;

  function railLength():Float return X_TRAVEL + 2 * (BLOCK_OFFSET + railReach() + 20);

  static function blockTop(pose:AssemblyFrame):AssemblyFrame return connectorAt(pose, LinearRailBlock.metric(RAIL),
    "top");

  /** Where `part`'s connector `connector` lies with the part at `pose`: the seat that part mounts on. */
  static function connectorAt(pose:AssemblyFrame, part:MachineComponent, connector:String):AssemblyFrame
    return AssemblyFrames.compose(pose, part.connector(connector).frame);

  // ---- a side's carriage, on two rails, driven by rack and pinion --------------------------------------------------

  function addCarriage(sign:Int, name:String, axis:AxisSpec):Void {
    final up = [0.0, 0, 1];
    final alongX = [1.0, 0, 0];
    final inward = [0.0, -sign, 0];
    for (lane in ["Outer", "Inner"])
      mount('rail$name$lane', LinearRail.metric(RAIL, railLength()), "base", "frame", 'rail$name$lane');
    final railTop = BEAM_TOP + railSpec.railHeight;
    slideOn(axis, 'rail${name}Inner', 'block${name}InnerRear', LinearRailBlock.metric(RAIL),
      X_ZERO - BLOCK_OFFSET - railStart());

    // The carriage plate on its four blocks' tops; the column on its top, the motor hanger under its outer edge.
    final carriagePose = AssemblyFrames.translation(X_ZERO, sign * (SIDE_Y + CARRIAGE_OUTSET), carriageBottom);
    final seats:Array<PlateSeat> = [];
    for (lane in ["Inner", "Outer"]) {
      for (end in ["Rear", "Front"]) {
        final pose = AxisBuilder.orient(X_ZERO + (end == "Rear" ? -BLOCK_OFFSET : BLOCK_OFFSET), laneY(sign, lane),
          railTop,
          up, alongX);
        seats.push({name: 'block$lane$end', frame: AxisBuilder.localFrame(carriagePose, blockTop(pose)), holes: []});
      }
    }
    final columnBase = connectorAt(AssemblyFrames.translation(X_ZERO, sign * (SIDE_Y - COLUMN_INSET), carriageTop),
      columnTube(), "base");
    seats.push({name: "column", frame: AxisBuilder.localFrame(carriagePose, columnBase), holes: []});
    // The hanger's top edge meets the carriage's underside: +Z down, from the carriage into the hanger.
    final hangerTop = AxisBuilder.axes(X_ZERO, sign * (faceY - 3), carriageBottom, alongX, [0.0, 0, -1]);
    seats.push({name: "hanger", frame: AxisBuilder.localFrame(carriagePose, hangerTop), holes: []});
    final carriage = 'carriage$name';
    mount(carriage, SeatedPlate("FOAM-CARRIAGE-" + name.toUpperCase(), CARRIAGE_LENGTH, CARRIAGE_WIDTH,
      CARRIAGE_THICKNESS, "Foam cutter carriage " + name, seats), "blockInnerRear", 'block${name}InnerRear', "top");
    for (lane in ["Inner", "Outer"]) {
      for (end in ["Rear", "Front"]) {
        if (lane != "Inner" || end != "Rear")
          mount('block$name$lane$end', LinearRailBlock.metric(RAIL), "top", carriage, 'block$lane$end');
      }
    }

    // The motor hanger: a plate standing square to the motor's shaft, the motor on its outer face, the shaft through it.
    final plateBottom = faceZ - (motor.spec.face + 12) / 2;
    final hangerPose = AxisBuilder.axes(X_ZERO, sign * faceY, (plateBottom + carriageBottom) / 2, alongX, inward);
    final motorPose = AxisBuilder.orient(X_ZERO, sign * faceY, faceZ, up, inward);
    final motorLocal = AxisBuilder.localFrame(hangerPose, motorPose);
    final motorSeat = AxisBuilder.localFrame(hangerPose, connectorAt(motorPose, motor, "mountFace"));
    final holes = [{x: motorLocal.x, y: motorLocal.y, diameter: motor.spec.pilotDiameter + 1}];
    for (bolt in motor.boltPattern()) {
      final at = AssemblyFrames.transformPoint(motorLocal, bolt.x, bolt.y, 0);
      holes.push({x: at.x, y: at.y, diameter: motor.mountScrew(10).clearanceDiameter(ClearanceFit.Medium)});
    }
    final hanger = 'motorHanger$name';
    mount(hanger, SeatedPlate("FOAM-HANGER-" + name.toUpperCase(), motor.spec.face + 12,
      carriageBottom - plateBottom, 6, "X motor hanger " + name, [
        {name: "carriage", frame: AxisBuilder.localFrame(hangerPose, hangerTop), holes: []},
        {name: "motor", frame: motorSeat, holes: holes}
      ]), "carriage", carriage, "hanger");
    final motorId = 'motor${name}X';
    mount(motorId, sign < 0 ? motor : NemaStepper.frame(23), "mountFace", hanger, "motor");

    // The pinion on the shaft's end rolls on a rack seated on the frame's welded ledge under it.
    final rackPitch = Math.PI * RACK_MODULE;
    final rack = Rack(RACK_MODULE, Math.ceil((railLength() + 4 * rackPitch) / rackPitch), PINION_WIDTH,
      SpurGear.STANDARD_PRESSURE_ANGLE, RACK_BAR);
    final rackBottom = faceZ - pinion.pitchDiameter / 2 - 1.25 * RACK_MODULE - RACK_BAR;
    final rackMount = RackMount("frame",
      AxisBuilder.orient(X_ZERO, sign * pinionY, rackBottom, [0.0, 0, 1], [1.0, 0, 0]),
      "frame",
      [{first: "$rack", second: "frame"}]);
    final driver = addDriver(motorId);
    driveRack({
      axis: axis,
      id: 'pinion$name',
      motor: motorId,
      pinion: sign < 0 ? pinion : pinionPart(),
      pose: AxisBuilder.orient(X_ZERO, sign * pinionY, faceZ, up, inward),
      rackMount: rackMount,
      rackId: 'rack$name',
      rack: rack,
      driverForMotor: _ -> driver
    });
  }

  // ---- a side's column, vertical slide and comb ----------------------------------------------------------------------

  function addColumn(sign:Int, name:String, axis:AxisSpec, screwStart:Float):Void {
    final vertical = [0.0, 0, 1];
    final alongX = [1.0, 0, 0];
    final inward = [0.0, -sign, 0];
    final down = [0.0, 0, -1];
    final column = 'column$name';
    mount(column, columnTube(), "base", 'carriage$name', "column");
    // Two rails on the column's inner face (a rail's base: +X up the column, +Z inboard), the slide on their blocks.
    final railBottom = carriageTop + 10;
    final railLength = columnTop - 10 - railBottom;
    final railY = sign * (columnFace - railSpec.railHeight);
    for (lane in ["Rear", "Front"]) {
      final x = X_ZERO + (lane == "Rear" ? -VERTICAL_RAIL_SPREAD : VERTICAL_RAIL_SPREAD);
      mountAt('rail$name$lane', LinearRail.metric(RAIL, railLength), "base", column,
        AxisBuilder.orient(x, railY, railBottom, inward, vertical));
    }
    slideOn(axis, 'rail${name}Rear', 'block${name}Rear', LinearRailBlock.metric(RAIL), blockZero - railBottom);

    // The slide plate stands on the blocks' tops: +X along the machine, +Y up, its thickness inboard of its back.
    final plateBackY = sign < 0 ? sign * slideFront : sign * slideBack;
    final slidePose = AxisBuilder.axes(X_ZERO + (SLIDE_FRONT - SLIDE_BACK) / 2, plateBackY, slideFoot + slideHeight / 2,
      alongX, [0.0, -1, 0]);
    final rearTop = blockTop(AxisBuilder.orient(X_ZERO - VERTICAL_RAIL_SPREAD, railY, blockZero, inward, vertical));
    final frontTop = blockTop(AxisBuilder.orient(X_ZERO + VERTICAL_RAIL_SPREAD, railY, blockZero, inward, vertical));
    // The arms meet the plate's front face; the nut's bracket meets its back face, over the screw.
    final armY = sign * (slideFront - (ARM_REACH + comb.thickness) / 2);
    final armBottomPose = AssemblyFrames.translation(X_ZERO, armY, slideFoot);
    final combFoot = slideFoot + ARM_THICKNESS + INSULATOR_THICKNESS;
    final armTopPose = AssemblyFrames.translation(X_ZERO, armY, combFoot + comb.height + INSULATOR_THICKNESS);
    function armFace(z:Float):AssemblyFrame return AssemblyFrames.translation(X_ZERO, sign * slideFront, z);
    final nut = BallNut();
    // The screw stands beside the column's front side, its bearings' mounting faces on that side.
    final screwX = X_ZERO + COLUMN_X / 2 - ScrewSupportUnit.bk12().connector("mount").frame.y;
    final screwY = sign * (columnFace + SCREW_INSET);
    final nutFace = blockZero - nut.bodyLength / 2 - nut.flangeThickness;
    final flangeEdge = screwY + sign * nut.flangeDiameter / 2;
    final bracketPose = AssemblyFrames.translation(screwX, (flangeEdge + sign * slideBack) / 2, nutFace - 12);
    final bracketFace = AssemblyFrames.translation(screwX, sign * slideBack, nutFace - 6);
    final seats:Array<PlateSeat> = [
      {name: "blockRear", frame: AxisBuilder.localFrame(slidePose, rearTop), holes: []},
      {name: "blockFront", frame: AxisBuilder.localFrame(slidePose, frontTop), holes: []},
      {name: "armBottom", frame: AxisBuilder.localFrame(slidePose, armFace(slideFoot + ARM_THICKNESS / 2)), holes: []},
      {name: "armTop", frame: AxisBuilder.localFrame(slidePose, armFace(armTopPose.z + ARM_THICKNESS / 2)), holes: []},
      {name: "nutBracket", frame: AxisBuilder.localFrame(slidePose, bracketFace), holes: []}
    ];
    final springs = sign > 0 ? springLayout() : [];
    for (entry in springs) {
      seats.push({
        name: entry.seat,
        frame: AxisBuilder.localFrame(slidePose, entry.face),
        holes: []
      });
    }
    final plate = 'slide$name';
    mount(plate, SeatedPlate("FOAM-SLIDE-" + name.toUpperCase(), SLIDE_BACK + SLIDE_FRONT, slideHeight,
      SLIDE_THICKNESS, "Slide plate " + name, seats), "blockRear", 'block${name}Rear', "top");
    mount('block${name}Front', LinearRailBlock.metric(RAIL), "top", plate, "blockFront");

    // The comb stands on an insulator on the bottom arm, and an insulator hangs under the top arm onto the comb's top; the
    // comb's local +Y points inboard (turned on the right). Each insulator covers the comb's foot.
    final combPose = sign < 0 ? AssemblyFrames.translation(X_ZERO, -combBack,
      combFoot) : AssemblyFrames.fromRotationMatrix(X_ZERO, combBack, combFoot, [
        -1.0,
        0,
        0,
        0,
        -1,
        0,
        0,
        0,
        1
      ]);
    final insulatorY = sign * (combBack - comb.thickness / 2);
    function insulatorPose(which:String):AssemblyFrame
      return AssemblyFrames.translation(X_ZERO, insulatorY,
        which == "Bottom" ? combFoot - INSULATOR_THICKNESS : combFoot + comb.height);
    for (which in ["Bottom", "Top"]) {
      final pose = which == "Bottom" ? armBottomPose : armTopPose;
      // The insulator's face against its arm: its underside on the bottom arm, its top under the top arm.
      final against = which == "Bottom" ? SeatedPlate.underneath(0, 0) : SeatedPlate.onTop(0, 0, INSULATOR_THICKNESS);
      final armSeats:Array<PlateSeat> = [
        {name: "slide", frame: AxisBuilder.localFrame(pose, armFace(pose.z + ARM_THICKNESS / 2)), holes: []},
        {
          name: "insulator",
          frame: AxisBuilder.localFrame(pose, AssemblyFrames.compose(insulatorPose(which), against)),
          holes: []
        }
      ];
      mount('arm$which$name', SeatedPlate("FOAM-ARM-" + which.toUpperCase() + "-" + name.toUpperCase(), ARM_WIDTH,
        ARM_REACH + comb.thickness, ARM_THICKNESS, "Comb arm", armSeats), "slide", plate, 'arm$which');
      final insulatorSeats:Array<PlateSeat> = [{name: "arm", frame: against, holes: []}];
      if (which == "Bottom") {
        insulatorSeats.push({
          name: "comb",
          frame: AxisBuilder.localFrame(insulatorPose(which), connectorAt(combPose, comb, "mount")),
          holes: []
        });
      }
      mount('insulator$which$name', SeatedPlate("FOAM-INS-" + which.toUpperCase() + "-" + name.toUpperCase(),
        comb.width, comb.thickness, INSULATOR_THICKNESS, "Comb insulator", insulatorSeats,
        {material: "phenolic laminate"}),
        "arm", 'arm$which$name', "insulator");
    }
    mount('comb$name', sign < 0 ? comb : WireComb(comb.pitch, comb.slots, comb.width, comb.thickness), "mount",
      'insulatorBottom$name', "comb");

    // The nut on its bracket under the slide plate's back; the springs on anchors on its front (right side only).
    final outX = [1.0, 0, 0];
    final nutPose = AxisBuilder.orient(screwX, screwY, blockZero + nut.bodyLength / 2, outX, down);
    final nutSeat = AxisBuilder.localFrame(bracketPose,
      AssemblyFrames.compose(nutPose, nut.connector("mountFace").frame));
    final bracket = 'nutBracket$name';
    mount(bracket, SeatedPlate("FOAM-NUT-" + name.toUpperCase(), nut.flangeDiameter,
      Math.abs(sign * slideBack - flangeEdge), 12, "Nut bracket", [
        {name: "slide", frame: AxisBuilder.localFrame(bracketPose, bracketFace), holes: []},
        {
          name: "nut",
          frame: nutSeat,
          holes: [{x: nutSeat.x, y: nutSeat.y, diameter: BallScrew.race().screwDiameter + 2}]
        }
      ]), "slide", plate, "nutBracket");
    final screwId = 'screw${name}V';
    final nutId = screwId + "Nut";
    mount(nutId, nut, "mountFace", bracket, "nut");
    // The springs are live (the wire ties to them), so each hangs from an insulating phenolic post, not a steel block.
    for (entry in springs) {
      final anchorPose = AssemblyFrames.translation(X_ZERO, (entry.anchorY + slideFront) / 2, entry.z - 8);
      mount(entry.seat, SeatedPlate("FOAM-SPRING-ANCHOR-" + entry.slot, 16, slideFront - entry.anchorY, 16,
        "Spring anchor", [
          {name: "slide", frame: AxisBuilder.localFrame(anchorPose, entry.face), holes: []},
          {
            name: "spring",
            frame: AxisBuilder.localFrame(anchorPose, connectorAt(entry.springPose, spring, "anchor")),
            holes: []
          }
        ], {material: "phenolic laminate"}), "slide", plate, entry.seat);
      mount(entry.spring, spring, "anchor", entry.seat, "spring");
    }

    // The ball screw beside the column, its bearings bolted to the column's front side: fixed under the motor,
    // floating at the foot. The motor stands on a plate on the column's top.
    final motorId = 'motor${name}V';
    final stepper = NemaStepper.frame(23);
    final motorPose = AxisBuilder.orient(screwX, screwY, columnTop + MOTOR_PLATE, outX, down);
    final plateStart = X_ZERO - COLUMN_X / 2;
    final plateEnd = screwX + stepper.spec.face / 2 + 4;
    final columnY = sign * (SIDE_Y - COLUMN_INSET);
    final platePose = AssemblyFrames.translation((plateStart + plateEnd) / 2, columnY, columnTop);
    final plateMotor = AxisBuilder.localFrame(platePose, connectorAt(motorPose, stepper, "mountFace"));
    final columnEnd = connectorAt(AssemblyFrames.translation(X_ZERO, columnY, carriageTop), columnTube(), "end");
    mount('motorPlate${name}V', SeatedPlate("FOAM-MPLATE-" + name.toUpperCase(), plateEnd - plateStart, COLUMN_Y,
      MOTOR_PLATE, "Screw motor plate", [
        {name: "column", frame: AxisBuilder.localFrame(platePose, columnEnd), holes: []},
        {
          name: "motor",
          frame: plateMotor,
          holes: [{x: plateMotor.x, y: plateMotor.y, diameter: stepper.spec.pilotDiameter + 1}]
        }
      ]), "column", column, "end");
    mount(motorId, stepper, "mountFace", 'motorPlate${name}V', "motor");
    final coupling = ShaftCoupling(stepper.variant.shaftDiameter, BallScrew.JOURNAL_DIAMETER);
    final couplingId = screwId + "Coupling";
    hang(couplingId, coupling, AxisBuilder.orient(screwX, screwY, screwStart + coupling.length / 2, outX, down),
      motorId);
    attach(screwId, FoamBallScrew(SCREW_LENGTH), AxisBuilder.orient(screwX, screwY, screwStart, outX, down),
      couplingId);
    final near = ScrewSupportUnit.bk12();
    final far = ScrewSupportUnit.bf12();
    for (end in 0...2) {
      final unit = end == 0 ? near : far;
      final offset = end == 0 ? BallScrew.INPUT_JOURNAL_LENGTH - near.length / 2
        : SCREW_LENGTH - BallScrew.JOURNAL_LENGTH / 2;
      mountAt(screwId + (end == 0 ? "Fixed" : "Floating"), unit, "mount", column,
        AxisBuilder.orient(screwX, screwY, screwStart - offset, outX, down));
    }
    final ratio = addTransmission(screwId + "-lead", axis.id, screwId + "-turn", Transmission.LeadScrew(screwId, nutId),
      screwSense(axis.id, down));
    addMateOnAxis(screwId + "-turn", "continuous", motorId, 'to-$couplingId', couplingId, 'attach-$couplingId',
      {axis: AssemblyVector(0, 0, -1), value: ratio * axis.initial});
    supportScrew(screwId + "-lead", near.support, far.support);
    addMotor(motorId, screwId + "-turn", motorId, addDriver(motorId));
  }

  // ---- wires and springs -------------------------------------------------------------------------------------------

  /**
   * Where each wire's spring goes on the right slide plate: from an anchor on the plate's front face towards the comb, its
   * hook resting a full stretch away from the comb so it can take up the wire's whole change in length.
   */
  function springLayout():Array<{
    slot:Int,
    seat:String,
    spring:String,
    face:AssemblyFrame,
    springPose:AssemblyFrame,
    anchorY:Float,
    z:Float
  }> {
    for (index in 1...wireSlots.length) {
      if ((wireSlots[index] - wireSlots[index - 1]) * comb.pitch < spring.spec.outerDiameter + 2)
        throw 'Wire slots ${wireSlots[index - 1]} and ${wireSlots[index]} are too close for their springs';
    }
    final result:Array<{
      slot:Int,
      seat:String,
      spring:String,
      face:AssemblyFrame,
      springPose:AssemblyFrame,
      anchorY:Float,
      z:Float
    }> = [];
    for (slot in wireSlots) {
      if (slot >= comb.slots) throw 'The comb has no slot $slot';
      final z = slideFoot + ARM_THICKNESS + INSULATOR_THICKNESS + comb.slotHeight(slot);
      final hookY = combBack + spring.spec.maxExtension + 10;
      final anchorY = hookY + spring.length();
      if (anchorY > slideFront - 4) throw "The springs do not fit between the comb and the slide plate";
      result.push({
        slot: slot,
        seat: 'springAnchorSlot$slot',
        spring: 'springSlot$slot',
        face: AssemblyFrames.translation(X_ZERO, slideFront, z),
        springPose: AxisBuilder.orient(X_ZERO, anchorY, z, [0.0, 0, 1], [0.0, -1, 0]),
        anchorY: anchorY,
        z: z
      });
    }
    return result;
  }

  function addWires():Void {
    final span = 2 * wirePlaneY;
    for (slot in wireSlots) {
      final wire = HotWire(WIRE, span);
      wires.push(wire);
      addBomItem(wire.bomItem(), 1,
        Attached(wire.mass(), "combLeft", Vector(0, comb.thickness + span / 2, comb.slotHeight(slot))));
    }
  }

  // ---- electronics ------------------------------------------------------------------------------------------------

  /** The electronics base on the floor, with a seat for the drivers' supply, the wire supply, the controller and each driver. */
  function addElectronicsBase():Void {
    final seats:Array<PlateSeat> = [
      {name: "driverSupply", frame: SeatedPlate.onTop(-220, -40, 20), holes: []},
      {name: "controller", frame: SeatedPlate.onTop(-20, -40, 20), holes: []},
      {name: "wireSupply", frame: SeatedPlate.onTop(200, -40, 20), holes: []},
      // The wire supply's mains switchgear along the front edge, and the emergency stop at its corner.
      {name: "isolator", frame: SeatedPlate.onTop(-300, -215, 20), holes: []},
      {name: "contactor", frame: SeatedPlate.onTop(-240, -215, 20), holes: []},
      {name: "regulator", frame: SeatedPlate.onTop(-140, -215, 20), holes: []},
      {name: "emergencyStop", frame: SeatedPlate.onTop(250, -230, 20), holes: []}
    ];
    for (index in 0...4) {
      seats.push({
        name: 'driver$index',
        frame: SeatedPlate.onTop(-255 + 170 * index, 220, 20),
        holes: []
      });
    }
    place("cabinetBase", SeatedPlate("FOAM-CABINET-BASE", 700, 600, 20, "Electronics base", seats),
      AssemblyFrames.translation(CABINET_X, CABINET_Y, 0));
    mount("driverSupply", PowerSupply(materia.machine.control.power.DcVoltage(SUPPLY_VOLTS),
      materia.machine.control.power.DcCurrent(10), 4), "mount", "cabinetBase", "driverSupply");
    // The motion controller (a Mach3 USB motion card's cabinet): one step/direction output per axis.
    mount("controller", CncController(4, 8, 8, 0), "mount", "cabinetBase", "controller");
  }

  /**
   * The wire's power, as the reference class wires it. Mains comes in through the main isolator, a contactor and the
   * phase-angle regulator the controller sets (its second output, the "spindle" speed of a Mach3 board) to the
   * transformer, whose two terminals feed the two combs. The contactor's coil is held by the controller's enable output
   * through the emergency stop's closed contact, so an emergency stop, or a limit trip (Mach3 drops enable), cuts the
   * wire's power as well as the motion: a hot wire left standing melts a pocket into the block. The trip
   * switches go to the controller's inputs.
   */
  function addElectronics():Void {
    mount("wireSupply", WireSupply(), "mount", "cabinetBase", "wireSupply");
    mount("isolator", PowerSwitch(Isolator, MAINS_SWITCH_AMPS), "mount", "cabinetBase", "isolator");
    mount("contactor", PowerSwitch(Contactor, MAINS_SWITCH_AMPS), "mount", "cabinetBase", "contactor");
    mount("regulator", PowerSwitch(PhaseAngleRegulator, MAINS_SWITCH_AMPS), "mount", "cabinetBase", "regulator");
    mount("emergencyStopBox", EmergencyStopBox(), "mount", "cabinetBase", "emergencyStop");
    mount("emergencyStop", EmergencyStop(), "panel", "emergencyStopBox", "panel");
    exposePort("mains", "isolator", "line");
    final mainsRun = PowerCable(1.5, 3, 500);
    connectPorts("mains-isolator-contactor", "isolator", "load", "contactor", "line", mainsRun.bomItem());
    connectPorts("mains-contactor-regulator", "contactor", "load", "regulator", "line", mainsRun.bomItem());
    connectPorts("mains-regulator-transformer", "regulator", "load", "wireSupply", "mains", mainsRun.bomItem());
    connectPorts("enable-emergency-stop", "controller", "output1", "emergencyStopBox", "in");
    connectPorts("emergency-stop-contactor", "emergencyStopBox", "out", "contactor", "control");
    connectPorts("wire-power-setting", "controller", "output2", "regulator", "control");
    for (entry in [{terminal: "wireA", comb: "combLeft"}, {terminal: "wireB", comb: "combRight"}]) {
      final cable = PowerCable(WIRE_CABLE_AREA, 1, WIRE_CABLE_LENGTH);
      wireCables.push(cable);
      connectPorts('wire-power-${entry.comb}', "wireSupply", entry.terminal, entry.comb, "power", cable.bomItem());
    }
  }

  /** The stepper drivers stand in a row at the back of the electronics base, each on its seat. */
  function addDriver(motorId:String):String {
    final id = motorId + "Driver";
    final rating = motor.rating();
    final current = rating == null ? 2.8 : Math.min(rating.ratedCurrent, 3.0);
    mount(id, MotorDriver("GENERIC-DM542", materia.machine.control.power.PhaseRmsCurrent(current), MICROSTEPS), "mount",
      "cabinetBase", 'driver$driverIndex');
    driverIndex++;
    connectPorts('$id-power', "driverSupply", 'power$driverIndex', id, "power");
    connectPorts('$id-steps', "controller", 'axis$driverIndex', id, "step-dir");
    return id;
  }

  // ---- cable chains --------------------------------------------------------------------------------------------

  /**
   * A cable chain per carriage, carrying its motors', switches' and comb's cables: its guide trough on the floor
   * outboard of the frame, its fixed end under the middle of the travel, and its moving end on a bracket that reaches
   * out from under the carriage's outer edge and drops into the trough to the upper run.
   */
  function addCableChains():Void {
    final chain = CableChain.sized();
    final troughY = 1260.0;
    final inside = CableChainTrough(1, chain).insideWidth();
    final upperTop = CableChainTrough.SHEET + chain.foldHeight();
    // At the carriage's front edge: its rear edge has the switch flag, its middle the motor and pinion.
    final bracketX = X_ZERO + CARRIAGE_LENGTH / 2 - 16;
    final troughStart = X_ZERO - 100;
    for (sign in [-1, 1]) {
      final name = side(sign);
      final along = specs[sign < 0 ? 0 : 2];
      final outer = sign * (SIDE_Y + CARRIAGE_OUTSET + CARRIAGE_WIDTH / 2);
      final y = sign * troughY;
      final arm = {
        min: [bracketX - 6, Math.min(outer - sign * 30, y + sign * 10), carriageBottom - 10],
        max: [bracketX + 6, Math.max(outer - sign * 30, y + sign * 10), carriageBottom]
      };
      final drop = {
        min: [bracketX - 6, y - inside / 2 + 4, upperTop],
        max: [bracketX + 6, y + inside / 2 - 4, carriageBottom - 10]
      };
      // The fixed end under the middle of the bracket's travel.
      final fixedAt = bracketX + X_TRAVEL / 2 - troughStart;
      addCableChain({
        axis: along,
        id: 'chain$name',
        chain: chain,
        start: [troughStart, y, 0],
        bend: [0.0, 0, 1],
        length: 2400,
        fixedAt: fixedAt,
        moving: 'carriage$name',
        bracket: [arm, drop]
      });

      // Up the column: the trough stands on the column's rear face, opening away from it, outboard of the switch flag.
      // The bracket carries on from the slide plate's back edge behind the column within the plate's own thickness,
      // turns outboard beyond the trough's open side and reaches in to the upper run.
      final up = specs[sign < 0 ? 1 : 3];
      final rear = X_ZERO - COLUMN_X / 2;
      final columnY = sign * (SIDE_Y - COLUMN_INSET);
      final z = slideFoot + slideHeight / 2;
      final floorX = rear;
      final openX = rear - CableChainTrough(1, chain).wallHeight();
      final upperX = rear - upperTop;
      final lowY = Math.min(sign * (slideFront + 1), sign * (slideBack - 1));
      final highY = Math.max(sign * (slideFront + 1), sign * (slideBack - 1));
      final behind = {min: [openX - 21, lowY, z - 6], max: [X_ZERO - SLIDE_BACK, highY, z + 6]};
      final outboard = {
        min: [openX - 21, Math.min(lowY, columnY + sign * (inside / 2 - 4)), z - 6],
        max: [openX - 9, Math.max(highY, columnY + sign * (inside / 2 - 4)), z + 6]
      };
      final into = {
        min: [openX - 9, columnY - inside / 2 + 4, z - 6],
        max: [upperX, columnY + inside / 2 - 4, z + 6]
      };
      // Both the bracket and the half-speed fold must remain inside the
      // trough through the guide's measured homing overtravel.
      final homeRoom = axisOvertravel(up.id);
      final verticalTrough = 1350.0 + 2 * homeRoom;
      final verticalStart = z - 20 - homeRoom;
      addCableChain({
        axis: up,
        id: 'chain${name}Up',
        chain: chain,
        start: [floorX, columnY, verticalStart],
        bend: [-1.0, 0, 0],
        length: verticalTrough,
        fixedAt: z + Y_TRAVEL / 2 - verticalStart,
        moving: 'slide$name',
        bracket: [behind, outboard, into],
        host: 'column$name'
      });
    }
  }

  // ---- homing and limits ---------------------------------------------------------------------------------------

  /**
   * Each axis wired the way the reference class's Mach3 boards are: at its home end one switch is both the home and that
   * end's limit (home during the homing cycle, a limit once the axis is referenced), and at the far end a limit switch
   * trips three quarters of the overtravel beyond the travel, before the end stop. Both of an axis side's switches are
   * tripped by one flag, each with its own face.
   */
  function addHoming():Void {
    final frame = structuralFrame();
    final switches:Array<String> = [];
    for (sign in [-1, 1]) {
      final name = side(sign);
      final along = specs[sign < 0 ? 0 : 2];
      final up = specs[sign < 0 ? 1 : 3];
      // Along: a flag hanging under the carriage's rear edge, outboard of the beam where nothing else runs.
      final alongFlag = [X_ZERO - CARRIAGE_LENGTH / 2 + 10, sign * (SIDE_Y + BEAM_WIDTH / 2 + 22), carriageBottom - 35];
      for (end in [-1, 1]) {
        switches.push(addAxisSwitch(end < 0 ? HomeAndLimit : Limit, {
          drawingNamespace: "FOAM",
          axis: along,
          suffix: name + "X",
          fixed: "frame",
          moving: 'carriage$name',
          point: alongFlag,
          size: [10.0, 10.0, 70.0],
          direction: [1.0, 0, 0],
          side: end,
          transverse: [0.0, 0, 1],
          inductive: false,
          shaft: null,
          seed: 1,
          host: frame.memberBounds('beam$name')
        }));
      }
      // Up, homed at the top of travel (the wire rises clear first).
      final upFlag = [X_ZERO - SLIDE_BACK + 4, sign * (slideBack + 20), slideFoot + slideHeight - 5];
      final upFlagSize = [8.0, 40.0, 10.0];
      switches.push(addAxisSwitch(HomeAndLimit, {
        drawingNamespace: "FOAM",
        axis: up,
        suffix: name + "Y",
        fixed: 'motorPlate${name}V',
        moving: 'slide$name',
        point: upFlag,
        size: upFlagSize,
        direction: [0.0, 0, 1],
        side: 1,
        transverse: [-sign, 0, 0]
      }));
      switches.push(addAxisSwitch(Limit, {
        drawingNamespace: "FOAM",
        axis: up,
        suffix: name + "Y",
        fixed: 'column$name',
        moving: 'slide$name',
        point: upFlag,
        size: upFlagSize,
        direction: [0.0, 0, 1],
        side: -1,
        transverse: [-sign, 0, 0]
      }));
    }
    // Each switch to its own controller input, as the Mach3 board's pins.
    for (index in 0...switches.length)
      connectPorts('signal-${switches[index]}', switches[index], "signal", "controller", 'input${index + 1}');
  }

  /** The frame the cutter stands on. */
  public function structuralFrame():StructuralFrame
    return component("frame") as? StructuralFrame ?? throw "The cutter's frame is not a structural frame";

  /** The transformer that heats the wires. */
  public function wireSupply():WireSupply
    return component("wireSupply") as? WireSupply ?? throw "The cutter's wire supply is not a wire supply";

  /**
   * The cutter's wire kinematics for the wire in slot `slot` at `celsius`, in metres: its towers are the combs'
   * front faces, where the wires pivot, with the slot's notches as the guides; its stations A and B the planes
   * y = `stationA` and `stationB` (millimetres, the block's faces). The springs are installed stretched by the wire's
   * growth at `WORKING_CELSIUS`, so the straight wire hangs on their initial tension when hot and pulls harder when
   * cold; the wire's length at rest is the span less that stretch plus its growth at `celsius`.
   */
  public function wireKinematics(slot:Int, celsius:Float, stationA:Float,
      stationB:Float):materia.motion.kinematics.WireKinematics {
    final index = wireSlots.indexOf(slot);
    if (index < 0) throw 'The cutter has no wire in slot $slot';
    final wire = wires[index];
    final left = notchAt(-1, slot, 0, 0);
    final right = notchAt(1, slot, 0, 0);
    final installed = wire.thermalElongation(WORKING_CELSIUS);
    final rest = wire.length - installed + wire.thermalElongation(celsius);
    return materia.motion.kinematics.WireKinematics({plane: left.y / 1000, x0: left.x / 1000, z0: left.z / 1000},
      {plane: right.y / 1000, x0: right.x / 1000, z0: right.z / 1000}, stationA / 1000, stationB / 1000, rest / 1000,
      spring.spec.maxExtension / 1000, 'springSlot$slot');
  }

  /** Shared tower coordinates, with every installed spring checked. */
  public function wireSetKinematics(celsius:Float, stationA:Float,
      stationB:Float):materia.motion.kinematics.WireSetKinematics
    return materia.motion.kinematics.WireSetKinematics([
      for (slot in wireSlots) wireKinematics(slot, celsius, stationA, stationB)
    ]);

  /** Where slot `slot`'s wire leaves the comb on side `sign` (-1 left, 1 right) with the side's axes at `along` and `up`. */
  public function notchAt(sign:Int, slot:Int, along:Float, up:Float):Vector
    return Vector(X_ZERO + along, sign * wirePlaneY, TABLE_TOP + up + comb.slotHeight(slot) - comb.firstSlot);
}

/** A foam cutter's frame family, chosen by numbers (`FoamCutterChecks.frameStudy`). */
enum FrameFamily {
  /** Rectangular steel tube welded into one part: the reference machine's. */
  WeldedSteel;
  /** Aluminium T-slot extrusion of the same outer sizes, bolted through brackets: a DIY build's. */
  BoltedAluminium;
}
