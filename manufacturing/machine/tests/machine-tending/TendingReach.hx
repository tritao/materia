import TendingCyclePlan.TendingTransferRequest;
import TendingPoses.TendingPose;
import TendingPoses.TendingSite;
import TendingPoses.TendingStance;
import TendingPoses.TendingTray;
import TendingReachGeometry.ReachPlacementCandidate;
import TendingReachGeometry.ReachProfileComplete;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.MachineAssembly;
import materia.machine.control.DigitalSensor;
import materia.machine.fluid.pneumatic.AirSupply;
import materia.machine.robotics.CobotArm;
import materia.machine.robotics.CobotClass;
import materia.machine.robotics.DualArmGripperTool;
import materia.robot.collision.CollisionClearance;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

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

/** Static reach, with each physical gripper TCP at the vise, tray slots and both sides of the
 * doorway. Mill and blank geometry decide the poses; each gripper supplies its own envelope.
 * MotionKit certifies the actual timed joint paths when it admits the generated moveVia plans.
 */
class TendingReach {
  static inline final MIN_JOINT_MARGIN:Float = TendingReachGeometry.MIN_JOINT_MARGIN;
  /**
   * Design input: the 1.3 m cobot class. The 850 mm class passed the single-gripper study's 15 poses; the
   * dual-gripper tool's handling and camera poses (separate load poses, the jaw sweep, closed-door trays) are certified on this
   * class only, and the smaller classes are not searched again (PLAN MT11/MT12).
   */
  public static final ARM_CLASS:CobotClass = Reach1300;
  /** Design input: the cell's fixed pedestal height, used by every study since the physical-tool clearance study. */
  public static inline final RISER_HEIGHT_MM:Float = 550.0;
  /**
   * Design input: free space between the folded tool and the base flange when the base is set back from the
   * doorway, assumed for hose bends and the wrist's swept corner.
   */
  public static inline final BASE_TOOL_CLEARANCE_MM:Float = 20.0;
  /** Base stand-off behind the door opening that the stored layout certifies, in millimetres; a drift is a layout change. */
  static inline final CERTIFIED_STAND_OFF_MM:Float = 677.0;
  /** The tending gripper: a size-32 parallel gripper with 60 mm fingers and 16 mm of opening travel. */
  static inline final GRIPPER_SIZE:Int = 32;
  static inline final FINGER_LENGTH_MM:Float = 60.0;
  static inline final OPENING_TRAVEL_MM:Float = 16.0;
  /** Assumed replaceable pad width; the pad depth follows the stock face, less clearance at both edges. */
  static inline final FINGER_WIDTH_MM:Float = 6.0;
  /** The camera's distance from a tray's slot plane when it looks: the whole tray and its markers fill its view. */
  public static inline final LOOK_DISTANCE_MM:Float = 350.0;
  public static inline final CALIBRATION_DISTANCE_MM:Float = 430.0;
  /** Tilt of the calibration views: enough turn about two axes for a well-conditioned hand-eye solve. */
  static inline final LOOK_TILT:Float = TendingReachGeometry.LOOK_TILT;
  /** Assumed adapter plate between the tool flange and both gripper bodies. */
  static inline final ADAPTER_THICKNESS_MM:Float = 10.0;
  // Improvements use a smaller search budget after a feasible incumbent is certified.
  public static inline final APPROACH_SEARCH_ITERATIONS:Int = 256;
  /** Assumed fixture placement allowance on each side, beyond collision clearance. */
  public static inline final TRAY_PLACEMENT_ALLOWANCE_MM:Float = 1.0;
  /** Assumed placement allowance beyond the general collision margin for fixed sensor heads. */
  public static inline final PRESENCE_HEAD_MOUNT_ALLOWANCE_MM:Float = 1.0;
  /** Assumed lateral space between each tray base and the mill opening. */
  public static inline final TRAY_MACHINE_EDGE_GAP_MM:Float = 20.0;
  /** Additional space forward of the door for the handling tool and installed tray offsets. */
  public static inline final TRAY_HANDLING_RESERVE_MM:Float = 40.0;

  /** Bounded setup/fallback probe; deliberately rejects a proposal without starting IK or
   * changing any physical input. Never writes the stored certificate. */
  public static function profileSetup():Void {
    TendingReachGeometry.memory("process start");
    final inputs = TendingReachInputs(null, true);
    TendingReachGeometry.memory("reference inputs ready");
    final previous = TendingReachLayout.decode(TendingReachCertificate.JSON).result;
    final firstTray = previous.trays[0];
    previous.trays[0] = {
      id: firstTray.id,
      frame: firstTray.frame,
      slots: firstTray.slots,
      pitchX: firstTray.pitchX,
      pitchY: firstTray.pitchY,
      width: firstTray.width + 1,
      depth: firstTray.depth
    };
    try study(inputs.cell,
      TendingCyclePlan.bearingBlocks(), previous.armPlacement, previous, inputs, true) catch (error:Exception) {
      if (!(error is ReachProfileComplete)) throw error;
      TendingReachGeometry.memory("setup probe complete");
      return;
    }
    throw "Setup probe did not stop before search";
  }

