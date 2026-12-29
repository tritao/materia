package materia.machine.testing;

import materia.assembly.AssemblyFrames;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.AxisBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ConnectorRole;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.motion.LinearRail;
import materia.machine.motion.LinearRailBlock;
import materia.machine.motion.MotorDriver;
import materia.machine.motion.NemaStepper;
import materia.machine.motion.PowerSupply;
import materia.machine.motion.transmission.TimingBelt;
import materia.machine.motion.transmission.TimingBelt.BeltWrap;
import materia.machine.motion.transmission.TimingPulley;
import materia.project.SceneArtifact;
import std.bytes.Bytes;

/** A rectangular plate or block standing on its base (z=0), centred on its origin. */
private class PlotterBlock extends MachineComponent {

  public function new(drawing:String, public final width:Float, public final depth:Float, public final height:Float,
      material:String, name:String) {
    if (!(width > 0) || !(depth > 0) || !(height > 0)) throw "Plotter block needs positive dimensions";
    super('${name.toUpperCase()}-${Dimension.format(width)}x${Dimension.format(depth)}x${Dimension.format(height)}',
      name,
      material,
      true);
    declareDrawingNumber(drawing);
    addFacet(materia.machine.component.ProcurementIntent(Make("CNC machining")));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }

  override public function revisionFingerprint():Null<String> {
    if (drawingNumber == null) return null;
    return materia.machine.component.BomRevision.fingerprint([
      drawingNumber,
      materialSpec(),
      materia.machine.component.ComponentNumberKey.encode(width),
      materia.machine.component.ComponentNumberKey.encode(depth),
      materia.machine.component.ComponentNumberKey.encode(height)
    ].join("|"), 1);
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature>
    return b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, height), "Block");
}

/** A round pin standing on its base (z=0): an idler's axle, or the pen, whose `tip` is the pin's far end. */
private class PlotterPin extends MachineComponent {

  public function new(drawing:Null<String>, public final diameter:Float, public final length:Float, name:String,
      material:String = "steel",
      notSupplied:Bool = false) {
    if (!(diameter > 0) || !(length > 0)) throw "Plotter pin needs a positive diameter and length";
    super('${name.toUpperCase().split(" ").join("-")}-D${Dimension.format(diameter)}-L${Dimension.format(length)}',
      name,
      material,
      true);
    if (drawing != null) declareDrawingNumber(drawing);
    addFacet(materia.machine.component.ProcurementIntent(notSupplied ? NotSupplied : Make("turning")));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("tip", ConnectorRole.Axis, AssemblyFrames.axial(0, 0, 0));
  }

  override public function revisionFingerprint():Null<String> {
    return materia.machine.component.BomRevision.fingerprint([
      drawingNumber ?? "PlotterPin",
      materialSpec(),
      materia.machine.component.ComponentNumberKey.encode(diameter),
      materia.machine.component.ComponentNumberKey.encode(length)
    ].join("|"), 1);
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature>
    return b.label(b.cylinderZ(diameter / 2, 0, length), "Pin");
}

/** Shared CoreXY pen plotter test fixture for MachineKit, MotionKit, SR2 baseline, and App suites. */
class CoreXyPlotterFixture extends AxisBuilder {
  public static inline final ASSEMBLY_ID:String = "corexy-plotter";
  public static inline final RAIL:String = "MGN12C";
  public static inline final BASE_WIDTH:Float = 300;
  public static inline final BASE_DEPTH:Float = 260;
  public static inline final BASE_TOP:Float = 8;
  /** GT2 belts, 20-tooth pulleys: pitch radius 6.366 mm. */
  public static inline final TEETH:Int = 20;
  public static inline final BELT_WIDTH:Float = 6;
  /** Motor columns at x = ±COLUMN_X, and the rear and front idlers at y = ±CORNER_Y. */
  public static inline final COLUMN_X:Float = 100;
  public static inline final CORNER_Y:Float = 90;
  /** The idler of the other belt next to each rear motor, this far in from the motor's column. */
  public static inline final INNER_X:Float = 66;
  /** The Y rails, outside the motors. */
  public static inline final RAIL_X:Float = 135;
  public static inline final RAIL_LENGTH:Float = 200;
  /** Supply of the stepper drivers, as on most desktop machines. */
  public static inline final SUPPLY_VOLTS:Float = 24;
  /** Jerk of each axis, mm/s³: about 0.07 s to X's full acceleration. */
  public static inline final AXIS_JERK:Float = 1.0e6;
  /** Pen tip height above the bed's top at (0, 0), set by the pen's length. */
  public static inline final PEN_BASE:Float = 14;

