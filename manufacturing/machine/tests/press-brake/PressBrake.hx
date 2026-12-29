import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.Transmission;
import materia.machine.component.BomRevision;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentNumberKey;
import materia.machine.component.Dimension;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.component.Procurement.ProcurementCodec;
import materia.machine.component.ProcurementIntent;
import materia.machine.fluid.CylinderPhaseSpeeds;
import materia.machine.fluid.FluidManifold;
import materia.machine.fluid.hydraulic.HydraulicCylinder;
import materia.machine.fluid.hydraulic.HydraulicSupply;
import materia.machine.fluid.hydraulic.HydraulicValve;
import materia.machine.motion.BallNut;
import materia.machine.motion.BallScrew;
import materia.machine.motion.LinearRail;
import materia.machine.motion.LinearRailBlock;
import materia.machine.motion.LinearScale;
import materia.machine.motion.MotorDriver;
import materia.machine.motion.PowerSupply;
import materia.machine.motion.ScrewSupportUnit;
import materia.machine.motion.ServoMotor;
import materia.machine.pressbrake.GaugeFinger;
import materia.machine.pressbrake.PressBrakeProfile;
import materia.machine.pressbrake.ToolClamp;
import materia.machine.pressbrake.ToolLayout;
import materia.machine.pressbrake.ToolRow;
import materia.machine.pressbrake.ToolSegment;
import materia.machine.pressbrake.ToolStation;
import materia.machine.pressbrake.ToolingCatalogue;
import materia.machine.pressbrake.planning.PressGeometryDatums;
import materia.machine.pressbrake.planning.PressGeometrySource;
import materia.machine.pressbrake.planning.PressToolDatum;

private typedef ServoScrewSpec = {
  joint:String,
  carriage:String,
  id:String,
  screw:BallScrew,
  screwPose:AssemblyFrame,
  axis:AssemblyVector,
  along:AssemblyVector,
  motorName:String,
  outlet:Int
}

/** An assumed fabricated block. Its lower face is z=0 and its section is centred. */
class PressBlock extends MachineComponent {

  public function new(drawing:String, name:String, public final width:Float, public final depth:Float,
      public final height:Float) {
    for (value in [width, depth, height]) {
      if (!Math.isFinite(value) || value <= 0)
        throw "Invalid press block dimensions";
    }
    super('$name-${Dimension.format(width)}x${Dimension.format(depth)}x${Dimension.format(height)}', name, "steel",
      true);
    declareDrawingNumber(drawing);
    addFacet(ProcurementIntent(Make("steel fabrication and machining"), [
      ProcurementCodec.requirement("width", "mm", null, null, width),
      ProcurementCodec.requirement("depth", "mm", null, null, depth),
      ProcurementCodec.requirement("height", "mm", null, null, height)
    ]));
    addFacet(EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
  }

  override public function revisionFingerprint():Null<String> {
    if (drawingNumber == null) return null;
    return BomRevision.fingerprint([
      drawingNumber,
      materialSpec(),
      ComponentNumberKey.encode(width),
      ComponentNumberKey.encode(depth),
      ComponentNumberKey.encode(height)
    ].join("|"), 1);
  }

  public function seat(name:String, frame:AssemblyFrame):Void addConnector(name, Mount, frame);

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature>
    return b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, height), "body");
}

/** X beam and the two uprights carrying the lift rails. */
class PressGaugeCarriage extends PressBlock {
  final boxes:Array<{name:String, bounds:Array<Float>}> = [];

