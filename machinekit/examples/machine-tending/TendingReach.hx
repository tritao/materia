import CncRouter.RouterPlate;
import TendingCyclePlan.TendingTransferDoor;
import TendingCyclePlan.TendingTransferRequest;
import TendingCyclePlan.TendingTransferRole;
import TendingPoses.TendingGuide;
import TendingPoses.TendingPose;
import TendingPoses.TendingSite;
import TendingPoses.TendingStance;
import TendingPoses.TendingTray;
import cadbridge.AssemblyPhysicalPartView;
import cadbridge.AssemblySimulationBridge;
import cadbridge.CellCollisionSnapshot.CellHullObservation;
import cadbridge.CellCollisionSnapshot;
import cadkit.modeling.AssemblyState;
import cadkit.modeling.Part;
import cadkit.parametric.GeometricConnectors;
import collisionkit.CollisionDescription;
import collisionkit.CollisionGeometry;
import collisionkit.CollisionMargins;
import collisionkit.CollisionPairRule;
import collisionkit.CollisionPairStatus;
import collisionkit.native.NativeCollisionWorld;
import machinekit.assembly.MachineAssembly;
import machinekit.control.DigitalSensor;
import machinekit.pneumatic.AirSupply;
import machinekit.robotics.CobotArm;
import machinekit.robotics.CobotClass;
import machinekit.robotics.DualArmGripperTool;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import motionkit.kinematics.PathRequest;
import motionkit.path.OrientationPolicy;
import motionkit.path.PoseLine;
import motionkit.path.PosePath;
import motionkit.path.PoseSampling;
import motionkit.path.PoseWaypoint;
import motionkit.planner.RrtConnect;
import motionkit.robot.CollisionPlannerSpace;
import motionkit.robot.HandlingPlanRunner;
import motionkit.robot.JointMotionPolicy;
import motionkit.robot.JointPathTiming;
import motionkit.robot.ManipulatorKinematics;
import motionkit.robot.ManipulatorPlannerSpace;
import motionkit.robot.StructuredJointPathPlanner;
import robotkit.collision.CollisionClearance;
import robotkit.collision.CollisionSceneBuilder.CollisionOwner;
import robotkit.manipulation.Grasp;
import robotkit.manipulation.IkOptions;
import robotkit.manipulation.Manipulator;
import robotkit.model.Frame;
import robotkit.model.JointType;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

typedef TendingReachResult = {
  var cls:CobotClass;
  var riser:Float;
  /** Placement of the complete arm subassembly on the cell riser. */
  var armPlacement:AssemblyFrame;
  /** Base-flange part frame after the same fixed mate used by the assembled cell. */
  var armBaseFlange:AssemblyFrame;
  var jointMargin:Float;
  var wristSine:Float;
  /** The checked vertical lift clear of the seat and jaws plus two clearance margins, in millimetres. */
  var handlingApproachMm:Float;
  /** Joint pose that parks the arm facing away from the mill during CNC cutting. */
  var parkPose:Array<Float>;
  /** TCP height over a tray slot that clears the seated blank before transit. */
  var trayClearanceMm:Float;
  /** The certified grasp in the blank's frame, in millimetres: the TCP at the contact, before any tool yaw. */
  var grasp:AssemblyFrame;
  /** Reach-certified joint poses, each keyed by its station and actual gripper TCP. */
  var poses:Array<TendingReachPose>;
  /** Complete certified joint paths; live planning checks every edge again. */
  var transfers:Array<TendingReachTransfer>;
  /** The actual cell-fixed pocket trays and their seat-floor poses, all in millimetres. */
  var trays:Array<TendingTrayLayout>;
  var tableFrame:AssemblyFrame;
  var tableOffset:Float;
  var tableWidth:Float;
  var tableDepth:Float;
  var tableTop:Float;
}

typedef TendingReachTransfer = {
  var request:TendingTransferRequest;
  var positions:Array<Array<Float>>;
}

typedef TendingReachPose = {
  var pose:TendingPose;
  var name:String;
  var tool:String;
  var position:Array<Float>;
  var target:AssemblyFrame;
  /** World-Z roll of this tool at the station, independent of the part heading. */
  var toolYaw:Float;
}

typedef TendingReachRequest = {
  var pose:TendingPose;
  var tool:String;
  var point:Array<Float>;
  var toolOffset:Transform3;
  /** A camera look: aim the frame `toolOffset` reaches along its +Z at `centre` from `distance` (mm), tilted by `tilt`. */
  @:optional var aim:TendingLookAim;
}

typedef TendingLookAim = {
  var centre:Array<Float>;
  var distance:Float;
  var tilt:Quat;
  var corners:Array<Vec3>;
}

typedef TendingTraySlot = {
  var name:String;
  var row:Int;
  var column:Int;
  var frame:AssemblyFrame;
}

typedef TendingTrayLayout = {
  var id:String;
  var frame:AssemblyFrame;
  var slots:Array<TendingTraySlot>;
  var pitchX:Float;
  var pitchY:Float;
  var width:Float;
  var depth:Float;
}

private typedef ReachClearanceCheck = {
  var space:ManipulatorPlannerSpace;
  var description:CollisionDescription;
  var build:collisionkit.CollisionBuild;
}

private typedef ReachCandidate = {
  var approach:TendingReachPose;
  var contact:Null<TendingReachPose>;
  var staging:Null<TendingReachPose>;
  var clearance:Null<TendingReachPose>;
  var descent:Null<Array<Array<Float>>>;
  /** The entry actually certified and timed during station selection. */
  var entry:Null<Array<Array<Float>>>;
  var exchanges:Array<TendingReachTransfer>;
  var seconds:Float;
}

private typedef TrayHandlingProjection = {
  var radius:Float;
  var minimumZ:Float;
}

private typedef ReachPayload = {
  var body:CellHullObservation;
  var holder:String;
  var contacts:Array<String>;
  var active:Bool;
}

private typedef ReachEnvironmentHull = {
  var id:String;
  var vertices:Array<Float>;
  var frame:AssemblyFrame;
  var scale:Float;
  var loose:Bool;
}

private typedef ReachPlacementCandidate = {
  var height:Float;
  var baseXOffset:Float;
  var baseYOffset:Float;
}

private typedef ReachHoldingPath = {
  var position:Array<Float>;
  var entry:Array<Array<Float>>;
  var exterior:Array<Array<Float>>;
}

/** One reversible route must be clear in each physical state in which it is used. */
private class ReachReuseFailure {
  public final reason:String;
  public function new(reason:String) this.reason = reason;
  public function toString():String return "Saved reach cannot be reused: " + reason;
}

/** These worlds are fixed for the lifetime of one placement evaluation. */
private class ReachCachedSpace extends motionkit.planner.CachedPlannerSpace {
  final source:ManipulatorPlannerSpace;
  public function new(source:ManipulatorPlannerSpace) {
    super(source);
    this.source = source;
  }
  public function dispose():Void source.dispose();
}

private class ReachPlannerStates implements motionkit.planner.PlannerSpace {
  final states:Array<ReachCachedSpace>;
  public function new(states:Array<ReachCachedSpace>) {
    if (states.length == 0) throw "A reach route needs its physical states";
    this.states = states;
    var first = states[0], low = first.lower(), high = first.upper();
    for (state in states) {
      if (state.dimension() != first.dimension()) throw "Reach states have different joint dimensions";
      var otherLow = state.lower(), otherHigh = state.upper();
      for (joint in 0...low.length) if (low[joint] != otherLow[joint]
        || high[joint] != otherHigh[joint]) throw "Reach states have different joint bounds";
    }
  }
  public function dimension():Int return states[0].dimension();
  public function lower():Array<Float> return states[0].lower();
  public function upper():Array<Float> return states[0].upper();
  public function invalid(q:Array<Float>):Null<String> {
    for (state in states) {
      var failure = state.invalid(q);
      if (failure != null) return failure;
    }
    return null;
  }
  public function edgesClear(edges:Array<Float>, count:Int):Array<Bool> {
    var clear = [for (_ in 0...count) true];
    for (state in states) {
      var checked = state.edgesClear(edges, count);
      for (index in 0...count) clear[index] = clear[index] && checked[index];
    }
    return clear;
  }
  public function dispose():Void for (state in states) state.dispose();
}

/** Static reach, with each physical gripper TCP at the vise, tray slots and both sides of the
 * doorway. Mill and blank geometry decide the poses; each gripper supplies its own envelope.
 * MotionKit certifies the actual timed joint paths when it admits the generated moveVia plans.
 */
class TendingReach {
  /** Opt-in diagnostics: distinguish cumulative VM allocations, retained heap and OS RSS. */
  static function memory(stage:String):Void {
    if (std.process.Environment.arguments().indexOf("--profile-memory") < 0) return;
    #if (haxeon || hl)
    println("Reach memory " + materia.project.CanonicalJson.write({
      stage: stage,
      time: std.time.Clock.unixTime(),
      heapBytes: std.memory.Collector.heapBytes().toFloat(),
      allocatedBytes: std.memory.Collector.allocatedBytes().toFloat(),
      collections: std.memory.Collector.collections().toFloat(),
      sinceCollection: std.memory.Collector.allocatedBytesSinceCollection().toFloat(),
      triggerBytes: std.memory.Collector.triggerBytes().toFloat()
    }));
    for (arg in std.process.Environment.arguments()) if (arg.startsWith("--profile-census=")) {
      std.memory.Collector.writeCensus(arg.substr("--profile-census=".length));
    }
    #end
    _ = std.io.Stdio.stdout().flush();
  }

  /** Bounded setup/fallback probe; deliberately rejects a proposal without starting IK or
   * changing any physical input. Never writes the stored certificate. */
  public static function profileSetup():Void {
    memory("process start");
    var inputs = new TendingReachInputs(null, true);
    memory("reference inputs ready");
    var previous = TendingReachLayout.decode(TendingReachCertificate.JSON).result;
    previous.trays[0].width += 1;
    try study(inputs.cell,
      TendingCyclePlan.bearingBlocks(), previous.armPlacement, previous, inputs, true) catch (error:Exception) {
      if (!(error is ReachProfileComplete)) throw error;
      memory("setup probe complete");
      return;
    }
    throw "Setup probe did not stop before search";
  }

  /** Same reuse/fallback path as store(), but profiling must never publish a certificate. */
  public static function profileSearch():Void {
    memory("process start");
    var inputs = new TendingReachInputs(null, true);
    memory("reference inputs ready");
    var production = TendingCyclePlan.bearingBlocks();
    var previous = TendingReachLayout.decode(TendingReachCertificate.JSON).result;
    study(inputs.cell, production, previous.armPlacement, previous, inputs, true);
    memory("search complete");
  }

  static inline var SEATED_STOCK:String = "machine:mill/seated-stock";
  static inline var MIN_JOINT_MARGIN:Float = 0.1;
  /**
   * Design input: the 1.3 m cobot class. The 850 mm class passed the single-gripper study's 15 poses; the
   * dual-gripper tool's handling and camera poses (separate load poses, the jaw sweep, closed-door trays) are certified on this
   * class only, and the smaller classes are not searched again (PLAN MT11/MT12).
   */
  public static final ARM_CLASS:CobotClass = Reach1300;
  /** Design input: the cell's fixed pedestal height, used by every study since the physical-tool clearance study. */
  public static inline var RISER_HEIGHT_MM:Float = 550.0;
  /**
   * Design input: free space between the folded tool and the base flange when the base is set back from the
   * doorway, assumed for hose bends and the wrist's swept corner.
   */
  static inline var BASE_TOOL_CLEARANCE_MM:Float = 20.0;
  /** Base stand-off behind the door opening that the stored layout certifies, in millimetres; a drift is a layout change. */
  static inline var CERTIFIED_STAND_OFF_MM:Float = 677.0;
  /** The tending gripper: a size-32 parallel gripper with 60 mm fingers and 16 mm of opening travel. */
  static inline var GRIPPER_SIZE:Int = 32;
  static inline var FINGER_LENGTH_MM:Float = 60.0;
  static inline var OPENING_TRAVEL_MM:Float = 16.0;
  /** Assumed replaceable pad width; the pad depth follows the stock face, less clearance at both edges. */
  static inline var FINGER_WIDTH_MM:Float = 6.0;
  /** The camera's distance from a tray's slot plane when it looks: the whole tray and its markers fill its view. */
  // At 430 mm a blank spans too few depth pixels for the 0.5 mm pose bound.
  // Straight-down measurement can move closer while keeping every label in view.
  static inline var LOOK_DISTANCE_MM:Float = 350.0;
  static inline var CALIBRATION_DISTANCE_MM:Float = 430.0;
  /** Tilt of the calibration views: enough turn about two axes for a well-conditioned hand-eye solve. */
  static inline var LOOK_TILT:Float = 0.20;
  /** Assumed adapter plate between the tool flange and both gripper bodies. */
  static inline var ADAPTER_THICKNESS_MM:Float = 10.0;
  // Improvements use a smaller search budget after a feasible incumbent is certified.
  static inline var APPROACH_SEARCH_ITERATIONS:Int = 256;
  /** Assumed fixture placement allowance on each side, beyond collision clearance. */
  public static inline var TRAY_PLACEMENT_ALLOWANCE_MM:Float = 1.0;
  /** Assumed placement allowance beyond the general collision margin for fixed sensor heads. */
  public static inline var PRESENCE_HEAD_MOUNT_ALLOWANCE_MM:Float = 1.0;
  /** Assumed lateral space between each tray base and the mill opening. */
  public static inline var TRAY_MACHINE_EDGE_GAP_MM:Float = 20.0;
  /** Additional space forward of the door for the handling tool and installed tray offsets. */
  public static inline var TRAY_HANDLING_RESERVE_MM:Float = 40.0;

  /**
   * The pads leave twice the collision margin clear at each edge of the stock face they press. A depth camera hangs
   * beside the grippers to read the trays.
   */
  public static function tendingTool():DualArmGripperTool return new DualArmGripperTool(GRIPPER_SIZE,
    BenchMill.STOCK_WIDTH,
    FINGER_LENGTH_MM,
    OPENING_TRAVEL_MM,
    false,
    BenchMill.STOCK_DEPTH - 4 * CollisionClearance.MARGIN * 1000,
    FINGER_WIDTH_MM,
    ADAPTER_THICKNESS_MM,
    null,
    true);

  /** Keep the sensor outside the blank edge with the global margin and its mount allowance. */
  public static function presenceHeadOffsetX():Float {
    return -(BenchMill.STOCK_WIDTH
      / 2 + DigitalSensor.BODY_WIDTH / 2 + CollisionClearance.MARGIN * 1000 + PRESENCE_HEAD_MOUNT_ALLOWANCE_MM);
  }

  /** Place the sensor beyond the gripper housing depth, toward the outside edge of its tray row. */
  public static function presenceHeadOffsetY():Float {
    var spec = tendingTool().spec;
    var gripperHalfDepth = Math.max(spec.bodyDepth, spec.fingerDepth) / 2;
    return gripperHalfDepth + DigitalSensor.BODY_DEPTH / 2 + CollisionClearance.MARGIN * 1000;
  }

  /** `slot` is in its tray frame; the sensor sits outward from either row. */
  public static function presenceHeadFrame(slot:AssemblyFrame):AssemblyFrame {
    var outwardY = slot.y < 0 ? -presenceHeadOffsetY() : presenceHeadOffsetY();
    return AssemblyFrames.compose(slot, AssemblyFrames.translation(presenceHeadOffsetX(), outwardY, 10));
  }

  /** Both grippers cover each tray stance, doorway guide, vise stance and camera view. */
  public static function expectedPoseCount(production:TendingCyclePlan):Int {
    var trayStances = 2 * production.rows * production.columns * [Contact, Approach, Clearance].length;
    var guides = TendingPoses.GUIDES.length;
    var viseStances = 2 * [Approach, Contact].length; // Load and unload, each at approach and contact.
    var cameraViews = TendingPoses.CALIBRATION_VIEWS + 2; // Calibration views plus one measurement per tray.
    return 2 * (trayStances + guides + viseStances + cameraViews);
  }

  /** Checks the stored layout against the current cell, with the acceptance numbers the study certified. */
  public static function run():Void {
    var cell = new EnclosedBenchMill();
    var production = TendingCyclePlan.bearingBlocks();
    var result = TendingReachLayout.certified(production);
    for (needed in production.transferRequests()) {
      var path = transferPositions(result, needed);
      if (path.length < 2) throw 'Tending production has no complete path to ${TendingPoses.name(needed.to)}';
    }
    if (result.cls != ARM_CLASS || result.riser != RISER_HEIGHT_MM
      || result.poses.length != expectedPoseCount(production) || result.jointMargin < 0.1
      || result.wristSine < 0.2) throw 'Tending reach changed class, riser, pose coverage or margins: '
      + '${result.cls}/${result.riser}/${result.poses.length}, joint=${result.jointMargin}, wrist=${result.wristSine}';
    var viseA = toolPose(result, At(Vise, Contact), DualArmGripperTool.TOOL_CHANNEL_A);
    var viseB = toolPose(result, At(Vise, Contact), DualArmGripperTool.TOOL_CHANNEL_B);
    var infeed = [for (tray in result.trays) if (tray.id == "infeedTray") tray][0];
    if (infeed == null || infeed.slots.length != 6
      || infeed.slots[1].frame.x - infeed.slots[0].frame.x <= BenchMill.STOCK_WIDTH || infeed.slots[3].frame.y
      - infeed.slots[0].frame.y <= BenchMill.STOCK_DEPTH) throw "Reach tray slots overlap their stock footprints";
    var toolPoseDelta = 0.0;
    for (joint in 0...viseA.length) toolPoseDelta = Math.max(toolPoseDelta, Math.abs(viseA[joint] - viseB[joint]));
    if (toolPoseDelta < 0.01) throw "The reach study did not account for the second gripper's TCP offset";
    if (Math.abs(infeed.slots[1].frame.x - infeed.slots[0].frame.x - infeed.pitchX) > 1e-6
      || Math.abs(infeed.slots[3].frame.y - infeed.slots[0].frame.y - infeed.pitchY)
      > 1e-6) throw 'Reach tray slots do not step by their pitch ${infeed.pitchX} x ${infeed.pitchY} mm';
    var baseStandOff = cell.opening.y - result.armPlacement.y;
    if (Math.abs(baseStandOff - CERTIFIED_STAND_OFF_MM)
      > 0.5) throw 'Tending reach moved the base stand-off to $baseStandOff mm from $CERTIFIED_STAND_OFF_MM mm';
    trace('Tending reach: ${result.cls}, ${result.riser} mm riser, ${result.poses.length} poses, '
      + '${baseStandOff} mm base stand-off, '
      + '${result.jointMargin * 100}% joint margin, wrist |sin(q5)| ${result.wristSine}, '
      + 'tray pitch ${infeed.pitchX} x ${infeed.pitchY} mm');
  }