  /** Same reuse/fallback path as store(), but profiling must never publish a certificate. */
  public static function profileSearch():Void {
    TendingReachGeometry.memory("process start");
    final inputs = TendingReachInputs(null, true);
    TendingReachGeometry.memory("reference inputs ready");
    final production = TendingCyclePlan.bearingBlocks();
    final previous = TendingReachLayout.decode(TendingReachCertificate.JSON).result;
    study(inputs.cell, production, previous.armPlacement, previous, inputs, true);
    TendingReachGeometry.memory("search complete");
  }

  /**
   * The pads leave twice the collision margin clear at each edge of the stock face they press. A depth camera hangs
   * beside the grippers to read the trays.
   */
  public static function tendingTool():DualArmGripperTool return DualArmGripperTool(GRIPPER_SIZE,
    BenchMill.STOCK_WIDTH,
    FINGER_LENGTH_MM,
    OPENING_TRAVEL_MM,
    {
      fingerDepth: BenchMill.STOCK_DEPTH - 4 * CollisionClearance.MARGIN * 1000,
      fingerWidth: FINGER_WIDTH_MM,
      adapterThicknessMm: ADAPTER_THICKNESS_MM,
      withCamera: true
    });

  /** Keep the sensor outside the blank edge with the global margin and its mount allowance. */
  public static function presenceHeadOffsetX():Float {
    return -(BenchMill.STOCK_WIDTH
      / 2 + DigitalSensor.BODY_WIDTH / 2 + CollisionClearance.MARGIN * 1000 + PRESENCE_HEAD_MOUNT_ALLOWANCE_MM);
  }

  /** Place the sensor beyond the gripper housing depth, toward the outside edge of its tray row. */
  public static function presenceHeadOffsetY():Float {
    final spec = tendingTool().spec;
    final gripperHalfDepth = Math.max(spec.bodyDepth, spec.fingerDepth) / 2;
    return gripperHalfDepth + DigitalSensor.BODY_DEPTH / 2 + CollisionClearance.MARGIN * 1000;
  }

  /** `slot` is in its tray frame; the sensor sits outward from either row. */
  public static function presenceHeadFrame(slot:AssemblyFrame):AssemblyFrame {
    final outwardY = slot.y < 0 ? -presenceHeadOffsetY() : presenceHeadOffsetY();
    return AssemblyFrames.compose(slot, AssemblyFrames.translation(presenceHeadOffsetX(), outwardY, 10));
  }

  /** Both grippers cover each tray stance, doorway guide, vise stance and camera view. */
  public static function expectedPoseCount(production:TendingCyclePlan):Int {
    final trayStances = 2 * production.rows * production.columns * [Contact, Approach, Clearance].length;
    final guides = TendingPoses.GUIDES.length;
    final viseStances = 2 * [Approach, Contact].length; // Load and unload, each at approach and contact.
    final cameraViews = TendingPoses.CALIBRATION_VIEWS + 2; // Calibration views plus one measurement per tray.
    return 2 * (trayStances + guides + viseStances + cameraViews);
  }