  public function new() {
    super("PRESS-BACKGAUGE-CARRIAGE", "Backgauge carriage", 800, 80, 60);
    box("beam", 800, 80, 60, 0, 0, 0);
    box("lift-drive-web", 20, 20, 10, 390, -20, -10);
    box("lift-drive-tray", 90, 10, 10, 445, -25, -10);
    box("lift-drive-post", 60, 20, 387.5, 450, -20, 0);
    for (end in 0...2) {
      box(end == 0 ? "lift-near-pad" : "lift-far-pad", 60, 5, end == 0 ? 25 : 20, 450, -7.5,
        end == 0 ? 2.5 : 367.5);
    }
    for (side in [-1, 1]) box(side < 0 ? "left-upright" : "right-upright", 40, 40, 210, side * 200, 20, 60);
    addFacet(materia.machine.component.CollisionHullFacet.fromBoxes([for (box in boxes) box.bounds]));
    addConnector("liftMotorPlate", Mount, atFrame(450, -20, -5));
    for (end in 0...2) {
      addConnector(end == 0 ? "liftNearSupport" : "liftFarSupport", Mount,
        AssemblyFrames.compose(atFrame(450, 20, end == 0 ? 15 : 377.5),
        ScrewSupportUnit.bk12().connector("mount").frame));
    }
    final railRotation = materia.machine.assembly.AxisBuilder.orient(0, 0, 0, [0.0, 0.0, 1.0], [0.0, 1.0, 0.0]);
    final liftRotation:AssemblyFrame = AssemblyFrame(0, 0, 0, 0, 0, 1, 0);
    for (side in [-1, 1]) {
      final name = side < 0 ? "Left" : "Right";
      addConnector('block$name', Mount, AssemblyFrames.compose(atFrame(side * 200, 0, 0), railRotation));
      addConnector('liftRail$name', Mount, AssemblyFrames.compose(atFrame(side * 200, 0, 70), liftRotation));
    }
    addConnector("nutBracket", Mount, AssemblyFrames.compose(atFrame(0, 40, -25), railRotation));
  }

  function box(name:String, width:Float, depth:Float, height:Float, x:Float, y:Float, z:Float):Void
    boxes.push({name: name, bounds: [x - width / 2, y - depth / 2, z, x + width / 2, y + depth / 2, z + height]});

  static function atFrame(x:Float, y:Float, z:Float):AssemblyFrame return AssemblyFrames.translation(x, y, z);

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final parts:Array<materia.cad.parametric.Feature> = [for (box in boxes) {
      final bounds = box.bounds;
      b.label(b.boxBetween(bounds[0], bounds[3], bounds[1], bounds[4], bounds[2], bounds[5]), box.name);
    }];
    return b.label(b.unionAll(parts), "Backgauge carriage");
  }
}

/** Reservoir with the mounting seats of this reference hydraulic power unit. */
class PressHydraulicSupply extends HydraulicSupply {
  public function new(pressure:Float) {
    super(pressure);
    declareDrawingNumber("PRESS-HYD-SUPPLY");
    addFacet(ProcurementIntent(Buy(null, null, null), [
      ProcurementCodec.requirement("pressure", "Pa", pressure),
      ProcurementCodec.choice("portThread", "G1/2")
    ]));
    addConnector("valve", Mount, AssemblyFrames.axial(0, 0, 200));
    addConnector("pump", Mount, AssemblyFrames.axial(0, 60, 200));
    addConnector("motor", Mount, AssemblyFrames.axial(60, 60, 200));
  }

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature>
    return b.label(b.boxBetween(-50, 50, -50, 50, 0, 200), "hydraulic-service");

  override public function revisionFingerprint():Null<String>
    return BomRevision.fingerprint(["PRESS-HYD-SUPPLY", materialSpec(),
      ComponentNumberKey.encode(pressurePa)].join("|"),
      1);

  override public function componentType():Null<materia.machine.component.ComponentType> return null;
}

/** SFU1605 ball screw with standard 10 mm BF12 floating-end journal matching catalog BF12 (6000ZZ bore). */
private class PressBallScrew extends BallScrew {
  public function new(length:Float) {
    super(length);
    final drawing = 'PRESS-SFU1605-BF12-L${Dimension.format(length)}';
    declareDrawingNumber(drawing);
    addFacet(ProcurementIntent(Buy(null, null, null), [
      ProcurementCodec.requirement("diameter", "mm", null, null, 16),
      ProcurementCodec.requirement("lead", "mm", null, null, 5),
      ProcurementCodec.requirement("length", "mm", null, null, length),
      ProcurementCodec.requirement("floatingJournalDiameter", "mm", null, null, 10)
    ]));
  }

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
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
    return BomRevision.fingerprint(["PRESS-SFU1605-BF12", materialSpec(), ComponentNumberKey.encode(totalLength)]
      .join("|"), 1);

  override public function componentType():Null<materia.machine.component.ComponentType> return null;
}