  /** The arm with its pneumatic service, as the study models it. */
  public static function armAssembly(source:CobotArm):MachineAssembly {
    var reachAssembly = new MachineAssembly();
    reachAssembly.group("Robot");
    reachAssembly.include("arm", source);
    reachAssembly.addComponent("airSupply", new AirSupply(), AssemblyFrames.translation(1200, -500, 0));
    reachAssembly.connectPorts("arm-air", "airSupply", "air", "arm", "compressedAir");
    if (reachAssembly.validate().length != 0) throw "Reach arm pneumatic service does not validate";
    return reachAssembly;
  }

  /** The study's own tuning, part of the stored layout's fingerprint. */
  public static function studyConstants():String return 'jointMargin=$MIN_JOINT_MARGIN approach=$APPROACH_SEARCH_ITERATIONS tray=$TRAY_PLACEMENT_ALLOWANCE_MM '
    + 'look=$LOOK_DISTANCE_MM calibration=$CALIBRATION_DISTANCE_MM tilt=$LOOK_TILT inset=${TendingCameraView.EDGE_MARGIN_PIXELS} '
    + 'trayEdge=$TRAY_MACHINE_EDGE_GAP_MM trayFront=$TRAY_HANDLING_RESERVE_MM '
    + 'table=tslot4040-v3 base=outward0.7-forward0.65 rearBrace=true top=10 inset=100 foot=30 lower=220';

  /** Revalidate saved poses/routes, repairing routes or falling back to search; store the current fingerprint. */
  public static function store(fresh:Bool = false, search:Bool = false):Void {
    println("Reach search: fingerprinting current cell inputs");
    _ = std.io.Stdio.stdout().flush();
    var production = TendingCyclePlan.bearingBlocks();
    var inputs = new TendingReachInputs(null, true);
    var fingerprint = TendingReachLayout.fingerprint(production, inputs);
    // Saved poses and paths are proposals, never cached collision answers.
    // Every physical state is rebuilt from current geometry. Pose/layout
    // changes fall back to the coupled study; blocked routes are repaired.
    var preferred:Null<AssemblyFrame> = null, previous:Null<TendingReachResult> = null;
    if (!fresh) {
      previous = TendingReachLayout.decode(TendingReachCertificate.JSON).result;
      if (previous.cls == ARM_CLASS && previous.riser == RISER_HEIGHT_MM) preferred = previous.armPlacement;
    }
    // A rejected proposal falls back inside the prepared study, not through a second setup pass.
    var result = study(inputs.cell, production, preferred, search ? null : previous, inputs, true);
    var source = TendingReachLayout.certificateSource(result, fingerprint);
    var path = certificatePath();
    for (argument in std.process.Environment.arguments()) if (argument.startsWith("--certificate-output=")) {
      path = argument.substr("--certificate-output=".length);
      if (path.length == 0) throw "--certificate-output needs a file path";
    }
    std.fs.Files.writeText(path, source).unwrap();
    trace('Stored the tending reach layout in $path ($fingerprint)');
  }

  /** Solves the layout again and fails unless it equals the stored one: the study and its inputs agree. */
  public static function check(fresh:Bool = false, search:Bool = false):Void {
    var production = TendingCyclePlan.bearingBlocks();
    var inputs = new TendingReachInputs(null, true);
    var fingerprint = TendingReachLayout.fingerprint(production, inputs);
    var stored = TendingReachLayout.decode(TendingReachCertificate.JSON);
    if (stored.fingerprint
      != fingerprint)
      throw 'The stored tending reach layout is for other inputs; run `${TendingReachLayout.REGENERATE}`';
    var solved = TendingReachLayout.encode(study(inputs.cell,
      production,
      fresh ? null : stored.result.armPlacement,
      fresh || search ? null : stored.result,
      inputs),
      fingerprint);
    if (solved != TendingReachLayout.encode(stored.result,
      fingerprint))
      throw 'The tending reach study no longer reproduces its stored layout; run `${TendingReachLayout.REGENERATE}`';
    trace("The tending reach study reproduces its stored layout");
  }

  static function certificatePath():String {
    var root = std.fs.Files.workingDirectory().toString();
    while (!std.fs.Files.metadata(root + "/machinekit/examples/machine-tending/TendingReach.hx").isOk()) {
      var parentPath = std.fs.Path.of(root).parent();
      var parent = parentPath == null ? "" : parentPath.toString();
      if (parent == root
        || parent.length == 0) throw "Could not locate the Materia repository to store the reach layout";
      root = parent;
    }
    return root + "/machinekit/examples/machine-tending/TendingReachCertificate.hx";
  }

  public static function toolPose(result:TendingReachResult, pose:TendingPose, channel:String):Array<Float> {
    for (checked in result.poses) if (TendingPoses.same(checked.pose, pose)
      && checked.tool == channel) return checked.position;
    throw 'Tending reach has no checked pose "${TendingPoses.name(pose)}" for "$channel"';
  }

  public static function toolYaw(result:TendingReachResult, pose:TendingPose, channel:String):Float {
    for (checked in result.poses) if (TendingPoses.same(checked.pose, pose)
      && checked.tool == channel) return checked.toolYaw;
    throw 'Tending reach has no checked orientation "${TendingPoses.name(pose)}" for "$channel"';
  }

  /** The certified joint path of one production route. */
  public static function transferPositions(result:TendingReachResult,
      request:TendingTransferRequest):Array<Array<Float>> {
    for (path in result.transfers) if (TendingCyclePlan.sameRequest(path.request, request))
      return [for (position in path.positions) position.copy()];
    throw 'No certified tending ${request.role} transfer from ${TendingPoses.name(request.from)} to '
      + '${TendingPoses.name(request.to)} with ${request.tool}';
  }

  /** Project the real tool at each grasp. Only parts near the pocket hardware
   * constrain pitch; their complete projection conservatively covers the jaw sweep.
   * A radial bound permits any roll without reaching a neighbouring blank.
   */
  static function traySpacing(scene:materia.project.SceneArtifact.SceneArtifactData,
      physical:AssemblyPhysicalData,
      spec:machinekit.robotics.ParallelGripperSpec,
      grasp:AssemblyFrame,
      tools:Array<materia.project.SceneArtifact.SceneArtifactRobotTool>):{
        x:Float,
        y:Float
      } {
    var definition = scene.assemblyDefinition;
    if (definition == null) throw "Tray sizing needs the tool's assembly definition";
    var flat = AssemblyDefinitionFlattener.flatten(definition);
    var state = new AssemblyState(definition);
    var allowance = CollisionClearance.MARGIN * 1000 + TRAY_PLACEMENT_ALLOWANCE_MM;
    var hardwareTop = BenchMill.STOCK_HEIGHT + allowance;
    var radius = 0.0;
    for (tool in tools) {
      var projections = new Map<String, TrayHandlingProjection>();
      for (closed in [false, true]) {
        var travel = closed ? (spec.maximumPartWidth() - spec.expectedPartWidth) / 2 : 0.0;
        for (jaw in tools) {
          var switches = [for (sensor in flat.sensors) if (sensor.id == jaw.sensor) sensor];
          if (switches.length != 1 || switches[0].joint == null) throw "Tray sizing lost its typed jaw joint switch";
          state.setJoint(switches[0].joint, travel);
        }
        var placement = AssemblyFrames.compose(grasp,
          AssemblyFrames.inverse(state.worldConnector(tool.contact.occurrence, tool.contact.connector)));
        for (occurrence in flat.occurrences) if (tool.members.indexOf(occurrence.id) >= 0) {
          var part = [for (part in physical.parts) if (part.id == occurrence.definition) part][0];
          var hull = part.collisionHull;
          if (hull == null) throw 'Tray sizing lost the hull for ${occurrence.id}';
          var pose = AssemblyFrames.compose(placement, state.worldPose(occurrence.id));
          var minimumZ = Math.POSITIVE_INFINITY, projected = 0.0;
          for (vertex in 0...(hull.length / 3).toInt()) {
            var point = AssemblyFrames.transformPoint(pose, hull[3 * vertex], hull[3 * vertex + 1],
              hull[3 * vertex + 2]);
            minimumZ = Math.min(minimumZ, point.z);
            projected = Math.max(projected, Math.sqrt(point.x * point.x + point.y * point.y));
          }
          var previous = projections.get(occurrence.id);
          projections.set(occurrence.id, {
            radius: previous == null ? projected : Math.max(previous.radius, projected),
            minimumZ: previous == null ? minimumZ : Math.min(previous.minimumZ, minimumZ)
          });
        }
      }
      // The jaws translate affinely. Endpoint bounds enclose their whole
      // sweep, including a part that crosses the hardware-height plane.
      for (projection in projections)
        if (projection.minimumZ <= hardwareTop) radius = Math.max(radius, projection.radius);
    }
    if (!Math.isFinite(radius) || radius <= 0) throw "Tray sizing has no finite handling envelope";
    var neighbourX = BenchMill.STOCK_WIDTH / 2, neighbourY = BenchMill.STOCK_DEPTH / 2;
    return {
      x: Math.max(BenchMill.STOCK_WIDTH + PartTray.PAD_EDGE_WIDTH, radius + neighbourX + allowance),
      y: Math.max(BenchMill.STOCK_DEPTH + PartTray.PAD_EDGE_DEPTH, radius + neighbourY + allowance)
    };
  }

  /** The infeed tray carries markers 0 to 3 and the outfeed tray 4 to 7, so a camera tells them apart. */
  public static function trayFor(production:TendingCyclePlan, spacing:{x:Float, y:Float}, infeed:Bool):PartTray
    return new PartTray(production.rows,
      production.columns,
      BenchMill.STOCK_WIDTH,
      BenchMill.STOCK_DEPTH,
      spacing.x,
      spacing.y,
      infeed ? 0 : 4);

  /** The infeed blank the gripper grasps at `pose`, or null. */
  static function trayStock(pose:TendingPose):Null<String> return switch pose {
    case At(Infeed(row, column), Contact): infeedBlank(row, column);
    case _: null;
  }

  static function infeedBlank(row:Int, column:Int):String return 'infeedTray/blank-$row-$column';

  /** Main's description owns fixed geometry, articulation and pair-specific contact rules. */
  static function reachClearances(arm:Manipulator,
      data:Array<CellHullObservation>,
      reference:Array<Float>,
      contactNames:Array<String>,
      contact:Bool,
      interfaces:Array<cadbridge.AssemblySimulationBridge.AssemblyJointInterface>,
      ?payloads:Array<ReachPayload>,
      ?pressureTargets:Array<String>,
      ?contactTools:Array<String>,
      ?contactPads:Array<String>,
      ?seatMembers:Array<String>):Array<ReachClearanceCheck> {
    var snapshot = reachSnapshot(data);
    var scene = snapshot.describe(arm, reference, CollisionClearance.MARGIN);
    var description = scene.description, bodies = scene.bodies;
    if (seatMembers != null) processkit.HandlingCollisionPolicy.seatedStock(scene,
      scene.memberObjects([SEATED_STOCK]),
      scene.memberObjects(seatMembers));
    for (pair in interfaces) for (first in scene.contacts([pair.first])) for (second in scene.contacts([pair.second]))
      scene.pair(first, second, CollisionPairRule.Default, CollisionPairStatus.DeclaredContact, 0.001);
    if (contact) processkit.HandlingCollisionPolicy.workInterfaces(scene,
      scene.memberObjects(contactTools == null ? [] : contactTools),
      scene.memberObjects(contactNames),
      scene.memberObjects(contactPads == null ? [] : contactPads),
      scene.memberObjects(pressureTargets == null ? [] : pressureTargets),
      CollisionClearance.CONTACT_MARGIN);
    if (payloads != null) for (payload in payloads) {
      var members = payload.contacts.copy();
      if (payload.active && contact) for (target in contactNames) members.push(target);
      var contacts = scene.contacts(members);
      scene.payload(payload.body.id, contacts, CollisionPairRule.Touch, CollisionPairStatus.Checked, 0.0);
    }
    memory("before collision build: objects=" + scene.description.objects.length
      + " bodyRules=" + scene.description.bodyRules.length + " objectRules=" + scene.description.objectRules.length);
    var build = scene.build(new NativeCollisionWorld());
    memory("after collision build");
    var space = new ManipulatorPlannerSpace(new CollisionPlannerSpace(description, build, bodies, scene.margins()),
      arm,
      reference,
      scene.bodies.reference.q);
    return [{space: space, description: description, build: build}];
  }

  static function clearanceViolation(check:ReachClearanceCheck,
      q:Array<Float>):Null<robotkit.manipulation.ClearanceViolation> {
    var found = check.space.violation(q);
    if (found == null) return null;
    var a = check.build.objectOf(found.a), b = check.build.objectOf(found.b);
    if (a < 0 || b < 0) throw "Reach violation lost its described hull";
    return {
      a: check.description.objects[a].name,
      b: check.description.objects[b].name,
      distance: found.distance,
      required: found.required
    };
  }

  static function firstViolation(checks:Array<ReachClearanceCheck>,
      q:Array<Float>):Null<robotkit.manipulation.ClearanceViolation> {
    for (check in checks) {
      var found = clearanceViolation(check, q);
      if (found != null) return found;
    }
    return null;
  }

  static function disposeClearances(checks:Array<ReachClearanceCheck>):Void for (check in checks) check.space.dispose();

  /**
   * Reorder existing design candidates only; a previous certificate cannot add a new placement.
   * A changed tool envelope can move the design grid: optionally try its nearest candidate first.
   */
  static function prioritizePlacement(candidates:Array<ReachPlacementCandidate>,
      p:Null<AssemblyFrame>,
      d4:Float,
      baseY:Float,
      nearest:Bool = false):Bool {
    if (p == null) return false;
    for (value in [p.x, p.y, p.z, p.qx, p.qy, p.qz, p.qw]) if (!Math.isFinite(value)) return false;
    var rotation = AssemblyFrames.fromRotationMatrix(0, 0, 0, [0.0, 1, 0, -1, 0, 0, 0, 0, 1]);
    if (Math.abs(p.qx - rotation.qx) >= 1e-12 || Math.abs(p.qy - rotation.qy) >= 1e-12
      || Math.abs(p.qz - rotation.qz) >= 1e-12 || Math.abs(p.qw - rotation.qw) >= 1e-12) return false;
    var closest = -1, closestDistance = Math.POSITIVE_INFINITY;
    for (index in 0...candidates.length) {
      var c = candidates[index];
      if (nearest) {
        var dx = p.x - d4 - c.baseXOffset, dy = p.y - baseY - c.baseYOffset, dz = p.z - c.height;
        var distance = dx * dx + dy * dy + dz * dz;
        if (distance < closestDistance) {
          closest = index;
          closestDistance = distance;
        }
      }
      if (Math.abs(p.x - d4 - c.baseXOffset) > 1e-6
        || Math.abs(p.y - baseY - c.baseYOffset) > 1e-6 || Math.abs(p.z - c.height) > 1e-6) continue;
      candidates.splice(index, 1);
      candidates.insert(0, c);
      return true;
    }
    if (closest >= 0) {
      var candidate = candidates[closest];
      candidates.splice(closest, 1);
      candidates.insert(0, candidate);
      return true;
    }
    return false;
  }

  public static function revalidate(cell:EnclosedBenchMill,
      production:TendingCyclePlan,
      previous:TendingReachResult,
      ?inputs:TendingReachInputs):TendingReachResult return study(cell,
    production,
    previous.armPlacement,
    previous,
    inputs);