  /** Checks the stored layout against the current cell, with the acceptance numbers the study certified. */
  public static function run():Void {
    final cell = EnclosedBenchMill();
    final production = TendingCyclePlan.bearingBlocks();
    final result = TendingReachLayout.certified(production);
    for (needed in production.transferRequests()) {
      final path = transferPositions(result, needed);
      if (path.length < 2) throw 'Tending production has no complete path to ${TendingPoses.name(needed.to)}';
    }
    if (result.cls != ARM_CLASS || result.riser != RISER_HEIGHT_MM
      || result.poses.length != expectedPoseCount(production) || result.jointMargin < 0.1
      || result.wristSine < 0.2) {
      throw 'Tending reach changed class, riser, pose coverage or margins: '
        + '${result.cls}/${result.riser}/${result.poses.length}, joint=${result.jointMargin}, wrist=${result.wristSine}';
    }
    final viseA = toolPose(result, At(Vise, Contact), DualArmGripperTool.TOOL_CHANNEL_A);
    final viseB = toolPose(result, At(Vise, Contact), DualArmGripperTool.TOOL_CHANNEL_B);
    final infeed = [for (tray in result.trays) if (tray.id == "infeedTray") tray][0];
    if (infeed == null || infeed.slots.length != 6
      || infeed.slots[1].frame.x - infeed.slots[0].frame.x <= BenchMill.STOCK_WIDTH || infeed.slots[3].frame.y
      - infeed.slots[0].frame.y <= BenchMill.STOCK_DEPTH) {
      throw "Reach tray slots overlap their stock footprints";
    }
    var toolPoseDelta = 0.0;
    for (joint in 0...viseA.length) toolPoseDelta = Math.max(toolPoseDelta, Math.abs(viseA[joint] - viseB[joint]));
    if (toolPoseDelta < 0.01) throw "The reach study did not account for the second gripper's TCP offset";
    if (Math.abs(infeed.slots[1].frame.x - infeed.slots[0].frame.x - infeed.pitchX) > 1e-6
      || Math.abs(infeed.slots[3].frame.y - infeed.slots[0].frame.y - infeed.pitchY)
      > 1e-6) {
      throw 'Reach tray slots do not step by their pitch ${infeed.pitchX} x ${infeed.pitchY} mm';
    }
    final baseStandOff = cell.opening.y - result.armPlacement.y;
    if (Math.abs(baseStandOff - CERTIFIED_STAND_OFF_MM)
      > 0.5) {
      throw 'Tending reach moved the base stand-off to $baseStandOff mm from $CERTIFIED_STAND_OFF_MM mm';
    }
    trace('Tending reach: ${result.cls}, ${result.riser} mm riser, ${result.poses.length} poses, '
      + '${baseStandOff} mm base stand-off, '
      + '${result.jointMargin * 100}% joint margin, wrist |sin(q5)| ${result.wristSine}, '
      + 'tray pitch ${infeed.pitchX} x ${infeed.pitchY} mm');
  }

  /** The arm with its pneumatic service, as the study models it. */
  public static function armAssembly(source:CobotArm):MachineAssembly {
    final reachAssembly = MachineAssembly();
    reachAssembly.group("Robot");
    reachAssembly.include("arm", source);
    reachAssembly.addComponent("airSupply", AirSupply(), AssemblyFrames.translation(1200, -500, 0));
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
    final production = TendingCyclePlan.bearingBlocks();
    final inputs = TendingReachInputs(null, true);
    final fingerprint = TendingReachLayout.fingerprint(production, inputs);
    var preferred:Null<AssemblyFrame> = null;
    var previous:Null<TendingReachResult> = null;
    if (!fresh) {
      previous = TendingReachLayout.decode(TendingReachCertificate.JSON).result;
      if (previous.cls == ARM_CLASS && previous.riser == RISER_HEIGHT_MM) preferred = previous.armPlacement;
    }
    final result = study(inputs.cell, production, preferred, search ? null : previous, inputs, true);
    final modules = TendingReachLayout.certificateSources(result, fingerprint);
    var path = certificatePath();
    for (argument in std.process.Environment.arguments()) {
      if (argument.startsWith("--certificate-output=")) {
        path = argument.removePrefix("--certificate-output=");
        if (path == "") throw "--certificate-output needs a file path";
      }
    }
    // The certificate's parts go beside it.
    final parent = std.fs.Path.of(path).parent();
    final directory = parent == null ? "" : parent.toString() + "/";
    for (module in modules) {
      final target = module.module == "TendingReachCertificate" ? path : directory + module.module + ".hx";
      std.fs.Files.writeText(target, module.source).unwrap();
    }
    trace('Stored the tending reach layout in $path ($fingerprint)');
  }

  /** Solves the layout again and fails unless it equals the stored one: the study and its inputs agree. */
  public static function check(fresh:Bool = false, search:Bool = false):Void {
    final production = TendingCyclePlan.bearingBlocks();
    final inputs = TendingReachInputs(null, true);
    final fingerprint = TendingReachLayout.fingerprint(production, inputs);
    final stored = TendingReachLayout.decode(TendingReachCertificate.JSON);
    if (stored.fingerprint
      != fingerprint) {
      throw 'The stored tending reach layout is for other inputs; run `${TendingReachLayout.REGENERATE}`';
    }
    final solved = TendingReachLayout.encode(study(inputs.cell,
      production,
      fresh ? null : stored.result.armPlacement,
      fresh || search ? null : stored.result,
      inputs),
      fingerprint);
    if (solved != TendingReachLayout.encode(stored.result,
      fingerprint)) {
      throw 'The tending reach study no longer reproduces its stored layout; run `${TendingReachLayout.REGENERATE}`';
    }
    trace("The tending reach study reproduces its stored layout");
  }