/** Valve-block cover has two distribution-block seats. */
class PressHydraulicValve extends HydraulicValve {
  public function new() {
    super();
    declareDrawingNumber("PRESS-HYD-VALVE");
    addFacet(ProcurementIntent(Buy(null, null, null), [
      ProcurementCodec.choice("configuration", "4/3 closed centre"),
      ProcurementCodec.choice("portThread", "G1/2"),
      ProcurementCodec.requirement("coilVoltage", "V", null, null, 24)
    ]));
    addConnector("distributionA", Mount, AssemblyFrames.axial(-30, 0, 60));
    addConnector("distributionB", Mount, AssemblyFrames.axial(30, 0, 60));
  }

  override public function revisionFingerprint():Null<String>
    return BomRevision.fingerprint(["PRESS-HYD-VALVE", materialSpec(), "4/3-closed"].join("|"), 1);

  override public function componentType():Null<materia.machine.component.ComponentType> return null;
}

/** Reference light-curtain receiver envelope and its clear-field signal. No safety rating is inferred. */
class PressLightCurtain extends MachineComponent {
  public function new() {
    super("PRESS-LIGHT-CURTAIN", "Assumed light curtain interface", "aluminium 6061", true);
    addFacet(ProcurementIntent(Buy(null, null, null), [
      ProcurementCodec.requirement("height", "mm", null, null, 600),
      ProcurementCodec.choice("signal", "clear")
    ]));
    addFacet(EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addPort({name: "clear", kind: Signal, role: Supply, iface: Plug("generic", 3), required: false});
  }

  override public function revisionFingerprint():Null<String>
    return BomRevision.fingerprint(["PressLightCurtain", materialSpec(), "600mm", "clear"].join("|"), 1);

  public function seat(name:String, frame:AssemblyFrame):Void addConnector(name, Mount, frame);

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature>
    return b.label(b.boxBetween(-15, 15, -15, 15, 0, 600), "receiver");
}

/** Reference 40 t torsion-bar press. X is along the bed, Y toward the backgauge, Z upward.
 * Joint Y1/Y2 values are downward ram travel; backgauge X is distance behind the punch line.
 */
class PressBrake extends MachineAssembly implements PressGeometrySource {
  public static inline final OPEN_TOOL_GAP_MM:Float = 80;
  public static inline final STROKE_MM:Float = 100;

  /** Reference flow setup: 80 mm tool gap, 1.5 mm stock and 10 mm approach clearance. */
  public static function referencePhaseSpeeds():CylinderPhaseSpeeds
    return CylinderPhaseSpeeds(STROKE_MM, 80, 8, 70, OPEN_TOOL_GAP_MM - 1.5 - 10);

  /** Assumed hard-cap deflection allowance at maximum no-load flow speed, in millimetres. */
  public static inline final RAM_STOP_DEFLECTION_MM:Float = 0.05;

  /** Impact energy per unit mass gives stop stiffness per mass v²/d², hence tau = d/v. */
  public function ramStopResponse():materia.assembly.AssemblyJointStop
    return {timeConstantSec: RAM_STOP_DEFLECTION_MM / phaseSpeeds.maximumSpeed(), dampingRatio: 1};

  public final profile:PressBrakeProfile = StopControlled;
  public final bedLength:Float = 1600;
  public final bedHeight:Float = 800;
  public final openHeight:Float = 320;
  public final stroke:Float = STROKE_MM;
  public final throat:Float = 230;
  public final capacityN:Float = 40 * 1000 * 9.80665;
  public final gaugeWidth:Float = 800;
  public final gaugeTravel:Float = 500;
  public final gaugeRTravel:Float = 120;
  public final toolLayout:ToolLayout;
  public final cylinder:HydraulicCylinder;
  public final phaseSpeeds:CylinderPhaseSpeeds;
  public final supplyPressurePa:Float;
  public final gaugeBaseHeight:Float;
  final poses:Map<String, AssemblyFrame> = [];
  final toolDatums:Array<PressToolDatum> = [];

  public function pressAssembly():MachineAssembly return this;
  public function pressProfile():PressBrakeProfile return profile;
  public function pressCapacityN():Float return capacityN;
  public function pressToolLayout():ToolLayout return toolLayout;