  public final motor:NemaStepper;
  public final specs:Array<AxisBuilder.AxisSpec> = [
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
    final shaft = motor.variant.shaftLength;
    pulleyRadius = TimingPulley.profileDimensions(GT2).pitch * TEETH / (2 * Math.PI);
    final up = [0.0, 0, 1];
    final alongY = [0.0, 1, 0];
    final front = [0.0, -1, 0];
    final alongX = [1.0, 0, 0];
    final railSpec = LinearRailBlock.metric(RAIL).spec;
    final motorFace = BASE_TOP + motor.bodyLength;
    levelA = motorFace + shaft - BELT_WIDTH - 1;
    levelB = levelA - BELT_WIDTH - 1;
    final R = pulleyRadius;
    group("Frame");

    place("base",
      PlotterBlock("PLOTTER-BASE", BASE_WIDTH, BASE_DEPTH, BASE_TOP, "aluminium 6061", "Base plate"),
      AssemblyFrames.translation(0, 0, 0));
    final railTop = BASE_TOP + railSpec.railHeight;
    final blockTop = BASE_TOP + railSpec.blockHeight;
    for (side in [-1, 1]) {
      final name = side < 0 ? "Left" : "Right";
      attach('railY$name',
        LinearRail.metric(RAIL, RAIL_LENGTH),
        AxisBuilder.orient(side * RAIL_X, -RAIL_LENGTH / 2, railTop, up, alongY),
        "base");
    }

    // The belts' loops in their plane, with the gantry's idlers at y = 0, where the gantry starts.
    final beltA = TimingBelt(GT2,
      BELT_WIDTH,
      [
        BeltWrap(-INNER_X, 0, R, 1),
        BeltWrap(COLUMN_X - 2 * R, -2 * R, R, -1),
        BeltWrap(COLUMN_X, -CORNER_Y, R, 1),
        BeltWrap(COLUMN_X, CORNER_Y, R, 1),
        BeltWrap(-INNER_X, CORNER_Y, R, 1)
      ]);
    final beltB = TimingBelt(GT2,
      BELT_WIDTH,
      [
        BeltWrap(INNER_X, 0, R, -1),
        BeltWrap(-(COLUMN_X - 2 * R), -2 * R, R, 1),
        BeltWrap(-COLUMN_X, -CORNER_Y, R, -1),
        BeltWrap(-COLUMN_X, CORNER_Y, R, -1),
        BeltWrap(INNER_X, CORNER_Y, R, -1)
      ]);
    group("XY motion");
    attach("beltA", beltA, AssemblyFrames.translation(0, 0, levelA), "base");
    attach("beltB", beltB, AssemblyFrames.translation(0, 0, levelB), "base");

    // Motors on the frame, one belt each, the shaft carrying the belt's driving pulley.
    attach("motorA", motor, AxisBuilder.orient(COLUMN_X, CORNER_Y, motorFace, [0.0, 1, 0], up), "base");
    attach("motorB",
      NemaStepper.frame(17), AxisBuilder.orient(-COLUMN_X, CORNER_Y, motorFace, [0.0, 1, 0], up), "base");
    final pinLength = levelA + BELT_WIDTH + 2 - BASE_TOP;
    final wraps = [beltA.wraps(), beltB.wraps()];
    final beltIds = ["A", "B"];
    final belts = [beltA, beltB];
    final levels = [levelA, levelB];
    final frameWraps = [[2, 3, 4], [2, 3, 4]];
    for (b in 0...2) {
      final letter = beltIds[b];
      final belt = belts[b];
      final level = levels[b];
      final loop = wraps[b];
      for (w in frameWraps[b]) {
        final wrap = loop[w];
        final id = if (w == 3) 'pulley$letter' else 'idler$letter${w == 2 ? "Front" : "Rear"}';
        final pose = AssemblyFrames.translation(wrap.x, wrap.y, level);
        var parent = 'motor$letter';
        if (w != 3) {
          parent = '${id}Pin';
          attach(parent,
            PlotterPin("PLOTTER-FRAME-IDLER-PIN", motor.variant.shaftDiameter, pinLength, "Idler pin"),
            AssemblyFrames.translation(wrap.x, wrap.y, BASE_TOP),
            "base");
        }
        hang(id, beltPulley(), pose, parent);
        turnCoreXyPulley({
          id: id,
          parent: parent,
          beltId: 'belt$letter',
          belt: belt,
          wrap: wrap,
          onFrame: true,
          driving: w == 3
        });
      }
    }

    // Gantry: a bracket on each rail block carrying the idlers of both belts at that end, and the crossbar
    // between them. Only the left block's joint is the axis: the right block is bolted to the gantry.
    final ySpec = specs[1];
    final xSpec = specs[0];
    final bracketBase = blockTop;
    slide(ySpec,
      "railYLeft",
      "blockYLeft",
      LinearRailBlock.metric(RAIL),
      AxisBuilder.orient(-RAIL_X, 0, railTop, up, alongY),
      {x: 0, y: 1, z: 0});
    attach("bracketLeft",
      PlotterBlock("PLOTTER-GANTRY-BRACKET", 80, 36, 6, "aluminium 6061", "Gantry bracket"),
      AssemblyFrames.translation(-95, 0, bracketBase),
      "blockYLeft");
    final barHeight = 20.0;
    attach("crossbar",
      PlotterBlock("PLOTTER-GANTRY-CROSSBAR", 190, 20, barHeight, "aluminium 6061", "Gantry crossbar"),
      AssemblyFrames.translation(0, 20, bracketBase),
      "bracketLeft");
    attach("bracketRight",
      PlotterBlock("PLOTTER-GANTRY-BRACKET", 80, 36, 6, "aluminium 6061", "Gantry bracket"),
      AssemblyFrames.translation(95, 0, bracketBase),
      "crossbar");
    attach("blockYRight",
      LinearRailBlock.metric(RAIL),
      AxisBuilder.orient(RAIL_X, 0, railTop, up, alongY),
      "bracketRight");
    for (b in 0...2) {
      final letter = beltIds[b];
      final loop = wraps[b];
      final level = levels[b];
      for (w in 0...2) {
        final wrap = loop[w];
        final id = 'idler$letter${w == 0 ? "Start" : "End"}';
        final pin = '${id}Pin';
        attach(pin,
          PlotterPin("PLOTTER-GANTRY-IDLER-PIN", motor.variant.shaftDiameter,
          pinLength - (bracketBase + 6 - BASE_TOP), "Idler pin"),
          AssemblyFrames.translation(wrap.x, wrap.y, bracketBase + 6),
          wrap.x < 0 ? "bracketLeft" : "bracketRight");
        hang(id, beltPulley(), AssemblyFrames.translation(wrap.x, wrap.y, level), pin);
        turnCoreXyPulley({
          id: id,
          parent: pin,
          beltId: 'belt$letter',
          belt: belts[b],
          wrap: wrap,
          onFrame: false,
          driving: false
        });
      }
    }

    // Carriage on a rail along the crossbar's front face (y = 10), clamping both belts' gantry strands.
    final railXFace = 10 - railSpec.railHeight;
    final railLength = 160.0;
    final railZ = bracketBase + barHeight / 2;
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
    final blockFront = railXFace - (railSpec.blockHeight - railSpec.railHeight);
    final plateBase = bracketBase - 2;
    final plateHeight = levelB - 3 - plateBase;
    attach("carriagePlate",
      PlotterBlock("PLOTTER-CARRIAGE", 40, 6, plateHeight, "aluminium 6061", "Carriage plate"),
      AssemblyFrames.translation(0, blockFront - 3, plateBase),
      "blockX");
    final padBase = plateBase + plateHeight;
    final padTop = levelA + BELT_WIDTH + 2;
    attach("clamp",
      PlotterBlock("PLOTTER-BELT-CLAMP", 24, 9, padTop - padBase, "aluminium 6061", "Belt clamp"),
      AssemblyFrames.translation(0, blockFront - 4.5, padBase),
      "carriagePlate");
    for (b in 0...2) {
      final letter = b == 0 ? "A" : "B";
      final clampPose = zeroPoses.get("clamp");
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
    final penLength = padBase - PEN_BASE;
    attach("pen",
      PlotterPin(null, 8, penLength, "Pen", "plastic", true),
      AssemblyFrames.translation(0, blockFront - 6 - 4, PEN_BASE),
      "carriagePlate");
    exposeConnector("penTip", "pen", "tip");

    // Supply and drivers stay on the fixed frame; the supply's service port sets their voltage.
    group("Electrical");
    attach("powerSupply",
      PowerSupply(materia.machine.control.power.DcVoltage(SUPPLY_VOLTS), materia.machine.control.power.DcCurrent(10),
      2),
      AssemblyFrames.translation(BASE_WIDTH / 2 + 70, 0, BASE_TOP),
      "base");
    for (entry in [{id: "A", x: -30.0}, {id: "B", x: 30.0}]) {
      final driver = 'driver${entry.id}';
      attach(driver,
        MotorDriver("GENERIC-TMC2209", materia.machine.control.power.PhaseRmsCurrent(1.68), 16),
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
  function beltPulley():TimingPulley return TimingPulley(GT2, TEETH, motor.variant.shaftDiameter, BELT_WIDTH);

  /** Geometry, joints and initial pose of the plotter with its square-and-diagonal program. */
  public static function plotter():Bytes {
    final baseScene = AssemblyPreview.scene(CoreXyPlotterFixture(), ASSEMBLY_ID);
    final machine = baseScene.machineMotion;
    if (machine == null) throw "CoreXY plotter preview has no machine motion";
    final updatedMachine:materia.project.SceneArtifact.SceneArtifactMachineMotion = {
      belts: machine.belts,
      program: {
        positionTolerance: 2.5e-5,
        axes: ["x", "y"],
        loop: true,
        waypoints: [[0.03, 0.0], [0.03, 0.03], [0.0, 0.03], [0.0, 0.0], [0.03, 0.03], [0.0, 0.0]]
      },
      virtualDevice: true,
      contacts: machine.contacts,
      digitalProgram: machine.digitalProgram,
      pressBrake: machine.pressBrake,
      hobbing: machine.hobbing,
      enclosureGuard: machine.enclosureGuard,
      cableChains: machine.cableChains,
      printedPatterns: machine.printedPatterns
    };
    final scene:materia.project.SceneArtifact.SceneArtifactData = {
      extensions: baseScene.extensions,
      lengthUnit: baseScene.lengthUnit,
      metresPerUnit: baseScene.metresPerUnit,
      parts: baseScene.parts,
      assemblyDefinition: baseScene.assemblyDefinition,
      assemblyState: baseScene.assemblyState,
      presentation: baseScene.presentation,
      recipeDocument: baseScene.recipeDocument,
      recipeDiagnostics: baseScene.recipeDiagnostics,
      machining: baseScene.machining,
      mobileBase: baseScene.mobileBase,
      missions: baseScene.missions,
      robotTools: baseScene.robotTools,
      robotSensors: baseScene.robotSensors,
      machineMotion: updatedMachine,
      controllers: baseScene.controllers,
      signals: baseScene.signals,
      project: baseScene.project,
      printing: baseScene.printing
    };
    return SceneArtifact.encode(scene);
  }
}