  static function certificatePath():String {
    var root = std.fs.Files.workingDirectory().toString();
    while (!std.fs.Files.metadata(root + "/manufacturing/machine/tests/machine-tending/TendingReach.hx").isOk()) {
      final parentPath = std.fs.Path.of(root).parent();
      final parent = parentPath?.toString() ?? "";
      if (parent == root
        || parent == "") {
        throw "Could not locate the Materia repository to store the reach layout";
      }
      root = parent;
    }
    return root + "/manufacturing/machine/tests/machine-tending/TendingReachCertificate.hx";
  }

  public static function toolPose(result:TendingReachResult, pose:TendingPose, channel:String):Array<Float> {
    for (checked in result.poses) {
      if (TendingPoses.same(checked.pose, pose)
        && checked.tool == channel) {
        return checked.position;
      }
    }
    throw 'Tending reach has no checked pose "${TendingPoses.name(pose)}" for "$channel"';
  }

  public static function toolYaw(result:TendingReachResult, pose:TendingPose, channel:String):Float {
    for (checked in result.poses) {
      if (TendingPoses.same(checked.pose, pose)
        && checked.tool == channel) {
        return checked.toolYaw;
      }
    }
    throw 'Tending reach has no checked orientation "${TendingPoses.name(pose)}" for "$channel"';
  }

  /** The certified joint path of one production route. */
  public static function transferPositions(result:TendingReachResult,
      request:TendingTransferRequest):Array<Array<Float>> {
    for (path in result.transfers) {
      if (TendingCyclePlan.sameRequest(path.request, request))
        return [for (position in path.positions) position.copy()];
    }
    throw 'No certified tending ${request.role} transfer from ${TendingPoses.name(request.from)} to '
      + '${TendingPoses.name(request.to)} with ${request.tool}';
  }

  /** The infeed tray carries markers 0 to 3 and the outfeed tray 4 to 7, so a camera tells them apart. */
  public static function trayFor(production:TendingCyclePlan, spacing:{x:Float, y:Float}, infeed:Bool):PartTray
    return PartTray(production.rows,
      production.columns,
      BenchMill.STOCK_WIDTH,
      BenchMill.STOCK_DEPTH,
      spacing.x,
      spacing.y,
      {firstMarkerId: infeed ? 0 : 4});

  static function prioritizePlacement(candidates:Array<ReachPlacementCandidate>,
      p:Null<AssemblyFrame>,
      d4:Float,
      baseY:Float,
      nearest:Bool = false):Bool
    return TendingReachGeometry.prioritizePlacement(candidates, p, d4, baseY, nearest);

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
    final searchStarted = std.time.Clock.unixTime();
    function progress(message:String):Void {
      println('Reach search (${Math.round(std.time.Clock.unixTime() - searchStarted)} s): $message');
      _ = std.io.Stdio.stdout().flush();
    }
    progress("building geometry and collision states");
    TendingReachGeometry.memory("study entry");
    if (!cell.includesWorkpiece) {
      return study(EnclosedBenchMill(),
        production,
        preferredPlacement,
        reuse,
        null,
        fallback);
    }
    if (inputs == null) inputs = TendingReachInputs(cell);
    if (inputs.cell != cell) throw "Reach inputs belong to another cell";
    final ctx = TendingReachSceneSetup.prepare(cell, production, inputs, preferredPlacement, progress);
    return TendingReachSolver.solve(ctx, reuse, fallback, progress);
  }
}

/** Revalidate/repair by default. `--search` reruns optimization; `--fresh` also resets placement order. */
function main():Void {
  var args = std.process.Environment.arguments();
  #if (haxeon || hl)
  for (arg in args) {
    if (arg.startsWith("--profile-census=")) std.memory.Collector.startCensus(1048576);
  }
  #end
  if (args.contains("--profile-search")) {
    TendingReach.profileSearch();
    return;
  }
  if (args.contains("--profile-setup")) {
    TendingReach.profileSetup();
    return;
  }
  if (args.contains("--camera-view-tests")) TendingCameraView.TendingCameraViewChecks.run();
  else if (args.contains("--setup-tests")) TendingReachSetupChecks.run();
  else if (args.contains("--reuse-tests")) TendingReachReuseChecks.run();
  else if (args.contains("--placement-tests")) TendingReachPlacementChecks.run();
  else if (args.contains("--diagnose")) {
    final inputs = TendingReachInputs(null, true);
    final result = TendingReach.study(inputs.cell, TendingCyclePlan.bearingBlocks(), null, null, inputs);
    println('Diagnostic study certified ${result.poses.length} poses; certificate was not stored');
  } else if (args.contains("--store")) {
    TendingReach.store(args.contains("--fresh"),
      args.contains("--search"));
  }
  else if (args.contains("--check")) {
    TendingReach.check(args.contains("--fresh"),
      args.contains("--search"));
  }
  else {
    TendingReach.run();
  }
}