  public function pressGeometryDatums():PressGeometryDatums return {
    bed: "bed",
    ram: "ram",
    throat: "bed",
    fingers: ["fingerLeft", "fingerRight"],
    ramJoint: "Y1",
    depthJoint: "depth",
    gaugeXJoint: "X",
    gaugeRJoint: withR ? "R" : null,
    topSwitch: "ram-top",
    fingerSwitches: ["fingerLeft-contact", "fingerRight-contact"],
    tools: [for (tool in toolDatums) {
      station: tool.station,
      punch: tool.punch,
      die: tool.die,
      punches: tool.punches.copy(),
      dies: tool.dies.copy()
    }]
  };

  public function new(public final withR:Bool = true, ?layout:ToolLayout, ?phases:CylinderPhaseSpeeds,
      public final fingerHalfSpacing:Float = 300, installedTooling:Bool = true, gaugeDownTravel:Float = 0) {
    super();
    if (!Math.isFinite(fingerHalfSpacing) || fingerHalfSpacing <= GaugeFinger.WIDTH_MM / 2
      || fingerHalfSpacing > (gaugeWidth - GaugeFinger.WIDTH_MM) / 2) {
      throw "Manual finger spacing must separate both fingers and keep them on the backgauge carrier";
    }
    cylinder = HydraulicCylinder(160, 100, STROKE_MM);
    phaseSpeeds = phases ?? referencePhaseSpeeds();
    if (Math.abs(phaseSpeeds.stroke - STROKE_MM) > 1e-6) throw "Press flow setup must match the ram stroke";
    supplyPressurePa = capacityN / (2 * cylinder.pistonArea());
    final punch = ToolingCatalogue.straight();
    final die = ToolingCatalogue.dies()[1];
    final punchRow = ToolRow([ToolSegment(Punch(punch), 100), ToolSegment(Punch(punch), 50)], [0]);
    final dieRow = ToolRow([ToolSegment(SingleV(die), 200)], []);
    toolLayout = layout ?? ToolLayout(bedLength,
      [ToolStation("V12", punchRow, dieRow, (bedLength - 200) / 2)]);
    if (toolLayout.bedLength != bedLength || toolLayout.stations().length == 0)
      throw "Reference press needs installed tooling on its 1600 mm bed";
    var minimumDie = Math.POSITIVE_INFINITY;
    for (station in toolLayout.stations()) {
      minimumDie = Math.min(minimumDie,
        materia.machine.pressbrake.ToolProfiles.height(station.dies.profile));
    }
    // Additional physical downward rail travel registers a formed lip below the die-top datum.
    if (!Math.isFinite(gaugeDownTravel) || gaugeDownTravel < 0 || gaugeDownTravel > minimumDie)
      throw "Downward gauge travel must keep the finger contact at or above the bed";
    gaugeBaseHeight = bedHeight + minimumDie;
    group("Frame");
    final frame = PressFrame();
    place("bed", frame, at(0, 0, 0));
    for (side in [-1, 1]) {
      final name = side < 0 ? "Left" : "Right";
      final joint = side < 0 ? "Y1" : "Y2";
      group("Ram");
      mounted('cylinder$name', side < 0 ? cylinder : HydraulicCylinder(160, 100, STROKE_MM), "mount", "bed",
        'cylinder$name');
      final rod = cylinder.movingRod();
      place('rod$name', rod, AssemblyFrames.compose(pose('cylinder$name'),
        at(0, 0, cylinder.bodyLength + cylinder.stemLength)));
      addMateOnAxis(joint, "prismatic", 'cylinder$name', "extension", 'rod$name', "mount", {
        axis: AssemblyVector(0, 1, 0),
        value: 0,
        limits: {
          lower: 0,
          upper: stroke,
          velocity: null,
          effort: null,
          overtravel: 1
        }
      });
      setJointStop(joint, ramStopResponse());
      mounted('scale$name', LinearScale(stroke + 40, 1000), "mount", "bed", 'scale$name');
      addEncoder('ram$name', joint, 'scale$name');
    }
    addCoupling("torsion-bar", "Y1", "Y2", 1);
    group("Hydraulics");
    final supply = PressHydraulicSupply(supplyPressurePa);
    mounted("hydraulicSupply", supply, "mount", "bed", "hydraulicSupply");
    mounted("hydraulicPump", PressBlock("PRESS-HYDRAULIC-PUMP", "Assumed hydraulic pump envelope", 60, 60, 60),
      "mount", "hydraulicSupply", "pump");
    mounted("hydraulicMotor",
      PressBlock("PRESS-HYDRAULIC-MOTOR", "Assumed hydraulic pump motor envelope", 60, 60, 60), "mount",
      "hydraulicSupply", "motor");
    final valve = PressHydraulicValve();
    mounted("ramValve", valve, "mount", "hydraulicSupply", "valve");
    final hose:materia.machine.component.BomItem = {
      partNumber: "ASSUMED-HYDRAULIC-G1/2-HOSE",
      fingerprint: BomRevision.fingerprint("hydraulic-hose|G1/2", 1),
      description: "Assumed G1/2 hydraulic hose assembly",
      quantity: 1,
      material: null,
      procurement: Buy(null, null, null),
      maturity: "Assumed",
      requirements: [ProcurementCodec.choice("thread", "G1/2")]
    };
    connectPorts("hydraulic-feed", "hydraulicSupply", "P", "ramValve", "P", hose);
    connectPorts("hydraulic-return", "ramValve", "T", "hydraulicSupply", "T", hose);
    for (chamber in ["A", "B"]) {
      mounted('ramDistribution$chamber', FluidManifold(Hydraulic, 2), "mount", "ramValve",
        'distribution$chamber');
      connectPorts('ramDistribution$chamber-feed', "ramValve", chamber, 'ramDistribution$chamber', "input", hose);
    }
    for (side in [-1, 1]) {
      final name = side < 0 ? "Left" : "Right";
      final outlet = side < 0 ? "out1" : "out2";
      connectPorts('ram$name-A', "ramDistributionA", outlet, 'cylinder$name', "A", hose);
      connectPorts('ram$name-B', "ramDistributionB", outlet, 'cylinder$name', "B", hose);
      addCylinder('hydraulic$name', side < 0 ? "Y1" : "Y2", 'cylinder$name', "ramValve", phaseSpeeds);
    }
    // Assumed 0.1 mm switch windows and release hysteresis; coordinates are measured ram travel.
    addSwitch("ram-top", "Y1", {lower: -0.1, upper: 0.1, velocity: null, effort: null}, 0.1);
    addSwitch("ram-speed-change", "Y1", {lower: phaseSpeeds.changePoint, upper: stroke, velocity: null, effort: null},
      0.1);
    addSwitch("ram-bottom", "Y1", {lower: stroke - 0.1, upper: stroke + 0.1, velocity: null, effort: null}, 0.1);
    group("Ram");
    final ram = PressBlock("PRESS-RAM", "Ram beam", bedLength - 50, 50, 220);
    ram.seat("cylinderLeft", AssemblyFrames.compose(at(-650, 0, 220),
      AssemblyFrames.compose(AssemblyFrame(0, 0, 0, 1, 0, 0, 0), AssemblyFrames.axial(0, 0, 0))));
    mounted("ram", ram, "cylinderLeft", "rodLeft", "mount");
    for (side in [-1, 1]) {
      final name = side < 0 ? "Left" : "Right";
      final guide = PressBlock("PRESS-RAM-GUIDE", "Ram guide", 40, 25, 200);
      guide.seat("rear", at(0, 12.5, 0));
      guide.seat("front", at(0, -12.5, 0));
      ram.seat('guide$name', at(side * 755, -25, 30));
      mounted('guide$name', guide, "rear", "ram", 'guide$name');
      final bracket = PressBlock('PRESS-RAM-GUIDE-BRACKET-${name.toUpperCase()}', 'Ram torsion bracket $name', 40, 25,
        200);
      bracket.seat("rear", at(0, 12.5, 0));
      bracket.seat("bar", at(-side * 20, 0, 180));
      mounted('ramBracket$name', bracket, "rear", 'guide$name', "front");
    }
    // Both rods travel together; their ram seats remain coincident throughout the stroke.
    addMemberConnector("ram", "tool-mount", at(0, 0, 0));
    final bar = PressBlock("PRESS-TORSION-BAR", "Torsion bar", 1470, 20, 20);
    bar.seat("left", at(-735, 0, 0));
    mounted("torsionBar", bar, "left", "ramBracketLeft", "bar");
    if (installedTooling) installTools();
    for (side in [-1, 1]) {
      final name = side < 0 ? "Left" : "Right";
      group("Sheet support");
      final support = PressBlock("PRESS-FRONT-SHEET-SUPPORT", "Front sheet support", 80, 300, 20);
      support.seat("rear", at(0, 150, 0));
      mounted('support$name', support, "rear", "bed", 'support$name');
      group("Safety");
      mounted('curtain$name', PressLightCurtain(), "mount", "bed", 'curtain$name');
    }
    // Assumed 48 V bus covers simultaneous peak servo demand and a 1.5 kW braking shunt.
    group("Electrical");
    mounted("cabinet", PressCabinet(), "mount", "bed", "cabinet");
    mounted("power",
      PowerSupply(ServoMotor.LOW_VOLTAGE_BUS, materia.machine.control.power.DcCurrent(30), 3, 120, 60, 30, 1500),
      "mount",
      "cabinet", "power");
    // The depth stop slides on a real rail hung from the upper crossmember.
    group("Depth stop");
    mounted("depthRail", LinearRail.metric("MGN12C", 300), "base", "bed", "depthRail");
    addMemberConnector("depthRail", "block-start", AssemblyFrames.axial(0, 0, 140));
    place("depthBlock", LinearRailBlock.metric("MGN12C"), AssemblyFrames.compose(pose("depthRail"), at(0, 0, 140)));
    addMateOnAxis("depth", "prismatic", "depthRail", "block-start", "depthBlock", "rail", {
      axis: AssemblyVector(0, -1, 0),
      value: 0,
      limits: {
        lower: 0,
        upper: stroke,
        velocity: null,
        effort: null,
        overtravel: 1
      }
    });
    final stop = PressBlock("PRESS-DEPTH-STOP", "Mechanical depth stop", 100, 80, 40);
    stop.seat("block", AssemblyFrame(0, 40, 20, 0, 0, 1, 0));
    stop.seat("nutBracket", at(90, 0, 40));
    mounted("depthStop", stop, "block", "depthBlock", "top");
    servoScrew({
      joint: "depth",
      carriage: "depthStop",
      id: "depth",
      screw: PressBallScrew(300),
      screwPose: at(730, 447, 940),
      axis: AssemblyVector(0, 0, -1),
      along: AssemblyVector(0, 0, 1),
      motorName: "GENERIC-LV-SERVO-50W",
      outlet: 1
    });
    group("X backgauge");
    final carriage = PressGaugeCarriage();
    final gaugeRail = LinearRail.metric("MGN12C", 650);
    for (side in [-1, 1]) {
      final name = side < 0 ? "Left" : "Right";
      mounted('gaugeRail$name', gaugeRail, "base", "bed", 'gaugeRail$name');
    }
    final block = LinearRailBlock.metric("MGN12C");
    if (80 + gaugeTravel + block.spec.blockLength / 2 > gaugeRail.length)
      throw "Backgauge block must stay on its physical rail through full X travel";
    addMemberConnector("gaugeRailLeft", "block-start", AssemblyFrames.axial(0, 0, 80));
    place("gaugeBlockLeft", block, AssemblyFrames.compose(pose("gaugeRailLeft"), at(0, 0, 80)));
    addMateOnAxis("X", "prismatic", "gaugeRailLeft", "block-start", "gaugeBlockLeft", "rail", {
      axis: AssemblyVector(0, 1, 0),
      value: 0,
      limits: {
        lower: 0,
        upper: gaugeTravel,
        velocity: null,
        effort: null,
        overtravel: 1
      }
    });
    mounted("gaugeX", carriage, "blockLeft", "gaugeBlockLeft", "top");
    mounted("gaugeBlockRight", LinearRailBlock.metric("MGN12C"), "top", "gaugeX", "blockRight");
    final alongY = materia.machine.assembly.AxisBuilder.orient(0, 180, 635, [0.0, 0.0, 1.0], [0.0, 1.0, 0.0]);
    servoScrew({
      joint: "X",
      carriage: "gaugeX",
      id: "gaugeX",
      screw: PressBallScrew(650),
      screwPose: alongY,
      axis: AssemblyVector(0, 1, 0),
      along: AssemblyVector(0, 1, 0),
      motorName: "GENERIC-LV-SERVO-200W",
      outlet: 2
    });
    group(withR ? "R backgauge" : "X backgauge");
    final gaugeParent = withR ? "gaugeR" : "gaugeFixed";
    final lift = PressGaugeLift(fingerHalfSpacing);
    for (side in [-1, 1]) {
      final name = side < 0 ? "Left" : "Right";
      mounted('gaugeRRail$name', LinearRail.metric("MGN12C", 300), "base", "gaugeX", 'liftRail$name');
    }
    addMemberConnector("gaugeRRailLeft", "lift-start", AssemblyFrames.axial(0, 0, gaugeBaseHeight - 750));
    final liftBlock = LinearRailBlock.metric("MGN12C");
    if (withR) {
      place("gaugeRBlockLeft", liftBlock,
        AssemblyFrames.compose(pose("gaugeRRailLeft"), at(0, 0, gaugeBaseHeight - 750)));
      addMateOnAxis("R", "prismatic", "gaugeRRailLeft", "lift-start", "gaugeRBlockLeft", "rail", {
        axis: AssemblyVector(0, 1, 0),
        value: 0,
        limits: {
          lower: -gaugeDownTravel,
          upper: gaugeRTravel,
          velocity: null,
          effort: null,
          overtravel: 1
        }
      });
    } else {
      place("gaugeRBlockLeft", liftBlock,
        AssemblyFrames.compose(pose("gaugeRRailLeft"), at(0, 0, gaugeBaseHeight - 750)));
      addMate("manual-lift-height", "fixed", "gaugeRRailLeft", "lift-start", "gaugeRBlockLeft", "rail");
    }
    mounted(gaugeParent, lift, "blockLeft", "gaugeRBlockLeft", "top");
    mounted("gaugeRBlockRight", LinearRailBlock.metric("MGN12C"), "top", gaugeParent, "blockRight");
    if (withR) {
      servoScrew({
        joint: "R",
        carriage: gaugeParent,
        id: "gaugeR",
        screw: PressBallScrew(400),
        screwPose: at(450, 270, 650),
        axis: AssemblyVector(0, 0, 1),
        along: AssemblyVector(0, 0, 1),
        motorName: "GENERIC-LV-SERVO-100W",
        outlet: 3
      });
    }
    for (side in [-1, 1]) {
      final id = side < 0 ? "fingerLeft" : "fingerRight";
      place(id, GaugeFinger(), at(side * fingerHalfSpacing, 0, gaugeBaseHeight));
      final joint = '$id-hinge';
      addMateOnAxis(joint, "revolute", gaugeParent, side < 0 ? "fingerLeft" : "fingerRight", id, "mount", {
        axis: AssemblyVector(-1, 0, 0),
        value: 0,
        limits: {
          lower: -GaugeFinger.DROP_ANGLE,
          upper: 0,
          velocity: null,
          effort: null,
          overtravel: GaugeFinger.OVERTRAVEL
        }
      });
      setPassive(joint);
      setJointStop(joint, GaugeFinger.stopResponse());
      addSwitch('$id-contact', joint, GaugeFinger.contactWindow(), GaugeFinger.SWITCH_HYSTERESIS);
      bindSwitchSource('$id-contact', id, "contact");
    }
  }