  public static function study(cell:EnclosedBenchMill,
      production:TendingCyclePlan,
      ?preferredPlacement:AssemblyFrame,
      ?reuse:TendingReachResult,
      ?inputs:TendingReachInputs,
      fallback:Bool = false):TendingReachResult {
    var searchStarted = std.time.Clock.unixTime();
    function progress(message:String):Void {
      println('Reach search (${Math.round(std.time.Clock.unixTime() - searchStarted)} s): $message');
      _ = std.io.Stdio.stdout().flush();
    }
    progress("building geometry and collision states");
    memory("study entry");

    // Reach uses the same physical blank hull as machining, but the tending cell starts with an
    // empty vise. Study a loaded reference machine so the stock remains geometry input only.
    if (!cell.includesWorkpiece) return study(new EnclosedBenchMill(),
      production,
      preferredPlacement,
      reuse,
      null,
      fallback);
    if (inputs == null) inputs = new TendingReachInputs(cell);
    if (inputs.cell != cell) throw "Reach inputs belong to another cell";
    var transferRequests = production.transferRequests();
    // The inventory route that brings each tool to a tray slot's approach.
    function trayEntry(pose:TendingPose, tool:String):Null<TendingTransferRequest> {
      var site = switch pose {
        case At(site, Approach) if (TendingPoses.tray(site)): site;
        case _: return null;
      };
      for (needed in transferRequests)
        if (needed.role == Inventory && needed.tool == tool
          && TendingPoses.sameOptionalSite(needed.site, site)) return needed;
      return null;
    }
    var failures:Array<String> = [];
    var firstRow = production.rowOf(production.firstSlot), firstColumn = production.columnOf(production.firstSlot);
    var firstContact = At(Infeed(firstRow, firstColumn), Contact);
    var firstBlank = "machine:" + infeedBlank(firstRow, firstColumn);
    var source = inputs.source;
    var armTool = inputs.tool;
    var gripper = armTool.spec;
    var millScene = inputs.millScene;
    var millPhysical = AssemblyPhysicalPartView.fromSceneArtifact(millScene);
    memory("mill physical hulls");
    var flat = AssemblyDefinitionFlattener.flatten(millScene.assemblyDefinition);
    var toolWidth = armTool.envelopeWidthMm;
    var toolDepth = armTool.envelopeDepthMm;
    // The TCP sits at the finger tips: the adapter, the gripper body and its fingers below the tool flange face
    // (150 mm, as the assembled tool measures).
    var toolLength = armTool.adapterThicknessMm + gripper.bodyLength + gripper.fingerLength;
    var state = cell.state();
    for (i in 0...3) state.setJoint("mill/" + cell.mill.specs[i].id, cell.loadPosition[i]);
    state.setJoint("door", cell.doorStroke);
    // Loading and unloading occur with the jaw retracted. The loaded reference
    // assembly starts clamped; using that pose makes the load clearance penetrate it.
    state.setJoint("mill/vise/jaw", 0);
    var blank = state.worldPose("mill/stock");
    // Select the real width-compatible pinch from the stock's planar faces and collision hull.
    // Approach from above so the fingers pass through the blank while the jaws close on X,
    // clear of the vise's Y-axis clamping faces. The target TCP is the underside fingertip plane.
    var stock = new RouterPlate(null,
      BenchMill.STOCK_WIDTH,
      BenchMill.STOCK_DEPTH,
      BenchMill.STOCK_HEIGHT,
      BenchMill.STOCK_MATERIAL,
      "Bearing block blank");
    var stockShape:Part = stock.geometry();
    var stockFaces = GeometricConnectors.planarFaces(GeometricConnectors.describeFaces(stockShape.shape));
    stockShape.close();
    var stockHull:Null<Array<Float>> = null;
    for (part in millPhysical.parts) if (part.id == "mill/stock") stockHull = part.collisionHull;
    if (stockHull == null) throw "Reach study needs the stock's physical collision hull";
    var grasp = Grasp.find([
      for (face in stockFaces) {
        origin: new Vec3(face.origin.x, face.origin.y, face.origin.z),
        normal: new Vec3(face.normal.x, face.normal.y, face.normal.z)
      }
    ], [
      for (i in 0...(stockHull.length / 3).toInt()) new Vec3(stockHull[3 * i],
        stockHull[3 * i + 1],
        stockHull[3 * i + 2])
    ], new Vec3(0, 0, 1),
      gripper.minimumPartWidth(),
      gripper.expectedPartWidth,
      gripper.maximumPartWidth(),
      gripper.fingerLength,
      new Vec3(1, 0, 0));
    var graspLocal:AssemblyFrame = {
      x: grasp.contact.x,
      y: grasp.contact.y,
      z: grasp.contact.z,
      qx: grasp.toolRotation.x,
      qy: grasp.toolRotation.y,
      qz: grasp.toolRotation.z,
      qw: grasp.toolRotation.w
    };
    var graspWorld = AssemblyFrames.compose(blank, graspLocal);
    var graspYaws:Array<Float> = [];
    for (yaw in [0.0, Math.PI / 2, Math.PI, 3 * Math.PI / 2]) {
      var rolled = graspFrame([graspWorld.x, graspWorld.y, graspWorld.z], graspWorld, yaw);
      var inStock = AssemblyFrames.inverse(AssemblyFrames.compose(AssemblyFrames.inverse(blank), rolled));
      var low = Math.POSITIVE_INFINITY, high = Math.NEGATIVE_INFINITY;
      for (index in 0...(stockHull.length / 3).toInt()) {
        var point = AssemblyFrames.transformPoint(inStock,
          stockHull[3 * index],
          stockHull[3 * index + 1],
          stockHull[3 * index + 2]);
        low = Math.min(low, point.x);
        high = Math.max(high, point.x);
      }
      var width = high - low;
      if (width >= gripper.minimumPartWidth() && width <= gripper.maximumPartWidth()) graspYaws.push(yaw);
    }
    if (graspYaws.length == 0) throw "Reach grasp has no roll supported by the gripper width range";
    var loadWorld = AssemblyFrames.compose(state.worldConnector("mill/vise/body", "load"), graspLocal);
    // Measure axial engagement from the hull in the grasp frame. The tool's
    // +Z points into the stock, opposite the outward approach direction.
    var graspInverse = AssemblyFrames.inverse(graspLocal);
    var minimumAxial = Math.POSITIVE_INFINITY, maximumAxial = Math.NEGATIVE_INFINITY;
    for (i in 0...(stockHull.length / 3).toInt()) {
      var point = AssemblyFrames.transformPoint(graspInverse,
        stockHull[i * 3],
        stockHull[i * 3 + 1],
        stockHull[i * 3 + 2]);
      minimumAxial = Math.min(minimumAxial, point.z);
      maximumAxial = Math.max(maximumAxial, point.z);
    }
    if (!Math.isFinite(minimumAxial + maximumAxial)) throw "Reach grasp has no carried-stock collision points";
    // Side pads constrain width but have no axial locating stop. A confirmed
    // grasp can settle anywhere along the stock's side face, so reserve its
    // full axial span when lifting the second gripper past a seated workpiece.
    var gripAxialSpan = maximumAxial - minimumAxial;
    // With no axial locator, bound the bottom at one full side-face span
    // below the TCP instead of treating tool-local Z as a world height.
    var payloadFloorOffset = -gripAxialSpan;
    // Lift the complete allowed payload envelope above tray lands and vise jaws.
    var vise = cell.mill.vise;
    if (vise == null) throw "Tending reach needs the mill's preset vise";
    var seatMembers = [for (member in vise.stockContacts()) "machine:mill/vise/" + member];
    var movingJaw = state.worldPose("mill/vise/movingJaw");
    var viseJawClearance = movingJaw.z + vise.movingJaw.height - blank.z + 2 * CollisionClearance.MARGIN * 1000;
    var approach = Math.max(PartTray.SEAT_Z + 2 * CollisionClearance.MARGIN * 1000, viseJawClearance) + gripAxialSpan;
    // The TCP is at the inserted finger tips on the blank's far face. Raise it
    // by the handling approach plus blank height and clearance so the fingers
    // clear the seated part before transit; the body extends behind the TCP.
    var trayClearanceMm = approach + gripAxialSpan + 2 * CollisionClearance.MARGIN * 1000;
    var viseNormal = AssemblyFrames.transformVector(blank,
      grasp.approachAxis.x,
      grasp.approachAxis.y,
      grasp.approachAxis.z);
    var environment:Array<ReachEnvironmentHull> = [];
    var closedDoorIds:Array<String> = [], openDoorIds:Array<String> = [];
    for (occurrence in flat.occurrences) if (occurrence.id != "mill/stock") {
      var sourceParts = [for (part in millPhysical.parts) if (part.id == occurrence.definition) part];
      if (sourceParts.length != 1 || sourceParts[0].collisionHull == null) throw "Reach environment lost its CAD part";
      environment.push(environmentPart(occurrence.id,
        sourceParts[0].collisionHull,
        state.worldPose(occurrence.id),
        millPhysical.metresPerUnit));
    }
    var doorSweeps:Array<ReachEnvironmentHull> = [];
    // Trays are used with the door closed; enclosure transit uses the open
    // leaf. Derive both poses from its joint, including every attached part.
    var openPoses = new Map<String, AssemblyFrame>();
    for (occurrence in flat.occurrences) openPoses.set(occurrence.id, state.worldPose(occurrence.id));
    state.setJoint("door", 0);
    for (occurrence in flat.occurrences) {
      var open = openPoses.get(occurrence.id), closed = state.worldPose(occurrence.id);
      if (open == null) throw "Reach door image lost an occurrence";
      if (Math.abs(open.x - closed.x) + Math.abs(open.y - closed.y) + Math.abs(open.z - closed.z) < 1e-6) continue;
      var physical = [for (part in millPhysical.parts) if (part.id == occurrence.definition) part][0];
      var hull = physical.collisionHull;
      if (hull == null) throw "Reach closed door has no collision hull";
      var closedPart = environmentPart("door-closed/" + occurrence.id, hull, closed, millPhysical.metresPerUnit);
      environment.push(closedPart);
      closedDoorIds.push("machine:" + closedPart.id);
      openDoorIds.push("machine:" + occurrence.id);
      var openHull = [for (body in environment) if (body.id == occurrence.id) body][0];
      // A prismatic door translates each convex part without rotation. Its
      // endpoint hull union is the complete sweep, not just two pose checks.
      doorSweeps.push(environmentPart("door-sweep/" + occurrence.id,
        posedVertices(openHull).concat(posedVertices(closedPart)),
        AssemblyFrames.identity(),
        1.0));
    }
    state.setJoint("door", cell.doorStroke);
    // The mill alarms when the robot enters its zone during a cycle, so closed-door
    // handling treats each zone box as an obstacle with the usual clearance.
    var robotZone = [for (index in 0...cell.robotZoneBoxes.length) {
      var box = cell.robotZoneBoxes[index];
      environmentPart("robot-zone/" + index, [for (corner in 0...8) for (axis in 0...3) switch axis {
        case 0: box.x + ((corner & 1) == 0 ? -box.halfX : box.halfX);
        case 1: box.y + ((corner & 2) == 0 ? -box.halfY : box.halfY);
        case _: box.z + ((corner & 4) == 0 ? -box.halfZ : box.halfZ);
      }], AssemblyFrames.identity(), millPhysical.metresPerUnit);
    }];
    // Build and check the real pocket geometry. The old tray envelope sat 10 mm
    // below the blank and missed the collision body the arm would actually meet.
    // Free blanks change pockets and follow the robot during a cycle; the mission
    // planner checks their live poses rather than baking one occupancy into this study.
    var reachAssembly = inputs.assembly;
    var armScene = inputs.armScene;
    var armPhysical = AssemblyPhysicalPartView.fromSceneArtifact(armScene);
    memory("arm physical hulls");
    var tools = machinekit.robot.RobotScene.robotTools(source.tool, "arm/tool");
    var toolMembers = tools[0].members;
    var spacing = traySpacing(armScene, armPhysical, gripper, graspLocal, tools);
    memory("tray spacing");
    var trayAssembly = trayFor(production, spacing, true);
    // The two tray banks are fixed to the tending cell, independent of tool or
    // arm selection. Their positions are derived from the cell opening and the
    // real blank-seat height. These same layouts become assembled cell parts.
    var trayWidth = trayAssembly.footprintWidth, trayDepth = trayAssembly.footprintDepth;
    var tableWidth = trayWidth + 40;
    var tableDepth = trayDepth + 40;
    var edgeGap = TRAY_MACHINE_EDGE_GAP_MM;
    for (argument in std.process.Environment.arguments()) if (argument.startsWith("--tray-gap-mm=")) {
      if (std.process.Environment.arguments().indexOf("--diagnose") < 0)
        throw "--tray-gap-mm is only available for a read-only --diagnose run";
      edgeGap = Float.parse(argument.substr("--tray-gap-mm=".length).trim()).unwrapOr(Float.NaN);
      if (!Math.isFinite(edgeGap) || edgeGap < 0) throw "--tray-gap-mm needs a finite non-negative distance";
    }
    var trayOffset = cell.openingWidth / 2 + trayWidth / 2 + edgeGap;
    var trayX = cell.opening.x;
    var fixtureStart = environment.length;
    // Tray seats support the blank's bottom datum at the same height as the vise parallels.
    var traySeatZ = blank.z;
    var trayLayouts:Array<TendingTrayLayout> = [];
    for (side in [-1, 1]) {
      var centre = trayX + side * trayOffset;
      var id = side < 0 ? "infeedTray" : "outfeedTray";
      var sideTray = trayFor(production, spacing, side < 0);
      var frame = AssemblyFrames.translation(centre, 0, traySeatZ - sideTray.seat(0, 0).z);
      var slots:Array<TendingTraySlot> = [
        for (slot in trayAssembly.seatFrames()) {
          name: 'slot-${slot.row}-${slot.column}',
          row: slot.row,
          column: slot.column,
          frame: AssemblyFrames.compose(frame, slot.frame)
        }
      ];
      trayLayouts.push({
        id: id,
        frame: frame,
        slots: slots,
        pitchX: trayAssembly.pitchX,
        pitchY: trayAssembly.pitchY,
        width: trayAssembly.width,
        depth: trayAssembly.depth
      });
      for (piece in sideTray.collisionPieces()) {
        var pieceFrame = AssemblyFrames.compose(frame, piece.frame);
        environment.push(environmentPart('$id/${piece.id}', piece.vertices, pieceFrame, millPhysical.metresPerUnit));
      }
    }
    var tableTop = traySeatZ - PartTray.SEAT_Z - PartTray.BASE_THICKNESS;
    var tableOffset = trayOffset;
    var tableFrame = AssemblyFrames.translation(cell.opening.x, 0, 0);
    var table = new TendingCellTable(tableWidth, tableDepth, tableTop, tableOffset);
    for (piece in table.collisionPieces()) {
      var pieceFrame = AssemblyFrames.compose(tableFrame, piece.frame);
      environment.push(environmentPart('cellTable/${piece.id}',
        piece.vertices, pieceFrame, millPhysical.metresPerUnit));
    }
    // Check the complete initial loose-stock layout when choosing a station roll.
    // Later moving and outfeed blanks are checked at their live poses by each mission plan.
    for (tray in trayLayouts) if (tray.id == "infeedTray") for (slot in tray.slots) {
      environment.push(environmentPart('${tray.id}/blank-${slot.row}-${slot.column}',
        stockHull,
        slot.frame,
        millPhysical.metresPerUnit,
        true));
    }
    var fixtureBack = Math.NEGATIVE_INFINITY, fixtureLow = Math.POSITIVE_INFINITY, fixtureHigh = Math.NEGATIVE_INFINITY;
    for (index in fixtureStart...environment.length) {
      var vertices = posedVertices(environment[index]);
      for (point in 0...(vertices.length / 3).toInt()) {
        fixtureBack = Math.max(fixtureBack, vertices[3 * point + 1]);
        fixtureLow = Math.min(fixtureLow, vertices[3 * point + 2]);
        fixtureHigh = Math.max(fixtureHigh, vertices[3 * point + 2]);
      }
    }
    var doorFront = Math.POSITIVE_INFINITY;
    for (body in doorSweeps) {
      var low = Math.POSITIVE_INFINITY, high = Math.NEGATIVE_INFINITY, front = Math.POSITIVE_INFINITY;
      var vertices = posedVertices(body);
      for (point in 0...(vertices.length / 3).toInt()) {
        front = Math.min(front, vertices[3 * point + 1]);
        low = Math.min(low, vertices[3 * point + 2]);
        high = Math.max(high, vertices[3 * point + 2]);
      }
      if (low <= fixtureHigh + CollisionClearance.MARGIN
        && high >= fixtureLow - CollisionClearance.MARGIN) doorFront = Math.min(doorFront, front);
    }
    if (!Math.isFinite(doorFront + fixtureBack + fixtureLow
      + fixtureHigh)) throw "Tray placement needs finite fixture and overlapping door sweep bounds";
    var frontReserve = TRAY_HANDLING_RESERVE_MM;
    for (argument in std.process.Environment.arguments()) if (argument.startsWith("--tray-front-reserve-mm=")) {
      if (std.process.Environment.arguments().indexOf("--diagnose") < 0)
        throw "--tray-front-reserve-mm is only available for a read-only --diagnose run";
      frontReserve = Float.parse(argument.substr("--tray-front-reserve-mm=".length).trim()).unwrapOr(Float.NaN);
      if (!Math.isFinite(frontReserve) || frontReserve < 0)
        throw "--tray-front-reserve-mm needs a finite non-negative distance";
    }
    var trayY = (doorFront - fixtureBack - CollisionClearance.MARGIN) * 1000 - TRAY_PLACEMENT_ALLOWANCE_MM
      - frontReserve;
    for (index in fixtureStart...environment.length) {
      var part = environment[index];
      part.frame = AssemblyFrames.translated(part.frame, 0, trayY / 1000 / part.scale, 0);
    }
    for (tray in trayLayouts) {
      tray.frame = AssemblyFrames.translated(tray.frame, 0, trayY, 0);
      for (slot in tray.slots) slot.frame = AssemblyFrames.translated(slot.frame, 0, trayY, 0);
    }
    tableFrame = AssemblyFrames.withTranslation(tableFrame, tableFrame.x, trayY, tableFrame.z);
    checkFixtureDoorSweep(doorSweeps, environment.slice(fixtureStart));
    memory("fixture hulls and door sweep");
    // `study` certifies the design inputs' actual gripper and every assembled cell pose;
    // the search below only places the base on the riser.
    var cls = ARM_CLASS;
    var reportedBaseX = new Map<String, Bool>();
    var parkPose = source.ready();
    // The base joint turns the folded ready posture out of the enclosure. Keeping
    // this cell-specific park explicit avoids occupying the spindle's travel lane.
    parkPose[0] = Math.PI;
    if (graspWorld.x - toolWidth / 2 < cell.opening.x - cell.openingWidth / 2 || graspWorld.x + toolWidth / 2
      > cell.opening.x + cell.openingWidth / 2) throw "Reference gripper does not fit the actual doorway";
    var scene = armScene;
    var converted = AssemblySimulationBridge.toRobotModel(scene.assemblyDefinition, armPhysical);
    memory("robot conversion");
    var toolOccurrence = "arm/" + DualArmGripperTool.GRIPPER_A_BODY;
    var baseCarrier = converted.partLinks.get("arm/baseFlange");
    var carrier = converted.partLinks.get(toolOccurrence);
    if (baseCarrier == null || carrier == null) throw "Reach arm has no base or tool link";
    var toolDefinition:Null<String> = null, tcpConnector:Null<AssemblyFrame> = null;
    var toolAssembly = AssemblyDefinitionFlattener.flatten(scene.assemblyDefinition);
    var loadedHulls = sweepGripperClosure(converted, scene, gripper, tools);
    for (occurrence in toolAssembly.occurrences) if (occurrence.id == toolOccurrence)
      toolDefinition = occurrence.definition;
    for (component in toolAssembly.definitions) if (component.id == toolDefinition)
      for (connector in component.connectors) if (connector.name == "tcp") tcpConnector = connector.frame;
    if (tcpConnector == null) throw "Physical reach tool has no TCP connector";
    var frame = converted.model.addFrame(new Frame("reach-tcp", converted.model.links[carrier.link]));
    var tcpLocal:AssemblyFrame = {
      x: tcpConnector.x * scene.metresPerUnit,
      y: tcpConnector.y * scene.metresPerUnit,
      z: tcpConnector.z * scene.metresPerUnit,
      qx: tcpConnector.qx,
      qy: tcpConnector.qy,
      qz: tcpConnector.qz,
      qw: tcpConnector.qw
    };
    var tcp = AssemblyFrames.compose(carrier.offset, tcpLocal);
    frame.position = [tcp.x, tcp.y, tcp.z];
    frame.rotation = [tcp.qx, tcp.qy, tcp.qz, tcp.qw];
    var exchangePayloads:Array<ReachPayload> = [];
    for (body in [DualArmGripperTool.GRIPPER_A_BODY, DualArmGripperTool.GRIPPER_B_BODY]) {
      var occurrence = "arm/" + body;
      var holder = converted.partLinks.get(occurrence);
      if (holder == null) throw "Exchange envelope lost its physical gripper carrier";
      var payloadFrame = AssemblyFrames.compose(holder.offset, tcpLocal);
      var vertices:Array<Float> = [];
      for (vertex in 0...(stockHull.length / 3).toInt()) {
        var local = AssemblyFrames.transformPoint(graspInverse,
          stockHull[3 * vertex],
          stockHull[3 * vertex + 1],
          stockHull[3 * vertex + 2]);
        var point = AssemblyFrames.transformPoint(payloadFrame, local.x / 1000, local.y / 1000, local.z / 1000);
        vertices.push(point.x);
        vertices.push(point.y);
        vertices.push(point.z);
      }
      var records = [for (tool in tools) if (tool.contact.occurrence == occurrence) tool];
      if (records.length != 1 || records[0].gripper == null) throw "Reach payload needs typed gripper contacts";
      var contacts = records[0].gripper.padMembers;
      exchangePayloads.push({
        body: CellCollisionSnapshot.observation("payload:" + occurrence,
          Held("reach-arm", converted.model.links[holder.link].id),
          vertices),
        holder: occurrence,
        contacts: contacts,
        active: false
      });
    }
    var rootLink = converted.model.links[baseCarrier.link].id;
    var arm = new Manipulator(converted.model, rootLink, frame.id);
    var policy = JointMotionPolicy.mission(), motionJoints = arm.jointIndices();
    var timing = new JointPathTiming([
      for (index in 0...motionJoints.length) policy.rates(arm.robot.joints[motionJoints[index]].type,
        arm.group.limitsOf(index))
    ]);
    var clearance = reachClearances(arm,
      mechanismObservations(converted, toolMembers),
      source.ready(),
      [],
      false,
      converted.jointInterfaces)[0];
    memory("self collision world");
    var toolStandOff = toolLength + source.baseFlange.flangeDiameter + toolDepth + BASE_TOOL_CLEARANCE_MM;
    // The static tool envelope includes its assumed hose clearance. Keep the
    // runtime's full obstacle margin beyond that envelope at the door plane.
    var doorStandOff = toolDepth + CollisionClearance.MARGIN * 1000;
    var classBaseY = cell.opening.y - toolStandOff;
    // Keep the exterior holding pose at the checked lift height. The doorway
    // pass uses the lowest pose allowed by the upper wrist-package clearance;
    // stock and tool below the TCP are checked from their physical hulls.
    // Along the tool axis above the TCP: the tool, d6 from the flange face (it includes the flange) to the
    // last joint, and that joint's module.
    var wristPackage = toolLength + source.reference.d[5] + source.modules[5].length;
    var portalTopZ = cell.opening.z + cell.openingHeight - wristPackage - CollisionClearance.MARGIN * 1000;
    var stagingZ = Math.min(graspWorld.z + approach, portalTopZ);
    var payloadFloorZ = graspWorld.z + payloadFloorOffset;
    var floorClearance = CollisionClearance.MARGIN * 1000;
    var portalFloorZ = cell.opening.z + floorClearance - payloadFloorOffset;
    if (portalFloorZ >= portalTopZ) throw 'The carried stock and wrist package do not fit the doorway height '
      + '(lower=$portalFloorZ, upper=$portalTopZ)';
    // Balance the physical stock clearance below the TCP and wrist-package
    // clearance above it. This gives the articulated links room at both the
    // sill and header while the arm crosses the opening plane.
    var doorwayZ = Math.min(stagingZ, (portalFloorZ + portalTopZ) / 2);
    if (stagingZ + payloadFloorOffset < cell.opening.z + floorClearance
      || doorwayZ + payloadFloorOffset < cell.opening.z + floorClearance)
      throw 'The wrist, gripper and carried blank do not fit through the doorway '
        + '(opening=${cell.opening.z}, stockBottom=$payloadFloorZ, staging=$stagingZ, '
        + 'portal=$doorwayZ, floorClearance=$floorClearance, portalTop=$portalTopZ)';
    var firstTrayTargets:Array<{pose:TendingPose, point:Array<Float>}> = [];
    var remainingTrayTargets:Array<{pose:TendingPose, point:Array<Float>}> = [];
    // Cross at the door centre, then move sideways to the off-centre vise inside.
    var portalX = cell.opening.x;
    var insideDoor = [portalX, cell.opening.y + doorStandOff, doorwayZ];
    var viseApproach = [
      graspWorld.x + viseNormal.x * approach,
      graspWorld.y + viseNormal.y * approach,
      graspWorld.z + viseNormal.z * approach
    ];
    var loadApproach = [
      loadWorld.x + viseNormal.x * approach,
      loadWorld.y + viseNormal.y * approach,
      loadWorld.z + viseNormal.z * approach
    ];
    var viseTransitZ = Math.max(insideDoor[2], Math.max(viseApproach[2], loadApproach[2]));
    if (viseTransitZ > portalTopZ)
      throw 'The vise transfer plane at $viseTransitZ mm does not fit under the enclosure header, which leaves $portalTopZ mm '
        + 'for the TCP below a $wristPackage mm wrist package';
    function doorToVise(t:Float):Array<Float> return [
      insideDoor[0] + (viseApproach[0] - insideDoor[0]) * t,
      insideDoor[1] + (viseApproach[1] - insideDoor[1]) * t,
      viseTransitZ
    ];
    var viseTransfer = doorToVise(0.5);
    var viseTransferInner = doorToVise(0.75);
    for (tray in trayLayouts) for (slot in tray.slots) {
      var site = tray.id == "infeedTray" ? Infeed(slot.row, slot.column) : Outfeed(slot.row, slot.column);
      var graspedSlot = AssemblyFrames.compose(slot.frame, graspLocal);
      var normal = AssemblyFrames.transformVector(slot.frame,
        grasp.approachAxis.x,
        grasp.approachAxis.y,
        grasp.approachAxis.z);
      var targets = TendingPoses.same(At(site, Contact), firstContact) ? firstTrayTargets : remainingTrayTargets;
      targets.push({
        pose: At(site, Clearance),
        point: [
          graspedSlot.x + normal.x * trayClearanceMm,
          graspedSlot.y + normal.y * trayClearanceMm,
          graspedSlot.z + normal.z * trayClearanceMm
        ]
      });
      targets.push({
        pose: At(site, Approach),
        point: [
          graspedSlot.x + normal.x * approach,
          graspedSlot.y + normal.y * approach,
          graspedSlot.z + normal.z * approach
        ]
      });
      targets.push({pose: At(site, Contact), point: [graspedSlot.x, graspedSlot.y, graspedSlot.z]});
    }
    // The shared door and vise solutions follow the first real mission route
    // so IK chooses their branch from the infeed grasp, not from the vise.
    var baseTargets = firstTrayTargets.concat([
      {pose: Guide(OutsideStaging), point: [portalX, cell.opening.y - toolStandOff, stagingZ]},
      {pose: Guide(OutsideDoor), point: [portalX, cell.opening.y - doorStandOff, doorwayZ]},
      {pose: Guide(DoorwayCenter), point: [portalX, cell.opening.y, doorwayZ]},
      {pose: Guide(DoorwayInner), point: [portalX, cell.opening.y + doorStandOff / 4, doorwayZ]},
      {pose: Guide(InsideDoorway), point: [portalX, cell.opening.y + doorStandOff / 2, doorwayZ]},
      {pose: Guide(InsideDoor), point: insideDoor},
      {pose: Guide(ViseTransfer), point: viseTransfer},
      {pose: Guide(ViseTransferInner), point: viseTransferInner},
      {pose: At(ViseLoad, Approach), point: loadApproach},
      {pose: At(ViseLoad, Contact), point: [loadWorld.x, loadWorld.y, loadWorld.z]},
      {pose: At(Vise, Approach), point: viseApproach},
      {pose: At(Vise, Contact), point: [graspWorld.x, graspWorld.y, graspWorld.z]}
    ]).concat(remainingTrayTargets);
    // Exact contact interfaces need IK accuracy below their numerical tolerance.
    var options = new IkOptions(1e-10, 1e-10, 250, 0.001).reaching();
    var verificationOptions = new IkOptions(1e-10, 1e-10, 1, 0.001).reaching();
    var mountedTools = new AssemblyState(reachAssembly.definition());
    var tcpA = mountedTools.worldConnector("arm/tool/gripperA/body", "tcp");
    var tcpB = mountedTools.worldConnector("arm/tool/gripperB/body", "tcp");
    var bInAFrame = AssemblyFrames.compose(AssemblyFrames.inverse(tcpA), tcpB);
    var bInA = transform(bInAFrame);
    var requests:Array<TendingReachRequest> = [];
    for (tool in [DualArmGripperTool.TOOL_CHANNEL_A, DualArmGripperTool.TOOL_CHANNEL_B]) {
      var offset = tool == DualArmGripperTool.TOOL_CHANNEL_A ? Transform3.identity() : bInA;
      for (entry in baseTargets) requests.push({
        pose: entry.pose,
        tool: tool,
        point: entry.point,
        toolOffset: offset
      });
    }
    // The wrist camera looks along the tools' approach axis from beside them. A look aims the camera's optical
    // centre at a tray's slot plane from LOOK_DISTANCE_MM, whichever gripper works there next. Tilted calibration
    // views stand farther back to retain the labels while turning about two axes.
    var optical = mountedTools.worldConnector("arm/tool/camera", "optical");
    var cameraInA = AssemblyFrames.compose(AssemblyFrames.inverse(tcpA), optical);
    var view = new Quat(cameraInA.qx, cameraInA.qy, cameraInA.qz, cameraInA.qw).rotate(new Vec3(1, 0, 0));
    if (view.z < 0.999) throw "The wrist camera must look along the tools' approach axis";
    var cameraOffset = Transform3.fromTranslation(cameraInA.x / 1000, cameraInA.y / 1000, cameraInA.z / 1000);
    for (tray in trayLayouts) {
      var lookTray = tray.id == "infeedTray" ? InfeedTray : OutfeedTray;
      var centre = [tray.frame.x, tray.frame.y, tray.frame.z + PartTray.SEAT_Z];
      var corners = [for (point in trayAssembly.markerLabelCorners()) {
        var world = AssemblyFrames.transformPoint(tray.frame, point[0], point[1], point[2]);
        new Vec3(world.x / 1000, world.y / 1000, world.z / 1000);
      }];
      var views = lookTray == InfeedTray ? TendingPoses.CALIBRATION_VIEWS + 1 : 1;
      for (index in 0...views) {
        var tilt = lookTilt(index);
        for (tool in [DualArmGripperTool.TOOL_CHANNEL_A, DualArmGripperTool.TOOL_CHANNEL_B])
          requests.push({
            pose: Look(lookTray, index),
            tool: tool,
            point: centre,
            toolOffset: cameraOffset,
            aim: {
              centre: centre,
              distance: index == 0 ? LOOK_DISTANCE_MM : CALIBRATION_DISTANCE_MM,
              tilt: tilt,
              corners: corners
            }
          });
      }
    }
    var cameraModel = machinekit.vision.DepthCamera.model();
    var opticalRotation = new Quat(cameraInA.qx, cameraInA.qy, cameraInA.qz, cameraInA.qw);
    function viewFits(request:TendingReachRequest, yaw:Float):Bool {
      var aim = request.aim;
      if (aim == null) return true;
      var desired = transform(requestFrame(request, graspWorld, yaw));
      var camera = Transform3.from(desired.translation(), desired.rotation().multiply(opticalRotation));
      return TendingCameraView.contains(cameraModel, camera, aim.corners);
    }
    // Both tools' staging choices must be final before a tray branch is
    // selected from the posture that actually precedes it in production.
    function trayStance(pose:TendingPose, approach:Bool):Bool return switch pose {
      case At(site, stance) if (TendingPoses.tray(site)): (stance == Approach) == approach;
      case _: false;
    };
    function independentApproach(index:Int):Bool
      return trayStance(requests[index].pose, true) && trayEntry(requests[index].pose, requests[index].tool) == null;
    // Camera views and unused pockets have no exchange dependencies. Reject blocked endpoints before route ranking.
    var selectionOrder = [for (index in 0...requests.length) if (requests[index].aim != null) index]
      .concat([for (index in 0...requests.length) if (independentApproach(index)) index])
      .concat([
        for (index in 0...requests.length)
          if (requests[index].aim == null && TendingPoses.traySite(requests[index].pose) == null) index
      ])
      .concat([
        for (index in 0...requests.length)
          if (trayStance(requests[index].pose, true) && !independentApproach(index)) index
      ])
      .concat([for (index in 0...requests.length) if (trayStance(requests[index].pose, false)) index]);
    // This is the pedestal location saved in the assembled cell.
    // A contact and its straight insertion must fit at one tool roll. Search
    // mounting offsets from the actual dual-tool envelope when the nominal
    // base position leaves the wrist against the retracted head.
    var lateralOffsets = [
      0.0,
      -toolWidth / 2,
      toolWidth / 2,
      -toolWidth,
      toolWidth,
      -toolWidth / 4,
      toolWidth / 4,
      -3 * toolWidth / 4,
      3 * toolWidth / 4
    ];
    // MotionKit certifies each generated polynomial separately when it admits the mission route.
    var height = RISER_HEIGHT_MM;
    var candidates:Array<ReachPlacementCandidate> = [];
    for (baseXOffset in lateralOffsets) for (baseYOffset in [
      0.0,
      -toolDepth / 2,
      toolDepth / 2,
      -toolDepth,
      -2 * toolDepth
    ]) candidates.push({
      height: height,
      baseXOffset: baseXOffset,
      baseYOffset: baseYOffset
    });
    if (prioritizePlacement(candidates, preferredPlacement, source.reference.d[3], classBaseY, true))
      progress("trying the design candidate nearest the previous placement first; recertifying all poses and paths");
    var placementLimit = candidates.length;
    for (argument in std.process.Environment.arguments()) if (argument.startsWith("--max-placements=")) {
      var limit = (switch Int.parse(argument.substr("--max-placements=".length).trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
      if (limit == null || limit < 1) throw "--max-placements needs a positive count";
      placementLimit = Math.min(placementLimit, limit).toInt();
    }
    var searchCandidates = candidates.slice(0, placementLimit);
    for (argument in std.process.Environment.arguments()) if (argument.startsWith("--placement-index=")) {
      var index = (switch Int.parse(argument.substr("--placement-index=".length).trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
      if (index == null || index < 1 || index > candidates.length)
        throw "--placement-index is outside the design grid";
      searchCandidates = [candidates[index - 1]];
    }
    placementLimit = searchCandidates.length;
    var candidateIndex = 0;
    while (candidateIndex < searchCandidates.length) {
      var candidate = searchCandidates[candidateIndex++];
      progress("placement " + (candidates.indexOf(candidate) + 1) + "/" + candidates.length);
      var baseXOffset = candidate.baseXOffset, baseYOffset = candidate.baseYOffset;
      var armPlacement = AssemblyFrames.compose(AssemblyFrames.translation(source.reference.d[3] + baseXOffset,
        classBaseY + baseYOffset, height),
        AssemblyFrames.fromRotationMatrix(0, 0, 0, [0.0, 1, 0, -1, 0, 0, 0, 0, 1]));
      var baseFlange = mountedBaseFlange(source, armPlacement);
      memory("candidate ready");
      if (reuse != null) {
        var layout:TendingReachResult = {
          cls: ARM_CLASS,
          riser: height,
          armPlacement: armPlacement,
          armBaseFlange: baseFlange,
          jointMargin: 0,
          wristSine: 0,
          parkPose: parkPose,
          trayClearanceMm: trayClearanceMm,
          grasp: graspLocal,
          poses: [],
          transfers: [],
          trays: trayLayouts,
          handlingApproachMm: approach,
          tableFrame: tableFrame,
          tableOffset: tableOffset,
          tableWidth: tableWidth,
          tableDepth: tableDepth,
          tableTop: tableTop
        };
        if (TendingReachReuse.layoutKey(reuse) != TendingReachReuse.layoutKey(layout)
          || reuse.poses.length != requests.length) {
          if (!fallback) {
            clearance.space.dispose();
            throw new ReachReuseFailure("layout, fixtures or request coverage changed");
          }
          progress("saved layout changed; searching with the prepared geometry and collision world");
          reuse = null;
        }
        if (reuse != null) progress("revalidating saved poses and routes against current geometry");
      }
      if (std.process.Environment.arguments().indexOf("--profile-setup") >= 0) {
        clearance.space.dispose();
        throw new ReachProfileComplete();
      }

      // AssemblySimulationBridge's root link is the arm assembly origin;
      // the base-flange part is offset within it and is checked separately.
      var inverse = transform(armPlacement).inverse();
      var solved:Array<Array<Float>> = [],
        targets:Array<AssemblyFrame> = [],
        yawsSolved:Array<Float> = [],
        seed = source.ready();
      var margin = 1.0, wrist = 1.0, valid = true;
      var failedAt:Null<String> = null, failedReason:Null<String> = null;
      var poseResults:Array<TendingReachPose> = [];
      for (pointIndex in 0...requests.length) {
        var request = requests[pointIndex];
        var rolls = request.aim == null ? graspYaws : [0.0, Math.PI / 2, Math.PI, 3 * Math.PI / 2];
        if (reuse != null) {
          var found = TendingReachReuse.findPose(reuse, request.pose, request.tool);
          var saved:TendingReachPose = cast found;
          var problem:Null<String> = found == null ? "missing or duplicate pose" : null;
          if (problem == null) {
            if (!TendingReachReuse.validPosition(saved.position, arm.dofCount()) || !withinMargins(arm, saved.position)
              || !Math.isFinite(saved.toolYaw)
              || rolls.indexOf(saved.toolYaw) < 0) problem = "joint, wrist or roll constraint changed";
            else if (!viewFits(request, saved.toolYaw)) problem = "camera view clips its marker labels";
            else {
              var desired = TendingPoses.same(request.pose, Guide(OutsideStaging))
                ? saved.target : requestFrame(request, graspWorld, saved.toolYaw);
              var target = inverse.compose(transform(desired).compose(request.toolOffset.inverse()));
              var verified = arm.solve(target, saved.position, verificationOptions);
              if (!TendingReachReuse.sameFrame(saved.target, desired)) problem = "target frame changed";
              else if (!verified.converged || verified.iterations != 0)
                problem = 'forward kinematics changed: ${verified.positionError} m / ${verified.orientationError} rad';
              else if (clearanceViolation(clearance, saved.position) != null)
                problem = "saved pose has self interference";
            }
          }
          if (problem != null) {
            valid = false;
            failedAt = TendingPoses.name(request.pose);
            failedReason = problem;
            break;
          }
          solved.push(saved.position.copy());
          targets.push(TendingReachReuse.copyFrame(saved.target));
          yawsSolved.push(saved.toolYaw);
          continue;
        }

        var selected:Null<Array<Float>> = null, selectedTarget:Null<AssemblyFrame> = null;
        var selectedYaw = 0.0;
        var selectionFailure = "no tool roll candidate";
        var yaws = [for (yaw in rolls) if (viewFits(request, yaw)) yaw];
        if (yaws.length == 0) selectionFailure = "camera view clips its marker labels";
        for (yaw in yaws) {
          var pose = requestFrame(request, graspWorld, yaw);
          var desiredTool = transform(pose);
          var target = inverse.compose(desiredTool.compose(request.toolOffset.inverse()));
          var solution = arm.solve(target, seed, options);
          preferNearbyTurns(arm, solution.q, seed);
          if (!solution.converged) {
            selectionFailure = 'IK residual ${solution.positionError}/${solution.orientationError}';
            continue;
          }
          if (!withinMargins(arm, solution.q)) {
            selectionFailure =
              'joint margin ${jointMargin(arm, solution.q)}, wrist ${Math.abs(Math.sin(solution.q[4]))}';
            continue;
          }
          var selfHit = clearanceViolation(clearance, solution.q);
          if (selfHit != null) {
            selectionFailure = 'self ${selfHit.a}/${selfHit.b} ${selfHit.distance} < ${selfHit.required}';
            continue;
          }
          selected = solution.q;
          selectedTarget = pose;
          selectedYaw = yaw;
          break;
        }
        // Numeric IK can converge on a self-colliding branch even when another
        // shoulder/elbow/wrist branch reaches the same frame. Search those branches
        // before rejecting the machine layout.
        if (selected == null || selectedTarget == null) for (yaw in yaws) {
          var pose = requestFrame(request, graspWorld, yaw);
          var desiredTool = transform(pose);
          var target = inverse.compose(desiredTool.compose(request.toolOffset.inverse()));
          for (pan in [-Math.PI / 2, 0.0, Math.PI / 2, Math.PI]) {
            if (selected != null) break;
            for (elbow in [-Math.PI / 2, Math.PI / 2]) {
              if (selected != null) break;
              for (wristSeed in [-Math.PI / 2, Math.PI / 2]) {
                var attempt = arm.solve(target, [pan, -Math.PI / 2, elbow, -elbow, wristSeed, 0.0], options);
                preferNearbyTurns(arm, attempt.q, seed);
                if (attempt.converged && withinMargins(arm, attempt.q)
                  && clearanceViolation(clearance, attempt.q) == null) {
                  selected = attempt.q;
                  selectedTarget = pose;
                  selectedYaw = yaw;
                  break;
                }
              }
            }
          }
        }
        if (selected == null || selectedTarget == null) {
          valid = false;
          failedAt = TendingPoses.name(request.pose) + "@" + request.tool;
          failedReason = selectionFailure;
          break;
        }
        solved.push(selected);
        targets.push(selectedTarget);
        yawsSolved.push(selectedYaw);
        seed = selected.copy();
      }
      if (valid) {
        var bodies = mechanismObservations(converted, toolMembers);
        for (body in environmentBodies(environment, inverse, rootLink)) bodies.push(body);
        var sweptDoorBodies = environmentBodies(doorSweeps, inverse, rootLink);
        var robotZoneBodies = environmentBodies(robotZone, inverse, rootLink);
        // After loading, the new blank stays at the parallels while the
        // inactive tool carries the finish. A moving payload cannot stand in
        // for that independent seated obstacle during the retreat.
        var seatedBody = CellCollisionSnapshot.observation(SEATED_STOCK,
          Loose,
          [for (value in stockHull) value * millPhysical.metresPerUnit],
          inverse.compose(metricPose(blank, millPhysical.metresPerUnit)));
        var clampedBodies:Array<CellHullObservation> = [];
        var clampedParts = new Map<String, Bool>();
        var openVise = new Map<String, AssemblyFrame>();
        for (occurrence in flat.occurrences) openVise.set(occurrence.id, state.worldPose(occurrence.id));
        state.setJoint("mill/vise/jaw", vise.grippedPosition);
        for (occurrence in flat.occurrences) {
          var open = openVise.get(occurrence.id), closed = state.worldPose(occurrence.id);
          if (open == null) throw "Clamped vise lost its open geometry";
          if (Math.abs(open.x - closed.x) + Math.abs(open.y - closed.y) + Math.abs(open.z - closed.z) < 1e-6) continue;
          var physical = [for (part in millPhysical.parts) if (part.id == occurrence.definition) part][0];
          var hull = physical.collisionHull;
          if (hull == null) throw "Clamped vise lost its CAD hull";
          var vertices = [for (value in hull) value * millPhysical.metresPerUnit];
          clampedParts.set("machine:" + occurrence.id, true);
          clampedBodies.push(CellCollisionSnapshot.observation("machine:vise-clamped/" + occurrence.id,
            Fixture,
            vertices,
            inverse.compose(metricPose(closed, millPhysical.metresPerUnit)),
            false,
            "machine:" + occurrence.id));
        }
        state.setJoint("mill/vise/jaw", 0);
        // Only the active tool-to-vise or selected-slot-blank pairs get the
        // reduced work-contact margin at their grasp pose. Every other cell
        // body, including the idle gripper and neighbouring blanks, keeps 5 mm.
        var viseMembers = [for (member in vise.components()) "machine:mill/vise/" + member.id];
        var viseContactBodies = [
          for (body in environment) if (viseMembers.indexOf("machine:" + body.id) >= 0) "machine:" + body.id
        ];
        var full = reachClearances(arm,
          bodies,
          parkPose,
          [],
          false,
          converted.jointInterfaces,
          null,
          null,
          null,
          null,
          seatMembers)[0];
        var readyHit = clearanceViolation(full, parkPose);
        full.space.dispose();
        if (readyHit != null) {
          failedAt = "ready";
          failedReason = 'clearance ${readyHit.a}/${readyHit.b} (${readyHit.distance} m)';
          valid = false;
        }
        var transitSpaces = new Map<String, ReachCachedSpace>();
        var closedTransitSpaces = new Map<String, ReachCachedSpace>();
        var exchangeSpaces = new Map<String, ReachCachedSpace>();
        var viseSpaces = new Map<String, ReachPlannerStates>();
        var startupSpace:Null<ReachCachedSpace> = null;
        var exteriorAnchors = new Map<String, Array<Float>>();
        var certifiedEntries = new Map<String, TendingReachTransfer>();
        var retainedPoses = new Map<Int, Bool>();
        var resolvedPoses = new Map<Int, Bool>();
        var closedDoorParts = new Map<String, Bool>();
        for (id in openDoorIds) closedDoorParts.set(id, true);
        for (tool in [DualArmGripperTool.TOOL_CHANNEL_A, DualArmGripperTool.TOOL_CHANNEL_B]) {
          var transitBodies:Array<CellHullObservation> = [];
          for (index in 0...bodies.length) {
            var body = bodies[index];
            if (body.id == firstBlank || closedDoorIds.indexOf(body.id) >= 0) continue;
            var vertices = index < loadedHulls.length ? loadedHulls[index].shape.convexVertices() : body.vertices;
            transitBodies.push(CellCollisionSnapshot.observation(body.id,
              body.owner,
              vertices,
              body.pose,
              body.tool,
              body.member));
          }
          for (payload in exchangePayloads) transitBodies.push(payload.body);
          transitBodies.push(seatedBody);
          for (body in clampedBodies) transitBodies.push(body);
          // A payload is not structural. Use its actual grasp posture so the
          // articulation's reference-overlap rules cannot hide a folded-arm contact.
          var graspIndex = -1;
          for (index in 0...requests.length)
            if (requests[index].tool == tool && TendingPoses.same(requests[index].pose, firstContact))
              graspIndex = index;
          if (graspIndex < 0) throw "Reach transit has no initial grasp posture";
          transitSpaces.set(tool, transitSpace(arm, transitBodies, solved[graspIndex], exchangePayloads, seatMembers));
          // Unload waits for the open jaw and removes the seated part before
          // exchange. Both real held parts remain; the empty vise is not a
          // third workpiece or a second, clamped copy of the moving jaw.
          var exchangeBodies = [
            for (body in transitBodies)
              if (body.id != seatedBody.id && [for (part in clampedBodies) part.id].indexOf(body.id) < 0) body
          ];
          exchangeSpaces.set(tool,
            transitSpace(arm, exchangeBodies, solved[graspIndex], exchangePayloads, seatMembers));
          var holder = toolRecord(tools, tool).contact.occurrence;
          var activePayloads = [for (payload in exchangePayloads) if (payload.holder == holder) payload];
          var inactivePayloads = [for (payload in exchangePayloads) if (payload.holder != holder) payload];
          // Unload entry and post-load retreat have an empty active gripper,
          // a seated part, and the opposite gripper's payload. Initial load
          // entry instead carries the active blank into an empty, open vise.
          // Check those states separately: combining them creates a phantom
          // duplicate of the same workpiece and blocks otherwise clear paths.
          var loadedBodies = [
            for (body in transitBodies) if (body.id != activePayloads[0].body.id && !clampedParts.exists(body.id)) body
          ];
          var loadBodies = [for (body in exchangeBodies) if (body.id != inactivePayloads[0].body.id) body];
          var unloadStates = [transitSpace(arm, loadedBodies, solved[graspIndex], inactivePayloads, seatMembers)];
          if (production.retreatsAfterUnload(tool))
            unloadStates.push(transitSpace(arm, loadBodies, solved[graspIndex], activePayloads, seatMembers));
          viseSpaces.set(viseSpaceKey(Vise, tool), new ReachPlannerStates(unloadStates));
          viseSpaces.set(viseSpaceKey(ViseLoad, tool), new ReachPlannerStates([
            transitSpace(arm, loadBodies, solved[graspIndex], activePayloads, seatMembers),
            transitSpace(arm, loadedBodies, solved[graspIndex], inactivePayloads, seatMembers)
          ]));
          // Closed-door handling carries one part: the next blank or the finish.
          // Both payloads are present together only during the open-door exchange.
          var closedPayloads = [for (payload in exchangePayloads) if (payload.holder == holder) payload];
          var closedBodies = [for (body in transitBodies)
            if (!(switch body.owner {
              case Held(_, _): true;
              case _: false;
            }) && !closedDoorParts.exists(body.id)) body];
          for (payload in closedPayloads) closedBodies.push(payload.body);
          // Outside handling may overlap closure. Certify the complete door
          // sweep rather than just either parked endpoint.
          for (body in sweptDoorBodies) closedBodies.push(body);
          for (body in robotZoneBodies) closedBodies.push(body);
          closedTransitSpaces.set(tool,
            transitSpace(arm, closedBodies, solved[graspIndex], closedPayloads, seatMembers));
          for (needed in transferRequests) if (needed.role == Startup && needed.tool == tool) {
            var emptyBodies = [for (body in closedBodies) if (!(switch body.owner {
              case Held(_, _): true;
              case _: false;
            })) body];
            for (body in bodies) if (body.id == firstBlank) emptyBodies.push(body);
            startupSpace = transitSpace(arm, emptyBodies, solved[graspIndex], [], seatMembers);
          }
          for (index in 0...requests.length)
            if (requests[index].tool == tool && TendingPoses.same(requests[index].pose, Guide(OutsideStaging)))
              exteriorAnchors.set(tool, solved[index].copy());
        }
        for (i in selectionOrder) {
          if (!valid) break;
          if (retainedPoses.exists(i)) continue;
          var request = requests[i];
          progress('pose ${selectionOrder.indexOf(i) + 1}/${selectionOrder.length}: ${TendingPoses.name(request.pose)}@${request.tool}');
          var incoming = trayEntry(request.pose, request.tool);
          var clearanceIndex = -1;
          if (incoming != null) for (index in 0...requests.length)
            if (requests[index].tool == request.tool && TendingPoses.same(requests[index].pose, incoming.to))
            clearanceIndex = index;
          if (incoming != null && clearanceIndex < 0) throw "Tray task lost its clearance endpoint";
          // Door routes share one bounded turn convention. Ranking against
          // successive intermediate poses can accumulate a full wrist turn
          // that remains after those poses are pruned from the mission.
          var turnReference = solved[i];
          if (transitWaypoint(request.pose) || TendingPoses.viseContact(request.pose))
            for (index in 0...requests.length)
              if (requests[index].tool == request.tool
                && TendingPoses.same(requests[index].pose, Guide(OutsideStaging))) turnReference = solved[index];
          if (incoming != null) {
            var from = -1;
            for (index in 0...requests.length)
              if (requests[index].tool == incoming.fromTool
                && TendingPoses.same(requests[index].pose, incoming.from)) from = index;
            if (from < 0) throw "Tray selection lost its production entry posture";
            turnReference = solved[from];
          }
          if (reuse == null) preferNearbyTurns(arm, solved[i], turnReference);
          var activeTool = toolRecord(tools, request.tool);
          var activeGripper = activeTool.gripper;
          if (activeGripper == null) throw "Reach station needs typed gripper collision members";
          // Keep the idle gripper in the scene collision check. Only the selected
          // fingers and jaw are allowed the reduced margin at the workpiece.
          var traySite = TendingPoses.traySite(request.pose);
          var exterior = traySite != null || TendingPoses.same(request.pose, Guide(OutsideStaging));
          var pointBodies:Array<CellHullObservation> = [];
          for (index in 0...bodies.length) {
            var body = bodies[index];
            if (!exterior && closedDoorIds.indexOf(body.id) >= 0) continue;
            var active = activeGripper.envelopeMembers.indexOf(body.member) >= 0;
            var vertices = index < loadedHulls.length
              && active ? loadedHulls[index].shape.convexVertices() : body.vertices;
            pointBodies.push(CellCollisionSnapshot.observation(body.id,
              body.owner,
              vertices,
              body.pose,
              body.tool,
              body.member));
          }
          var selectedStock = trayStock(request.pose);
          var contactBodies = viseContactBodies.copy();
          if (selectedStock != null) contactBodies.push("machine:" + selectedStock);
          var contact = TendingPoses.viseContact(request.pose) || selectedStock != null;
          // At the exchange both TCPs carry stock. Certify the inactive part as
          // well as the selected gripper at insertion, retreat and the doorway.
          var pointPayloads:Array<ReachPayload> = [];
          if (traySite == null) {
            for (payload in exchangePayloads) {
              var active = payload.holder == activeTool.contact.occurrence;
              var body = payload.body;
              var carried:ReachPayload = {
                body: body,
                holder: payload.holder,
                contacts: payload.contacts,
                active: active
              };
              pointBodies.push(carried.body);
              pointPayloads.push(carried);
            }
            // At contact the selected payload represents the stock being
            // transferred; at transport poses check the seated instance too.
            if (!TendingPoses.viseContact(request.pose)) {
              pointBodies.push(seatedBody);
              for (body in clampedBodies) pointBodies.push(body);
            }
          }
          // The robot asks the door to close from here, so it must clear the door's sweep and the mill's
          // robot zone, which the mill reads clear before it closes.
          if (TendingPoses.same(request.pose, Guide(OutsideStaging))) {
            for (body in sweptDoorBodies) pointBodies.push(body);
            for (body in robotZoneBodies) pointBodies.push(body);
          }
          var pointClearance = reachClearances(arm,
            pointBodies,
            parkPose,
            contactBodies,
            contact,
            converted.jointInterfaces,
            pointPayloads,
            selectedStock == null ? [] : ["machine:" + selectedStock],
            activeGripper.envelopeMembers,
            activeGripper.padMembers,
            seatMembers);
          var paired = -1;
          var pairedPose = TendingPoses.contactOf(request.pose);
          if (pairedPose != null) for (index in 0...requests.length)
            if (TendingPoses.same(requests[index].pose, pairedPose) && requests[index].tool == request.tool)
            paired = index;
          var pairedClearance:Array<ReachClearanceCheck> = [];
          if (paired >= 0) {
            var pairedStock = trayStock(requests[paired].pose), pairedBodies = viseContactBodies.copy();
            if (pairedStock != null) pairedBodies.push("machine:" + pairedStock);
            var contactGeometry = [
              for (body in pointBodies)
                if (body.id != seatedBody.id && [for (part in clampedBodies) part.id].indexOf(body.id) < 0) body
            ];
            pairedClearance = reachClearances(arm,
              contactGeometry,
              parkPose,
              pairedBodies,
              TendingPoses.viseContact(requests[paired].pose) || pairedStock != null,
              converted.jointInterfaces,
              pointPayloads,
              pairedStock == null ? [] : ["machine:" + pairedStock],
              activeGripper.envelopeMembers,
              activeGripper.padMembers,
              seatMembers);
          }
          var hit = firstViolation(pointClearance, solved[i]);
          var selected:Null<ReachCandidate> = null;
          var pairFailures:Array<String> = [], poseFailures:Array<String> = [], poseFailureKeys:Array<String> = [];
          // Numeric IK has several shoulder, elbow and wrist branches. A colliding
          // first solution does not mean the pose is unreachable. Roll about the
          // approach axis to keep the physical valve and hose clear as well.
          var rolls = request.aim == null ? graspYaws : [0.0, Math.PI / 2, Math.PI, 3 * Math.PI / 2];
          var yaws = [for (yaw in rolls) if (viewFits(request, yaw)) yaw];
          if (i > 0 && requests[i - 1].tool == request.tool) {
            var precedingYaw = yawsSolved[i - 1];
            if (yaws.indexOf(precedingYaw) >= 0)
              yaws = [precedingYaw].concat([for (yaw in yaws) if (yaw != precedingYaw) yaw]);
          }
          if (incoming != null) {
            // A contact gripper cannot change roll relative to its held part.
            // The vise fixes the machined part heading, so its grasp owns the
            // roll for the corresponding inventory task as well.
            var visePose = switch traySite {
              case Infeed(_, _): At(ViseLoad, Approach);
              case _: At(Vise, Approach);
            };
            var viseIndex = -1;
            for (index in 0...requests.length)
              if (requests[index].tool == request.tool && TendingPoses.same(requests[index].pose, visePose))
                viseIndex = index;
            if (viseIndex < 0 || !resolvedPoses.exists(viseIndex))
              throw "Inventory grasp lost its resolved vise heading";
            yaws = [yawsSolved[viseIndex]];
          }
          var rankApproach = TendingPoses.viseApproach(request.pose);
          var rankEntry = rankApproach || incoming != null;
          // Rank an exchange when its other endpoint is already final. The
          // selected path is retained, so export cannot choose a different detour.
          var exchangeRequests:Array<TendingTransferRequest> = [];
          for (needed in transferRequests) if (needed.role == Exchange
            && ((needed.tool == request.tool && TendingPoses.same(needed.to, request.pose))
            || (needed.fromTool == request.tool && TendingPoses.same(needed.from, request.pose)))) {
            var otherTool = needed.tool == request.tool ? needed.fromTool : needed.tool;
            var otherPose = needed.tool == request.tool ? needed.from : needed.to;
            for (index in 0...requests.length)
              if (requests[index].tool == otherTool && TendingPoses.same(requests[index].pose, otherPose)
                && resolvedPoses.exists(index)) exchangeRequests.push(needed);
          }
          var exchangeSeeds:Array<Array<Float>> = [];
          var exchangeYaws:Array<Float> = [];
          for (needed in exchangeRequests) {
            var otherTool = needed.tool == request.tool ? needed.fromTool : needed.tool;
            var otherPose = needed.tool == request.tool ? needed.from : needed.to;
            for (index in 0...requests.length)
              if (requests[index].tool == otherTool && TendingPoses.same(requests[index].pose, otherPose)) {
                exchangeSeeds.push(solved[index]);
                exchangeYaws.push(yawsSolved[index]);
              }
          }
          if (exchangeYaws.length > 0)
            yaws = exchangeYaws.concat([for (yaw in yaws) if (!exchangeYaws.contains(yaw)) yaw]);
          var prepareStaging = TendingPoses.same(request.pose, At(ViseLoad, Approach)), stagingIndex = -1;
          for (index in 0...requests.length)
            if (requests[index].tool == request.tool
              && TendingPoses.same(requests[index].pose, Guide(OutsideStaging))) stagingIndex = index;
          var stagingChecks:Array<ReachClearanceCheck> = [];
          if (prepareStaging) {
            if (stagingIndex < 0) throw "Approach ranking lost its cell-derived staging pose";
            var stagingBodies = pointBodies.copy();
            for (body in bodies) if (closedDoorIds.indexOf(body.id) >= 0) stagingBodies.push(body);
            for (body in sweptDoorBodies) stagingBodies.push(body);
            stagingChecks = reachClearances(arm,
              stagingBodies,
              parkPose,
              [],
              false,
              converted.jointInterfaces,
              pointPayloads,
              null,
              null,
              null,
              seatMembers);
          }
          if (reuse != null) {
            var problem:Null<String> = hit == null ? null : "saved pose collides with the current cell";
            if (problem == null && paired >= 0) {
              if (yawsSolved[i] != yawsSolved[paired]) problem = "approach and contact have different rolls";
              else if (firstViolation(pairedClearance, solved[paired]) != null) problem = "saved contact collides";
              else if (rankEntry) problem = insertionFailure(arm, solved[i], solved[paired]);
            }
            if (problem == null && incoming != null && yaws.indexOf(yawsSolved[i]) < 0)
              problem = "inventory grasp roll changed";
            if (problem == null && i > 0 && requests[i - 1].tool == request.tool && transitWaypoint(request.pose))
              problem = transitSpaces.get(request.tool).invalid(solved[i]);
            if (problem == null && TendingPoses.same(request.pose, Guide(OutsideStaging))
              && !outsideFront(arm, solved[i], pointBodies, transform(armPlacement),
              cell.opening.y - CollisionClearance.MARGIN * 1000))
              problem = "saved holding posture extends into the enclosure";
            if (problem == null && prepareStaging && firstViolation(stagingChecks, solved[stagingIndex]) != null)
              problem = "saved staging posture no longer clears its physical states";
            disposeClearances(pointClearance);
            disposeClearances(pairedClearance);
            disposeClearances(stagingChecks);
            if (problem != null) {
              valid = false;
              failedAt = TendingPoses.name(request.pose);
              failedReason = problem;
              break;
            }
            resolvedPoses.set(i, true);
            continue;
          }
          var evaluated:Array<Array<Float>> = [];
          // Preserve the preceding route branch before trying other IK branches.
          var routeSeeds:Array<Array<Float>> = exchangeSeeds.copy();
          if (incoming != null) routeSeeds.push(turnReference);
          if (i > 0 && requests[i - 1].tool == request.tool) routeSeeds.push(solved[i - 1]);
          routeSeeds.push(solved[i]);
          for (pan in [-Math.PI / 2, 0.0, Math.PI / 2, Math.PI])
            for (elbow in [-Math.PI / 2, Math.PI / 2])
              for (wristSeed in [-Math.PI / 2, Math.PI / 2])
                routeSeeds.push([pan, -Math.PI / 2, elbow, -elbow, wristSeed, 0.0]);
          for (yaw in yaws) {
            if (selected != null && !rankEntry) break;
            var reportedPairFailure = false;
            var pose = requestFrame(request, graspWorld, yaw);
            var desiredTool = transform(pose);
            var target = inverse.compose(desiredTool.compose(request.toolOffset.inverse()));
            for (routeSeed in routeSeeds) {
              if (selected != null && !rankEntry) break;
              var attempt = arm.solve(target, routeSeed, options);
              if (request.aim != null && routeSeed == routeSeeds[0] && attempt.converged) {
                var issue = firstViolation(pointClearance, attempt.q);
                progress('camera roll $yaw: '
                  + (issue == null ? "cell clear" : '${issue.a}/${issue.b}: ${issue.distance} m'));
              }
              preferNearbyTurns(arm, attempt.q, exchangeSeeds.length > 0 ? exchangeSeeds[0] : turnReference);
              // Equal tool frames can require different bounded joint windings to clear wrist hardware.
              for (winding in rankEntry ? equivalentTurns(arm, attempt.q) : [attempt.q.copy()]) {
                for (joint in 0...winding.length) attempt.q[joint] = winding[joint];
                if (attempt.converged && withinMargins(arm, attempt.q)
                  && clearanceViolation(clearance, attempt.q) == null
                  && firstViolation(pointClearance, attempt.q) == null) {
                  var candidateSeconds = 0.0, candidateFrom = turnReference;
                  var candidateContact:Null<TendingReachPose> = null;
                  var candidateStaging:Null<TendingReachPose> = null;
                  var candidateEntry:Null<Array<Array<Float>>> = null;
                  var candidateClearance:Null<TendingReachPose> = null;
                  var candidateDescent:Null<Array<Array<Float>>> = null;
                  var candidateExchanges:Array<TendingReachTransfer> = [];
                  if (rankEntry) {
                    var duplicate = false;
                    for (previous in evaluated) {
                      var separation = 0.0;
                      for (joint in 0...attempt.q.length) separation += Math.abs(previous[joint] - attempt.q[joint]);
                      if (separation < 1e-6) duplicate = true;
                    }
                    if (duplicate) continue;
                    evaluated.push(attempt.q.copy());
                    if (prepareStaging) {
                      var staging = requests[stagingIndex], stagingPose = graspFrame(staging.point, graspWorld, yaw);
                      var stagingTool = Transform3.from(new Vec3(stagingPose.x / 1000,
                        stagingPose.y / 1000,
                        stagingPose.z / 1000),
                        new Quat(stagingPose.qx, stagingPose.qy, stagingPose.qz, stagingPose.qw));
                      var staged = arm.solve(inverse.compose(stagingTool.compose(staging.toolOffset.inverse())),
                        attempt.q,
                        options);
                      preferNearbyTurns(arm, staged.q, attempt.q);
                      if (staged.converged && withinMargins(arm, staged.q)
                        && firstViolation(stagingChecks, staged.q) == null) {
                        candidateStaging = {
                          pose: staging.pose,
                          name: TendingPoses.name(staging.pose),
                          tool: staging.tool,
                          position: staged.q,
                          target: stagingPose,
                          toolYaw: yaw
                        };
                        candidateFrom = staged.q;
                      }
                    }
                  }
                  if (i > 0 && requests[i - 1].tool == request.tool && transitWaypoint(request.pose)) {
                    var space = transitSpaces.get(request.tool);
                    if (space == null) throw "Reach transit collision space is missing";
                    var problem = space.invalid(attempt.q);
                    if (problem != null) {
                      if (!reportedPairFailure) {
                        pairFailures.push('roll=$yaw transit: ' + (problem == null ? "edge not certified" : problem));
                        reportedPairFailure = true;
                      }
                      continue;
                    }
                  }
                  if (paired >= 0) {
                    var destination = requests[paired];
                    var seated = graspFrame(destination.point, graspWorld, yaw);
                    var desired = Transform3.from(new Vec3(seated.x / 1000, seated.y / 1000, seated.z / 1000),
                      new Quat(seated.qx, seated.qy, seated.qz, seated.qw));
                    var insertion = arm.solve(inverse.compose(desired.compose(destination.toolOffset.inverse())),
                      attempt.q,
                      options);
                    preferNearbyTurns(arm, insertion.q, attempt.q);
                    var pairSelf = insertion.converged ? clearanceViolation(clearance, insertion.q) : null;
                    var pairHit = insertion.converged ? firstViolation(pairedClearance, insertion.q) : null;
                    if (!insertion.converged || !withinMargins(arm, insertion.q) || pairSelf != null
                      || pairHit != null) {
                      if (!reportedPairFailure) {
                        pairFailures.push('roll=$yaw: '
                          + (!insertion.converged ? 'IK ${insertion.positionError}/${insertion.orientationError}'
                          : !withinMargins(arm, insertion.q)
                          ? 'joint=${jointMargin(arm, insertion.q)} wrist=${Math.abs(Math.sin(insertion.q[4]))}'
                          : pairSelf != null ? 'self ${pairSelf.a}/${pairSelf.b} ${pairSelf.distance}' : pairHit != null
                          ? 'cell ${pairHit.a}/${pairHit.b} ${pairHit.distance}' : "unknown"));
                        reportedPairFailure = true;
                      }
                      continue;
                    }
                    candidateContact = {
                      pose: destination.pose,
                      name: TendingPoses.name(destination.pose),
                      tool: destination.tool,
                      position: insertion.q,
                      target: seated,
                      toolYaw: yaw
                    };
                    if (rankEntry) {
                      var insertionProblem = insertionFailure(arm, attempt.q, insertion.q);
                      if (insertionProblem != null) {
                        if (!reportedPairFailure) {
                          pairFailures.push('roll=$yaw insertion: ' + insertionProblem);
                          reportedPairFailure = true;
                        }
                        continue;
                      }
                    }
                  }
                  if (rankEntry) {
                    // Independent rest-to-rest joint minima remain admissible for
                    // curved paths; synchronized straight-edge timing does not.
                    var lowerSeconds = 2 * timing.lowerBound(candidateFrom, attempt.q);
                    if (candidateStaging != null)
                      lowerSeconds = Math.min(lowerSeconds, 2 * timing.lowerBound(turnReference, attempt.q));
                    // Holding-posture search can move the start endpoint, so its
                    // original endpoint minimum cannot prune that search.
                    if (!prepareStaging && selected != null && lowerSeconds >= selected.seconds) continue;
                    var stagingCandidate = candidateStaging;
                    if (stagingCandidate != null) {
                      var anchor = exteriorAnchors.get(request.tool), connected = true;
                      if (anchor == null) throw "Staging lost its exterior transport anchor";
                      for (closedSpace in closedTransitSpaces) {
                        var outsidePlanner = new RrtConnect(closedSpace, 17);
                        if (selected != null) outsidePlanner.maxIterations = APPROACH_SEARCH_ITERATIONS;
                        // This is a connectivity witness, not an executed route.
                        // Its certified edges need no shortening before disposal.
                        outsidePlanner.shortcutRounds = 0;
                        if (!outsidePlanner.plan(anchor, stagingCandidate.position).found()) {
                          connected = false;
                          break;
                        }
                      }
                      if (!connected) {
                        candidateStaging = null;
                        candidateFrom = turnReference;
                      }
                    }
                    var space:motionkit.planner.PlannerSpace = incoming != null ? closedTransitSpaces.get(request.tool)
                      : rankApproach ? viseSpaces.get(viseSpaceKey(viseSite(request.pose), request.tool))
                      : transitSpaces.get(request.tool);
                    if (space == null) throw "Station ranking lost its payload collision space";
                    var entryPlanner = new RrtConnect(space, 17);
                    if (rankApproach) entryPlanner.hints = [for (index in 0...requests.length)
                      if (requests[index].tool == request.tool && switch requests[index].pose {
                        case Guide(_): true;
                        case _: false;
                      }) solved[index]];
                    if (rankApproach) {
                      // Forward guides may lie on another wrist/elbow branch. Also propose guides
                      // solved backward from this goal; the planner checks every point and edge.
                      var guideSeed = attempt.q.copy();
                      var guides = [for (index in 0...requests.length)
                        if (requests[index].tool == request.tool && switch requests[index].pose {
                          case Guide(_): true;
                          case _: false;
                        }) index];
                      guides.reverse();
                      for (index in guides) {
                        var guideTool = transform(requestFrame(requests[index], graspWorld, yaw));
                        var guide = arm.solve(inverse.compose(guideTool.compose(requests[index].toolOffset.inverse())),
                          guideSeed,
                          options);
                        preferNearbyTurns(arm, guide.q, guideSeed);
                        if (guide.converged && withinMargins(arm, guide.q)) {
                          entryPlanner.hints.push(guide.q.copy());
                          guideSeed = guide.q.copy();
                        }
                      }
                      entryPlanner.hints.push(parkPose.copy());
                    }
                    // Establish a certified incumbent with the full feasibility
                    // budget. Only attempts to improve it use the smaller budget.
                    if (selected != null) entryPlanner.maxIterations = APPROACH_SEARCH_ITERATIONS;
                    var entryGoal = attempt.q;
                    if (incoming != null) {
                      var lifted = requests[clearanceIndex], liftedPose = graspFrame(lifted.point, graspWorld, yaw);
                      var liftedTool = transform(liftedPose);
                      var lift = arm.solve(inverse.compose(liftedTool.compose(request.toolOffset.inverse())),
                        attempt.q,
                        options);
                      preferNearbyTurns(arm, lift.q, attempt.q);
                      if (!lift.converged || !withinMargins(arm, lift.q) || space.invalid(lift.q) != null) continue;
                      candidateClearance = {
                        pose: lifted.pose,
                        name: TendingPoses.name(lifted.pose),
                        tool: lifted.tool,
                        position: lift.q,
                        target: liftedPose,
                        toolYaw: yaw
                      };
                      entryGoal = lift.q;
                      var descent = entryPlanner.plan(lift.q, attempt.q);
                      if (descent.waypoints == null) {
                        if (!reportedPairFailure) {
                          pairFailures.push('roll=$yaw tray approach: ' + descent.failure);
                          reportedPairFailure = true;
                        }
                        continue;
                      }
                      candidateDescent = timing.refine(space, descent.waypoints);
                      if (candidateDescent == null) {
                        if (!reportedPairFailure) {
                          pairFailures.push('roll=$yaw tray approach: uncertified planner edge');
                          reportedPairFailure = true;
                        }
                        continue;
                      }
                    }
                    if (!reportedPairFailure && selected == null && entryPlanner.hints.length > 0)
                      progress('entry endpoints: ' + candidateFrom.join(",") + ' -> ' + entryGoal.join(","));
                    if (!reportedPairFailure && selected == null && entryPlanner.hints.length > 0)
                      progress('entry hints for ${TendingPoses.name(request.pose)}: '
                        + [for (hint in entryPlanner.hints) {
                          var problem = space.invalid(hint);
                          problem == null ? "clear" : problem;
                        }].join("; "));
                    if (selected == null && rankApproach) progress('trying entry winding: ' + entryGoal.join(","));
                    var entry = entryPlanner.plan(candidateFrom, entryGoal);
                    if (entry.waypoints == null && candidateStaging != null) {
                      // A prepared posture is an alternative, not a replacement
                      // for the already checked exterior staging posture.
                      candidateStaging = null;
                      entry = entryPlanner.plan(turnReference, attempt.q);
                    }
                    if (entry.waypoints == null) {
                      if (!reportedPairFailure) {
                        pairFailures.push('roll=$yaw entry: ' + entry.failure);
                        reportedPairFailure = true;
                      }
                      continue;
                    }
                    if (selected == null && rankApproach) progress('entry found; checking timing and holding posture');
                    candidateEntry = timing.refine(space, entry.waypoints);
                    if (candidateEntry == null) {
                      if (!reportedPairFailure) {
                        pairFailures.push('roll=$yaw entry: uncertified planner edge');
                        reportedPairFailure = true;
                      }
                      continue;
                    }
                    if (prepareStaging) {
                      var anchor = exteriorAnchors.get(request.tool);
                      if (anchor == null) throw "Holding posture lost its exterior transport anchor";
                      visitHoldingPaths(arm,
                        candidateEntry,
                        pointBodies,
                        transform(armPlacement),
                        cell.opening.y - CollisionClearance.MARGIN * 1000,
                        stagingChecks,
                        function(holding:ReachHoldingPath):Bool {
                          if (timing.duration(holding.entry) >= timing.duration(candidateEntry)) return false;
                          var connected = true;
                          for (closedSpace in closedTransitSpaces) {
                            // Reuse the remainder of the known retreat as a connectivity
                            // witness, after checking it with the closed door and payload.
                            var witness = holding.exterior.copy();
                            if (!samePosition(witness[witness.length - 1], anchor)) witness.push(anchor);
                            var edges:Array<Float> = [], validWitness = true;
                            for (point in witness) if (closedSpace.invalid(point) != null) {
                              validWitness = false;
                              break;
                            }
                            if (validWitness) {
                              for (index in 1...witness.length) {
                                for (value in witness[index - 1]) edges.push(value);
                                for (value in witness[index]) edges.push(value);
                              }
                              if (witness.length > 1)
                                for (clear in closedSpace.edgesClear(edges, witness.length - 1))
                                  if (!clear) validWitness = false;
                            }
                            if (validWitness) continue;
                            var outsidePlanner = new RrtConnect(closedSpace, 17);
                            if (selected != null) outsidePlanner.maxIterations = APPROACH_SEARCH_ITERATIONS;
                            outsidePlanner.shortcutRounds = 0;
                            if (!outsidePlanner.plan(anchor, holding.position).found()) {
                              connected = false;
                              break;
                            }
                          }
                          if (!connected) return false;
                          var world = transform(armPlacement).compose(arm.forwardKinematics(holding.position)
                            .compose(request.toolOffset));
                          var holdingEntry = timing.refine(space, holding.entry);
                          if (holdingEntry == null) return false;
                          candidateStaging = {
                            pose: requests[stagingIndex].pose,
                            name: TendingPoses.name(requests[stagingIndex].pose),
                            tool: request.tool,
                            position: holding.position,
                            target: {
                              x: world.translation().x * 1000,
                              y: world.translation().y * 1000,
                              z: world.translation().z * 1000,
                              qx: world.rotation().x,
                              qy: world.rotation().y,
                              qz: world.rotation().z,
                              qw: world.rotation().w
                            },
                            toolYaw: yaw
                          };
                          candidateEntry = holdingEntry;
                          return true;
                        });
                    }
                    // Static collision rules and rest-to-rest limits are reversible.
                    candidateSeconds = 2 * timing.duration(candidateEntry);
                    if (candidateDescent != null) candidateSeconds += 2 * timing.duration(candidateDescent);
                    var exchangesValid = true;
                    for (needed in exchangeRequests) {
                      var other = -1;
                      var destination = needed.tool == request.tool;
                      for (index in 0...requests.length)
                        if (requests[index].tool == (destination ? needed.fromTool : needed.tool)
                          && TendingPoses.same(requests[index].pose, destination ? needed.from : needed.to))
                          other = index;
                      if (other < 0) throw "Exchange ranking lost its other endpoint";
                      var exchangeSpace = exchangeSpaces.get(needed.tool);
                      if (exchangeSpace == null) throw "Exchange ranking lost its two-payload collision space";
                      var exchangePlanner = new RrtConnect(exchangeSpace, 17);
                      if (selected != null) exchangePlanner.maxIterations = APPROACH_SEARCH_ITERATIONS;
                      var exchange = exchangePlanner.plan(destination ? solved[other] : attempt.q,
                        destination ? attempt.q : solved[other]);
                      if (exchange.waypoints == null) {
                        exchangesValid = false;
                        break;
                      }
                      var exchangePath = timing.refine(exchangeSpace, exchange.waypoints);
                      if (exchangePath == null) {
                        exchangesValid = false;
                        break;
                      }
                      candidateExchanges.push({request: needed, positions: exchangePath});
                      candidateSeconds += production.exchangeCount(needed.fromTool, needed.tool)
                        * timing.duration(exchangePath);
                    }
                    if (!exchangesValid || (selected != null && candidateSeconds >= selected.seconds)) continue;
                  }
                  selected = {
                    approach: {
                      pose: request.pose,
                      name: TendingPoses.name(request.pose),
                      tool: request.tool,
                      position: attempt.q.copy(),
                      target: pose,
                      toolYaw: yaw
                    },
                    contact: candidateContact,
                    staging: candidateStaging,
                    clearance: candidateClearance,
                    descent: candidateDescent,
                    entry: candidateEntry,
                    exchanges: candidateExchanges,
                    seconds: candidateSeconds
                  };
                  if (!rankEntry) break;
                } else {
                  var own = attempt.converged ? clearanceViolation(clearance, attempt.q) : null;
                  var obstacle = attempt.converged && own == null ? firstViolation(pointClearance, attempt.q) : null;
                  var key = !attempt.converged ? "IK" : !withinMargins(arm, attempt.q) ? "margin" : own != null
                    ? 'self ${own.a}/${own.b}' : obstacle != null ? 'cell ${obstacle.a}/${obstacle.b}' : "unknown";
                  if (poseFailures.length < 8 && poseFailureKeys.indexOf(key) < 0) {
                    poseFailureKeys.push(key);
                    poseFailures.push('roll=$yaw $key: ' + (!attempt.converged
                      ? '${attempt.positionError}/${attempt.orientationError}' : !withinMargins(arm, attempt.q)
                      ? '${jointMargin(arm, attempt.q)}, wrist ${Math.abs(Math.sin(attempt.q[4]))}' : own != null
                      ? '${own.distance} m' : obstacle != null ? '${obstacle.distance} m' : "unclassified"));
                  }
                }
              }
            }
          }
          disposeClearances(pointClearance);
          disposeClearances(pairedClearance);
          disposeClearances(stagingChecks);
          if (selected != null) {
            resolvedPoses.set(i, true);
            for (exchange in selected.exchanges) certifiedEntries.set(certificateKey(exchange.request), exchange);
            solved[i] = selected.approach.position;
            targets[i] = selected.approach.target;
            yawsSolved[i] = selected.approach.toolYaw;
            if (TendingPoses.same(request.pose, Guide(OutsideStaging)))
              exteriorAnchors.set(request.tool, solved[i].copy());
            var contact = selected.contact, staging = selected.staging;
            if (paired >= 0 && contact != null) {
              solved[paired] = contact.position;
              targets[paired] = contact.target;
              yawsSolved[paired] = contact.toolYaw;
              retainedPoses.set(paired, true);
            }
            if (staging != null) {
              solved[stagingIndex] = staging.position;
              targets[stagingIndex] = staging.target;
              yawsSolved[stagingIndex] = staging.toolYaw;
            }
            if (rankEntry) {
              var entry = selected.entry;
              if (entry == null) throw "A selected production station must own its certified entry";
              var owned:Null<TendingTransferRequest> = incoming;
              if (owned == null) for (needed in transferRequests)
                if (needed.role == ViseEntry && needed.tool == request.tool
                && TendingPoses.same(needed.to, request.pose)) owned = needed;
              if (owned != null) certifiedEntries.set(certificateKey(owned), {request: owned, positions: entry});
              if (incoming != null) {
                var lifted = selected.clearance, descent = selected.descent;
                if (lifted == null || descent == null) throw "Selected tray task lost its lift certificate";
                solved[clearanceIndex] = lifted.position;
                targets[clearanceIndex] = lifted.target;
                yawsSolved[clearanceIndex] = lifted.toolYaw;
                retainedPoses.set(clearanceIndex, true);
                for (needed in transferRequests)
                  if (needed.role == TrayApproach && needed.tool == request.tool
                    && TendingPoses.same(needed.to, request.pose))
                    certifiedEntries.set(certificateKey(needed), {request: needed, positions: descent});
              }
            }
          } else {
            failedAt = TendingPoses.name(request.pose) + "@" + request.tool;
            failedReason = paired >= 0 ? "no clearance-safe approach/contact pair with a common tool roll: "
              + (pairFailures.length > 0 ? pairFailures : poseFailures).join("; ") : pairFailures.length > 0
              ? pairFailures.join("; ") : hit == null
              ? "no clearance-safe pose" : 'clearance ${hit.a}/${hit.b} (${hit.distance} m)';
            valid = false;
            break;
          }
        }
        // Guide poses retain their endpoint coverage checks above. Certify
        // the complete routes exported to the mission, not an unused guide chain.
        var transfers:Array<TendingReachTransfer> = [];
        // The production sequence supplies the complete paths it will use.
        // Unused tool/station combinations cannot refuse a valid program.
        if (valid) for (needed in transferRequests) {
          // Calibration and staging reorientation run with both grippers empty.
          var space:motionkit.planner.PlannerSpace =
            needed.role == Startup || needed.role == Calibration || needed.role == Reorientation
            ? startupSpace : needed.role == Exchange ? exchangeSpaces.get(needed.tool) : needed.role == ViseEntry
            ? viseSpaces.get(viseSpaceKey(requestSite(needed), needed.tool)) : needed.door == Closed
            ? closedTransitSpaces.get(needed.tool) : transitSpaces.get(needed.tool);
          if (space == null) throw "Production transfer lost its checked payload space";
          var from = -1, to = -1;
          for (index in 0...requests.length) {
            var pose = requests[index];
            if (pose.tool == needed.fromTool && TendingPoses.same(pose.pose, needed.from)) from = index;
            if (pose.tool == needed.tool && TendingPoses.same(pose.pose, needed.to)) to = index;
          }
          var fromReady = TendingPoses.same(needed.from, Ready);
          if ((from < 0 && !fromReady) || to < 0)
            throw 'Production transfer lost ${TendingPoses.name(needed.to)}';
          var fromPosition = fromReady ? parkPose : solved[from];
          var retained = certifiedEntries.get(certificateKey(needed));
          var positions = retained == null ? null : retained.positions;
          var failure = "";
          if (reuse != null) {
            var proposal = TendingReachReuse.findRoute(reuse, needed);
            var repaired = TendingReachReuse.route(space, proposal, fromPosition, solved[to], timing);
            positions = repaired.positions;
            failure = repaired.failure == null ? "" : repaired.failure;
            progress((repaired.reused ? "revalidated " : repaired.positions == null ? "repair failed " : "repaired ")
              + TendingPoses.name(needed.to) + "@"
              + needed.tool);
          }
          if (positions == null && reuse == null) {
            var transfer = new RrtConnect(space, 17).plan(fromPosition, solved[to]);
            positions = transfer.waypoints == null ? null : timing.refine(space, transfer.waypoints);
            failure = transfer.waypoints == null ? transfer.failure : "uncertified planner edge";
          } else if (positions != null
            && (!samePosition(positions[0], fromPosition)
            || !samePosition(positions[positions.length - 1], solved[to])))
            throw "Approach selection changed an endpoint of its certified entry";
          if (positions == null) {
            valid = false;
            failedAt = '${needed.role} ${TendingPoses.name(needed.to)}@${needed.tool} from ${needed.fromTool}';
            failedReason = failure;
            break;
          }
          transfers.push({request: needed, positions: positions});
        }
        for (space in transitSpaces) space.dispose();
        for (space in exchangeSpaces) space.dispose();
        for (space in viseSpaces) space.dispose();
        for (space in closedTransitSpaces) space.dispose();
        if (startupSpace != null) startupSpace.dispose();
        if (valid) {
          progress("all poses and production paths certified");
          clearance.space.dispose();
          margin = 1;
          wrist = 1;
          for (q in solved) {
            margin = Math.min(margin, jointMargin(arm, q));
            wrist = Math.min(wrist, Math.abs(Math.sin(q[4])));
          }
          poseResults = [for (index in 0...requests.length) {
            var request = requests[index];
            {
              pose:request.pose,
                name:TendingPoses.name(request.pose),
                tool:request.tool,
                position:solved[index],
                target:targets[index],
                toolYaw:yawsSolved[index]
            };
          }];
          return {
            cls: cls,
            riser: height,
            armPlacement: armPlacement,
            armBaseFlange: baseFlange,
            jointMargin: margin,
            wristSine: wrist,
            parkPose: parkPose.copy(),
            trayClearanceMm: trayClearanceMm,
            grasp: graspLocal,
            poses: poseResults,
            transfers: transfers,
            trays: trayLayouts,
            handlingApproachMm: approach,
            tableFrame: tableFrame,
            tableOffset: tableOffset,
            tableWidth: tableWidth,
            tableDepth: tableDepth,
            tableTop: tableTop
          };
        }
      }
      if (!valid && failedAt != null) {
        progress('placement rejected at $failedAt: $failedReason');
        var failure = 'base X ${baseXOffset} mm / Y ${baseYOffset} mm at '
          + (failedAt == "ready" ? "ready pose" : failedAt) + ': $failedReason';
        // One failure per lateral base offset says why each column of candidates failed.
        if (!reportedBaseX.exists('$baseXOffset')) {
          reportedBaseX.set('$baseXOffset', true);
          failures.push(failure);
        }
      }
      if (reuse != null) {
        if (!fallback) break;
        progress("saved poses or routes could not be reused; searching from scratch with the prepared geometry");
        reuse = null;
        candidateIndex = 0;
        failures = [];
        reportedBaseX = new Map<String, Bool>();
      }
    }
    clearance.space.dispose();
    if (reuse != null)
      throw new ReachReuseFailure("saved poses or routes no longer clear the cell: " + failures.join("; "));
    throw 'No certified $cls layout on its ${height} mm riser after $placementLimit/${candidates.length} design placements '
      + '(tray pitch ${spacing.x} x ${spacing.y} mm)'
      + (failures.length == 0 ? "" : '; candidates: ${failures.join("; ")}');
  }

  static function outsideFront(arm:Manipulator,
      q:Array<Float>,
      data:Array<CellHullObservation>,
      placement:Transform3,
      frontMm:Float):Bool {
    var moving = [for (body in data) if (switch body.owner {
      case Mechanism(_, _) | Held(_, _): true;
      case _: false;
    }) body];
    var links = [for (body in moving) switch body.owner {
      case Mechanism(_, link) | Held(_, link): link;
      case _: throw "Moving hull has no carrier";
    }];
    var poses = arm.linkPoses(q, links);
    for (i in 0...moving.length) {
      var world = placement.compose(poses[i]).compose(moving[i].pose), hull = moving[i].vertices, r = world.rotation();
      for (v in 0...(hull.length / 3).toInt()) {
        var x = hull[3 * v], y = hull[3 * v + 1], z = hull[3 * v + 2];
        var tx = 2.0 * (r.y * z - r.z * y), ty = 2.0 * (r.z * x - r.x * z), tz = 2.0 * (r.x * y - r.y * x);
        if ((world.translation().y + (y + r.w * ty + r.z * tx - r.x * tz)) * 1000 > frontMm) return false;
      }
    }
    return true;
  }

  /** Candidate holding postures along an already certified retreat, nearest the vise first.
   * Orientation is free here: every moving hull must be outside the mill front plane,
   * and the complete native scene/door sweep must clear. The grid only selects candidates;
   * it never replaces a continuous edge certificate. Stop when the visitor accepts one.
   */
  static function visitHoldingPaths(arm:Manipulator,
      entry:Array<Array<Float>>,
      data:Array<CellHullObservation>,
      placement:Transform3,
      frontMm:Float,
      checks:Array<ReachClearanceCheck>,
      visit:ReachHoldingPath->Bool):Void {
    var moving = [for (body in data) if (switch body.owner {
      case Mechanism(_, _) | Held(_, _): true;
      case _: false;
    }) body];
    var links = [for (body in moving) switch body.owner {
      case Mechanism(_, link) | Held(_, link): link;
      case _: throw "Holding geometry lost its carrier";
    }];
    for (offset in 0...entry.length - 1) {
      var edge = entry.length - 2 - offset, from = entry[edge], to = entry[edge + 1];
      for (sample in 0...17) {
        var fraction = 1.0 - sample / 16.0;
        var q = sample == 0 ? to.copy() : sample == 16
          ? from.copy() : [for (joint in 0...from.length) from[joint] + fraction * (to[joint] - from[joint])];
        if (!withinMargins(arm, q)) continue;
        var poses = arm.linkPoses(q, links), outside = true;
        for (index in 0...moving.length) {
          var world = placement.compose(poses[index]).compose(moving[index].pose), hull = moving[index].vertices;
          for (vertex in 0...(hull.length / 3).toInt()) {
            var x = hull[3 * vertex], y = hull[3 * vertex + 1], z = hull[3 * vertex + 2], r = world.rotation();
            // Same operations as transformPoint().y without temporary vectors.
            var tx = 2.0 * (r.y * z - r.z * y), ty = 2.0 * (r.z * x - r.x * z), tz = 2.0 * (r.x * y - r.y * x);
            var worldY = world.translation().y + (y + r.w * ty + r.z * tx - r.x * tz);
            if (worldY * 1000 > frontMm) {
              outside = false;
              break;
            }
          }
          if (!outside) break;
        }
        if (!outside || firstViolation(checks, q) != null) continue;
        var tail = entry.slice(edge + 1);
        if (samePosition(q, tail[0])) tail = tail.slice(1);
        if (tail.length > 0) {
          var outside = entry.slice(0, edge + 1);
          outside.reverse();
          if (outside.length > 0 && samePosition(q, outside[0])) outside = outside.slice(1);
          if (visit({position: q, entry: [q].concat(tail), exterior: [q].concat(outside)})) return;
        }
      }
    }
  }

  /** A production edge owns its certificate, including cross-tool edges. */
  static function certificateKey(request:TendingTransferRequest):String {
    var site = request.site;
    return '${request.role}/${site == null ? "" : TendingPoses.siteName(site)}@${request.tool}@${request.fromTool}'
      + '/${TendingPoses.name(request.from)}>${TendingPoses.name(request.to)}';
  }

  /** The vise end a vise-entry route serves. */
  static function requestSite(request:TendingTransferRequest):TendingSite {
    var site = request.site;
    if (site == null || !TendingPoses.vise(site))
      throw 'A vise-entry route needs its vise end, not ${TendingPoses.name(request.to)}';
    return site;
  }

  /** The vise end a vise approach stands at. */
  static function viseSite(pose:TendingPose):TendingSite return switch pose {
    case At(site, Approach) if (TendingPoses.vise(site)): site;
    case _: throw 'No vise approach: ${TendingPoses.name(pose)}';
  };

  /** The planner states of one tool's route to one vise end. */
  static function viseSpaceKey(site:TendingSite, tool:String):String return TendingPoses.siteName(site) + "@" + tool;

  /** Check actual convex hulls independently of the placement's separating bounds. */
  static function checkFixtureDoorSweep(sweeps:Array<ReachEnvironmentHull>, fixture:Array<ReachEnvironmentHull>):Void {
    var description = new CollisionDescription();
    var doorObjects = [
      for (body in sweeps) description.addFixed(body.id,
        Transform3.identity(),
        CollisionGeometry.Convex(posedVertices(body)),
        0,
        0,
        "prismatic door sweep")
    ];
    var fixtureObjects = [
      for (body in fixture) description.addFixed(body.id,
        Transform3.identity(),
        CollisionGeometry.Convex(posedVertices(body)),
        1,
        0,
        "installed cell fixture hull")
    ];
    for (door in doorObjects) for (part in fixtureObjects)
      description.setObjectRule(door, part, CollisionPairRule.Check, CollisionPairStatus.Checked);
    var world = new NativeCollisionWorld();
    var problem:Null<String> = null;
    {
      defer world.dispose();
      var build = description.build(world);
      var hit = world.violation(new CollisionMargins(2, CollisionClearance.MARGIN));
      if (hit != null) problem = 'Cell fixture intersects the door sweep: '
        + description.objects[build.objectOf(hit.a)].name + "/" + description.objects[build.objectOf(hit.b)].name
        + ' (${hit.distance} m, needs ${hit.required} m)';
    }
    if (problem != null) throw problem;
  }

  /** Keep independent observations posed in the articulation's cell frame. */
  static function environmentBodies(data:Array<ReachEnvironmentHull>,
      inverse:Transform3,
      rootLink:String):Array<CellHullObservation> return [
        for (body in data) CellCollisionSnapshot.observation("machine:" + body.id,
          body.loose ? Loose : Fixture,
          localVertices(body),
          inverse.compose(metricPose(body.frame, body.scale)))
      ];

  static function environmentPart(id:String,
      vertices:Array<Float>,
      frame:AssemblyFrame,
      scale:Float,
      loose:Bool = false):ReachEnvironmentHull return {
        id: id,
        vertices: vertices,
        frame: AssemblyFrames.compose(frame, AssemblyFrames.identity()),
        scale: scale,
        loose: loose
      };

  /** Source hull dimensions are scaled once; no description is flattened back into hulls. */
  static function localVertices(part:ReachEnvironmentHull):Array<Float> return [
    for (value in part.vertices) value * part.scale
  ];

  static function posedVertices(part:ReachEnvironmentHull):Array<Float>
    return robotkit.collision.CollisionClearance.placed(localVertices(part), metricPose(part.frame, part.scale));

  /** Independent CAD observations enter through part(), retaining typed ownership. */
  static function reachSnapshot(data:Array<CellHullObservation>):CellCollisionSnapshot {
    var raw = [for (body in data) if (!(switch body.owner {
      case Fixture | Loose: body.id == body.member;
      case _: false;
    })) body];
    var snapshot = new CellCollisionSnapshot("reach-arm", Transform3.identity(), [], raw);
    for (body in data) switch body.owner {
      case Fixture | Loose if (body.id == body.member):
        var p = body.pose.translation(), q = body.pose.rotation();
        snapshot.part({
          member: body.member,
          frame: {x: p.x, y: p.y, z: p.z, qx: q.x, qy: q.y, qz: q.z, qw: q.w},
          metresPerUnit: 1.0,
          collision: cadbridge.CadCollision.CadPartCollision.Hull(body.vertices),
          owner: body.owner
        });
      case _:
    }
    return snapshot;
  }

  static function metricPose(frame:AssemblyFrame,
      scale:Float):Transform3 return Transform3.from(new Vec3(frame.x * scale, frame.y * scale, frame.z * scale),
    new Quat(frame.qx, frame.qy, frame.qz, frame.qw));

  static function mechanismObservations(converted:cadbridge.AssemblySimulationBridge.AssemblySimulationModel,
      toolMembers:Array<String>):Array<CellHullObservation> {
    var model = robotkit.kinematics.RobotKinematics.compile(converted.model);
    var poses = new kinematicskit.KinematicSnapshot(model);
    poses.evaluate(new kinematicskit.KinematicState(model));
    var captured = new CellCollisionSnapshot("reach-arm", Transform3.identity(), []);
    captured.mechanism("reach-arm",
      converted.model,
      cadbridge.AssemblySimulationBridge.shapes(converted.model),
      [for (link in converted.model.links) poses.bodyPose(model.bodyIndex(link.id))],
      toolMembers);
    return captured.hulls;
  }

  static function toolRecord(tools:Array<materia.project.SceneArtifact.SceneArtifactRobotTool>,
      channel:String):materia.project.SceneArtifact.SceneArtifactRobotTool {
    var selected = [for (tool in tools) if (tool.channel == channel) tool];
    if (selected.length != 1) throw 'Reach needs one physical tool for channel "$channel"';
    return selected[0];
  }

  /** The poses past the outside staging on the doorway route to the vise, ending at a vise approach. */
  static function transitWaypoint(pose:TendingPose):Bool return switch pose {
    case Guide(OutsideStaging): false;
    case Guide(_): true;
    case _: TendingPoses.viseApproach(pose);
  }

  /** Conservatively cover every jaw position from open to contact with this blank.
   * The study freezes process DOFs, so their real closing motion must be in the hull.
   */
  static function sweepGripperClosure(converted:cadbridge.AssemblySimulationBridge.AssemblySimulationModel,
      scene:materia.project.SceneArtifact.SceneArtifactData,
      spec:machinekit.robotics.ParallelGripperSpec,
      tools:Array<materia.project.SceneArtifact.SceneArtifactRobotTool>):Array<robotkit.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape> {
    var definition = scene.assemblyDefinition;
    if (definition == null) throw "Gripper envelope needs the reach assembly";
    var open = new AssemblyState(definition), closed = new AssemblyState(definition);
    var flat = AssemblyDefinitionFlattener.flatten(definition);
    var travel = (spec.maximumPartWidth() - spec.expectedPartWidth) / 2;
    for (tool in tools) {
      var switches = [for (sensor in flat.sensors) if (sensor.id == tool.sensor) sensor];
      if (switches.length != 1 || switches[0].joint == null) throw "Gripper sweep lost its typed jaw switch";
      closed.setJoint(switches[0].joint, travel);
    }
    var result = [for (hull in cadbridge.AssemblySimulationBridge.shapes(converted.model)) {
      var shape = new robotkit.model.CollisionShape(CollisionGeometry.Convex(hull.shape.convexVertices()));
      shape.name = hull.shape.name;
      new robotkit.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape(hull.link, shape);
    }];
    for (hull in result) {
      var delta = AssemblyFrames.compose(AssemblyFrames.inverse(open.worldPose(hull.shape.name)),
        closed.worldPose(hull.shape.name));
      if (Math.abs(delta.x) + Math.abs(delta.y) + Math.abs(delta.z) < 1e-9) continue;
      var carrier = converted.partLinks.get(hull.shape.name);
      if (carrier == null) throw "Gripper envelope lost its physical carrier";
      var metric:AssemblyFrame = {
        x: delta.x * scene.metresPerUnit,
        y: delta.y * scene.metresPerUnit,
        z: delta.z * scene.metresPerUnit,
        qx: delta.qx,
        qy: delta.qy,
        qz: delta.qz,
        qw: delta.qw
      };
      var shift = AssemblyFrames.compose(carrier.offset,
        AssemblyFrames.compose(metric, AssemblyFrames.inverse(carrier.offset)));
      var vertices = switch hull.shape.geometry {
        case Convex(points): points;
        case _: throw "Envelope must be convex";
      };
      var original = vertices.copy();
      for (i in 0...(original.length / 3).toInt()) {
        var point = AssemblyFrames.transformPoint(shift, original[3 * i], original[3 * i + 1], original[3 * i + 2]);
        vertices.push(point.x);
        vertices.push(point.y);
        vertices.push(point.z);
      }
    }
    return result;
  }

  static function transitSpace(arm:Manipulator,
      data:Array<CellHullObservation>,
      reference:Array<Float>,
      payloads:Array<ReachPayload>,
      seatMembers:Array<String>):ReachCachedSpace {
    var snapshot = reachSnapshot(data);
    var scene = snapshot.describe(arm, reference, CollisionClearance.MARGIN);
    processkit.HandlingCollisionPolicy.seatedStock(scene,
      scene.memberObjects([SEATED_STOCK]),
      scene.memberObjects(seatMembers));
    for (payload in payloads) {
      var contacts = scene.contacts(payload.contacts);
      scene.payload(payload.body.id, contacts, CollisionPairRule.Allow, CollisionPairStatus.DeclaredContact, 0.0);
    }
    memory("before collision build: objects=" + scene.description.objects.length
      + " bodyRules=" + scene.description.bodyRules.length + " objectRules=" + scene.description.objectRules.length);
    var build = scene.build(new NativeCollisionWorld());
    memory("after collision build");
    return new ReachCachedSpace(new ManipulatorPlannerSpace(new CollisionPlannerSpace(scene.description, build,
      scene.bodies, scene.margins()),
      arm,
      reference,
      scene.bodies.reference.q));
  }

  static function samePosition(a:Array<Float>, b:Array<Float>):Bool {
    if (a.length != b.length) return false;
    for (joint in 0...a.length) if (a[joint] != b[joint]) return false;
    return true;
  }

  static function jointMargin(arm:Manipulator, q:Array<Float>):Float {
    var margin = 1.0;
    for (i in 0...6) {
      var limit = arm.group.limitsOf(i), span = limit.upper - limit.lower;
      margin = Math.min(margin, Math.min(q[i] - limit.lower, limit.upper - q[i]) / span);
    }
    return margin;
  }

  /** Try the nearest winding first, then each legal single-joint full-turn alternative. Every path is still certified. */
  static function equivalentTurns(arm:Manipulator, q:Array<Float>):Array<Array<Float>> {
    var result = [q.copy()], joints = arm.jointIndices(), period = 2 * Math.PI;
    for (index in 0...q.length) {
      if (arm.robot.joints[joints[index]].type != JointType.Revolute) continue;
      var limit = arm.group.limitsOf(index), margin = MIN_JOINT_MARGIN * (limit.upper - limit.lower);
      for (turn in [-1, 1]) {
        var candidate = q.copy();
        candidate[index] += turn * period;
        if (candidate[index] >= limit.lower + margin && candidate[index] <= limit.upper - margin)
          result.push(candidate);
      }
    }
    return result;
  }

  /** Rank equivalent revolute turns before certifying their actual bounded path. */
  static function preferNearbyTurns(arm:Manipulator, q:Array<Float>, reference:Array<Float>):Void {
    var joints = arm.jointIndices(), period = 2 * Math.PI;
    for (index in 0...q.length) {
      if (arm.robot.joints[joints[index]].type != JointType.Revolute) continue;
      var limit = arm.group.limitsOf(index), span = limit.upper - limit.lower;
      var lower = limit.lower + MIN_JOINT_MARGIN * span;
      var upper = limit.upper - MIN_JOINT_MARGIN * span;
      var first = Math.ceil((lower - q[index]) / period), last = Math.floor((upper - q[index]) / period);
      var selected = q[index], distance = Math.abs(selected - reference[index]);
      for (turn in first...last + 1) {
        var candidate = q[index] + turn * period;
        if (Math.abs(candidate - reference[index]) < distance || selected < lower || selected > upper) {
          selected = candidate;
          distance = Math.abs(candidate - reference[index]);
        }
      }
      q[index] = selected;
    }
  }

  static function withinMargins(arm:Manipulator, q:Array<Float>):Bool
    return jointMargin(arm, q) >= MIN_JOINT_MARGIN && Math.abs(Math.sin(q[4])) >= 0.2;

  /** Endpoints can solve on branches that cannot follow the intervening Cartesian task. */
  static function insertionFailure(arm:Manipulator, from:Array<Float>, to:Array<Float>):Null<String> {
    var solver = new ManipulatorKinematics(arm, 1e-8), tolerance = HandlingPlanRunner.gripperTolerance();
    var line = new PoseLine(new PoseWaypoint(solver.forward(from), tolerance.position, tolerance.orientation),
      new PoseWaypoint(solver.forward(to), tolerance.position, tolerance.orientation),
      OrientationPolicy.Fixed,
      0.1,
      0.08);
    var path = new PosePath(HandlingPlanRunner.FRAME, [line]);
    var pieces = PoseSampling.pieces(line,
      HandlingPlanRunner.CARTESIAN_RESOLUTION,
      HandlingPlanRunner.ANGULAR_RESOLUTION);
    var distances = [for (index in 0...pieces + 1) index == pieces ? path.length() : path.length() * index / pieces];
    var joints = arm.jointIndices(), policy = JointMotionPolicy.mission();
    var velocity = [
      for (index in 0...joints.length) policy.rates(arm.robot.joints[joints[index]].type,
        arm.group.limitsOf(index)).velocity
    ];
    var request = new PathRequest(distances,
      [for (distance in distances) path.poseAt(distance)],
      from,
      tolerance,
      [for (_ in joints) HandlingPlanRunner.MAX_JOINT_JUMP],
      velocity,
      48,
      [for (_ in distances) OrientationPolicy.Fixed]);
    try {
      var curve = new StructuredJointPathPlanner(arm).plan(path, request, true);
      for (q in curve.q) if (!withinMargins(arm, q)) return "Cartesian insertion loses joint or wrist margin";
    } catch (error:Exception) return '$error';
    return null;
  }

  /** View 0 looks straight down; views 1 to 4 tilt by LOOK_TILT about the tool's +X, -X, +Y and -Y. */
  static function lookTilt(view:Int):Quat return switch view {
    case 0: Quat.identity();
    case 1: Quat.fromAxisAngle(new Vec3(1, 0, 0), LOOK_TILT);
    case 2: Quat.fromAxisAngle(new Vec3(1, 0, 0), -LOOK_TILT);
    case 3: Quat.fromAxisAngle(new Vec3(0, 1, 0), LOOK_TILT);
    case 4: Quat.fromAxisAngle(new Vec3(0, 1, 0), -LOOK_TILT);
    case _: throw 'No tending look view $view';
  };

  /**
   * The frame a request's tool offset must reach at tool roll `yaw`: the grasp orientation at its point, or, for a
   * camera look, that orientation tilted and moved back from the aim's centre along its view (+Z) by its distance.
   */
  static function requestFrame(request:TendingReachRequest, grasp:AssemblyFrame, yaw:Float):AssemblyFrame {
    var aim = request.aim;
    if (aim == null) return graspFrame(request.point, grasp, yaw);
    var rotation = Quat.fromAxisAngle(new Vec3(0, 0, 1), yaw)
      .multiply(new Quat(grasp.qx, grasp.qy, grasp.qz, grasp.qw))
      .multiply(aim.tilt);
    var view = rotation.rotate(new Vec3(0, 0, 1));
    return {
      x: aim.centre[0] - view.x * aim.distance,
      y: aim.centre[1] - view.y * aim.distance,
      z: aim.centre[2] - view.z * aim.distance,
      qx: rotation.x,
      qy: rotation.y,
      qz: rotation.z,
      qw: rotation.w
    };
  }

  static function graspFrame(point:Array<Float>, grasp:AssemblyFrame, yaw:Float):AssemblyFrame {
    var roll = Quat.fromAxisAngle(new Vec3(0, 0, 1), yaw);
    var rotation = roll.multiply(new Quat(grasp.qx, grasp.qy, grasp.qz, grasp.qw));
    return {x: point[0], y: point[1], z: point[2], qx: rotation.x, qy: rotation.y, qz: rotation.z, qw: rotation.w};
  }

  /** Resolve the base-flange part frame created by the cell's fixed riser mate. */
  static function mountedBaseFlange(arm:CobotArm, placement:AssemblyFrame):AssemblyFrame {
    var localPoses = arm.solvedPoses();
    var localBase = localPoses.get("baseFlange");
    if (localBase == null) throw "Cobot arm has no solved base flange";
    return AssemblyFrames.compose(placement, localBase);
  }
  static function transform(frame:AssemblyFrame):Transform3 return Transform3.from(new Vec3(frame.x / 1000,
    frame.y / 1000, frame.z / 1000),
    new Quat(frame.qx, frame.qy, frame.qz, frame.qw));
}

private class ReachProfileComplete extends Exception {
  public function new() super("Reach setup probe complete");
}

/** Revalidate/repair by default. `--search` reruns optimization; `--fresh` also resets placement order. */
function main():Void {
  var args = std.process.Environment.arguments();
  #if (haxeon || hl)
  for (arg in args) if (arg.startsWith("--profile-census=")) std.memory.Collector.startCensus(1048576);
  #end
  if (args.indexOf("--profile-search") >= 0) {
    TendingReach.profileSearch();
    return;
  }
  if (args.indexOf("--profile-setup") >= 0) {
    TendingReach.profileSetup();
    return;
  }
  if (args.indexOf("--camera-view-tests") >= 0) TendingCameraView.TendingCameraViewChecks.run();
  else if (args.indexOf("--setup-tests") >= 0) TendingReachSetupChecks.run();
  else if (args.indexOf("--reuse-tests") >= 0) TendingReachReuseChecks.run();
  else if (args.indexOf("--placement-tests") >= 0) TendingReachPlacementChecks.run();
  else if (args.indexOf("--diagnose") >= 0) {
    var inputs = new TendingReachInputs(null, true);
    var result = TendingReach.study(inputs.cell, TendingCyclePlan.bearingBlocks(), null, null, inputs);
    println('Diagnostic study certified ${result.poses.length} poses; certificate was not stored');
  } else if (args.indexOf("--store") >= 0) TendingReach.store(args.indexOf("--fresh") >= 0,
    args.indexOf("--search") >= 0);
  else if (args.indexOf("--check") >= 0) TendingReach.check(args.indexOf("--fresh") >= 0,
    args.indexOf("--search") >= 0);
  else TendingReach.run();
}