  function installTools():Void {
    group("Tooling");
    for (station in toolLayout.stations()) {
      var firstDie:Null<String> = null;
      var firstPunch:Null<String> = null;
      final dies:Array<String> = [];
      final punches:Array<String> = [];
      for (placement in station.dies.placements(station.offset - bedLength / 2)) {
        final id = '${station.id}-die-${Dimension.format(placement.start)}';
        dies.push(id);
        if (firstDie == null) firstDie = id;
        final mountX = placement.segment.connector("mount").frame.x;
        addMemberConnector("bed", '$id-seat', AssemblyFrames.axial(placement.start + mountX, 0, bedHeight));
        mounted(id, placement.segment, "mount", "bed", '$id-seat');
      }
      for (placement in station.punches.placements(station.offset - bedLength / 2)) {
        final id = '${station.id}-punch-${Dimension.format(placement.start)}';
        punches.push(id);
        if (firstPunch == null) firstPunch = id;
        final punchHeight = materia.machine.pressbrake.ToolProfiles.height(placement.segment.profile);
        final dieHeight = materia.machine.pressbrake.ToolProfiles.height(station.dies.profile);
        final holderHeight = openHeight - punchHeight - dieHeight - OPEN_TOOL_GAP_MM;
        if (holderHeight <= 0) throw "Tool stack leaves no space for the upper clamp";
        final mountX = placement.segment.connector("mount").frame.x;
        addMemberConnector("ram", '$id-seat', AssemblyFrames.axial(placement.start + mountX, 0, 0));
        mounted('$id-clamp', ToolClamp(Manual, placement.segment.length, 40, holderHeight), "mount", "ram",
          '$id-seat');
        mounted(id, placement.segment, "mount", '$id-clamp', "tool");
      }
      if (firstPunch == null || firstDie == null) throw 'Station "${station.id}" has no physical contact members';
      toolDatums.push({station: station.id, punch: firstPunch, die: firstDie, punches: punches, dies: dies});
    }
  }

  function servoScrew(spec:ServoScrewSpec):Void {
    final joint = spec.joint;
    final id = spec.id;
    final screw = spec.screw;
    group(switch joint {
      case "depth": "Depth stop/Drive";
      case "X": "X backgauge/Drive";
      case "R": "R backgauge/Drive";
      default: joint + "/Drive";
    });
    final motor = ServoMotor.model(spec.motorName);
    final supportParent = joint == "R" ? "gaugeX" : "bed";
    mounted('$id-motorPlate', PressMotorPlate(), "base", supportParent,
      if (joint == "X") "gaugeMotorPlate" else if (joint == "R") "liftMotorPlate" else "depthMotorPlate");
    mounted('$id-motor', motor, "mountFace", '$id-motorPlate', "motor");
    place('$id-screw', screw, spec.screwPose);
    addMateOnAxis('$id-turn', "continuous", '$id-motor', "shaftAxis", '$id-screw', "input",
      {axis: AssemblyVector(0, 1, 0)});

    final nut = BallNut();
    mounted('$id-nutBracket', PressNutBracket(nut, if (joint == "X") 100 else if (joint == "R") 200 else 140,
      joint == "X" ? 100 : 60), "mount", spec.carriage, "nutBracket");
    mounted('$id-nut', nut, "mountFace", '$id-nutBracket', "nut");

    final near = ScrewSupportUnit.bk12();
    final far = ScrewSupportUnit.bf12();
    final nearPosition = BallScrew.INPUT_JOURNAL_LENGTH / 2;
    final farPosition = screw.totalLength - BallScrew.JOURNAL_LENGTH / 2;
    mounted('$id-supportNear', near, "mount", supportParent,
      if (joint == "X") "gaugeNearSupport" else if (joint == "R") "liftNearSupport" else "depthNearSupport");
    mounted('$id-supportFar', far, "mount", supportParent,
      if (joint == "X") "gaugeFarSupport" else if (joint == "R") "liftFarSupport" else "depthFarSupport");

    final sense = materia.machine.assembly.Sense.SenseTools.fromAlignment(spec.axis.x * spec.along.x
      + spec.axis.y * spec.along.y + spec.axis.z * spec.along.z);
    addTransmission('$id-lead', joint, '$id-turn', Transmission.LeadScrew('$id-screw', '$id-nut'), sense);
    supportScrew('$id-lead', near.support, far.support, farPosition - nearPosition);
    mounted('$id-driver', MotorDriver("GENERIC-LV-SERVO-AMP", materia.machine.control.power.PhaseRmsCurrent(32)),
      "mount",
      "cabinet", 'driver${spec.outlet}');
    connectPorts('$id-power', "power", 'power${spec.outlet}', '$id-driver', "power");
    addMotor('$id-drive', '$id-turn', '$id-motor', '$id-driver');
  }

  static function at(x:Float, y:Float, z:Float):AssemblyFrame return AssemblyFrames.translation(x, y, z);

  function place(id:String, part:MachineComponent, pose:AssemblyFrame):Void {
    addComponent(id, part, pose);
    poses.set(id, pose);
  }

  /** Locate from connectors owned by the two parts, without adding pose-derived datums. */
  function mounted(id:String, part:MachineComponent, connector:String, parent:String, seat:String):Void {
    final parentFrame = memberConnectorFrame(parent, seat);
    final childFrame = part.connector(connector).frame;
    place(id, part,
      AssemblyFrames.compose(AssemblyFrames.compose(pose(parent), parentFrame), AssemblyFrames.inverse(childFrame)));
    addMate('$id-fixed', "fixed", parent, seat, id, connector);
  }

  function pose(id:String):AssemblyFrame {
    final result = poses.get(id);
    if (result == null) throw 'Press has no member "$id"';
    return result;
  }
}
