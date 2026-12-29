package materia.toolpath.motion;

import materia.cnc.CncCompiler;
import materia.cnc.CncController;
import materia.cnc.CncDiagnostic.CncSeverity;
import materia.assembly.AssemblyFrames;
import materia.motion.axis.MotionAxisBlueprint;
import materia.motion.program.MotionProgram;
import materia.motion.robot.PlanningLimits;
import materia.process.session.AssemblyRobot;
import materia.process.session.SessionAssemblyPlacement;
import materia.process.session.SessionBuildContext;
import materia.robot.model.Joint;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.model.SteadyLoads;
import nativekit.scene.GeometryData;
import materia.spatial.Vec3;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.ToolpathFrame;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.tool.Tool;

/**
 * Axis-planning, G-code compilation, load-position parking, and cutter-shape
 * helpers for `CncProgramPlayer`.
 */
class CncProgramCompilerSupport {
  internal static function buildAxes(job:CncJob,
      definition:materia.assembly.AssemblyDefinition,
      machineModel:RobotModel,
      placement:SessionAssemblyPlacement,
      metresPerUnit:Float,
      steady:SteadyLoads):{
        axes:Array<MotionAxisBlueprint>,
        start:Array<Float>,
        rapid:Float
      } {
    final axes:Array<MotionAxisBlueprint> = [];
    final start:Array<Float> = [];
    var rapid = 0.0;
    for (id in job.axes) {
      final joint = [for (joint in definition.joints) if (joint.id == id) joint];
      if (joint.length != 1
        || '${joint[0].type}' != "prismatic") {
        throw 'CNC axis "$id" must be a prismatic joint of the machine';
      }
      final limits = joint[0].limits;
      final lower = limits.lower, upper = limits.upper;
      if (lower == null || upper == null) throw 'CNC axis "$id" needs travel limits';
      final initial = placement.joint(id) * metresPerUnit;
      start.push(initial);
      // The axis is as fast as the joints turning with it and their motors allow.
      // Gravity, rail friction and the drives' drag come off what the motors can accelerate with.
      var coupled = machineModel.coupledLimits(id, steady);
      // A constant rapid acceleration must fit the motor's falling torque
      // envelope at every speed up to this rapid, including gravity and drag.
      if (coupled.velocity != null && coupled.velocity > 0)
        coupled = machineModel.coupledLimits(id, steady, false, coupled.velocity);
      if (coupled.velocity == null
        || coupled.maxAcceleration == null || !(coupled.velocity > 0) || !(coupled.maxAcceleration
        > 0)) {
        throw 'CNC axis "$id" needs velocity and acceleration limits, its own or its motors\'';
      }
      rapid = Math.max(rapid, coupled.velocity);
      axes.push(MotionAxisBlueprint(id,
        [id],
        lower * metresPerUnit,
        upper * metresPerUnit,
        coupled.velocity,
        coupled.maxAcceleration,
        {homePosition: initial, jointScales: [1.0], jointOffsets: [-initial]}));
    }
    return {axes: axes, start: start, rapid: rapid};
  }

  internal static function clearanceStocksFor(job:CncJob,
      placement:SessionAssemblyPlacement,
      start:Array<Float>,
      metresPerUnit:Float,
      interfaceManaged:Bool,
      rotary:Null<String>):Array<ClearanceStock> {
    final clearanceStocks:Array<ClearanceStock> = [];
    // Fixed stock has a known machine frame at compile time. Robot-tended blanks move before their CNC cycle;
    // an indexed stock turns under the spindle.
    if (!interfaceManaged && rotary == null) {
      for (source in job.stockSources) {
        final relative = AssemblyFrames.compose(AssemblyFrames.inverse(placement.worldPose(job.spindle)),
          placement.worldPose(source.occurrence));
        final low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
        final high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
        for (x in [source.minimum[0], source.maximum[0]]) {
          for (y in [source.minimum[1], source.maximum[1]]) {
            for (z in [
              source.minimum[2],
              source.maximum[2]
            ]) {
              final point = AssemblyFrames.transformPoint(relative, x / metresPerUnit, y / metresPerUnit,
                z / metresPerUnit);
              final coordinates = [
                point.x * metresPerUnit + start[0],
                point.y * metresPerUnit + start[1],
                point.z * metresPerUnit + start[2]
              ];
              for (axis in 0...3) {
                low[axis] = Math.min(low[axis], coordinates[axis]);
                high[axis] = Math.max(high[axis], coordinates[axis]);
              }
            }
          }
        }
        clearanceStocks.push({minimum: low, maximum: high});
      }
    }
    return clearanceStocks;
  }

  internal static function compileProgram(job:CncJob,
      controller:CncController,
      machine:MachineBinding,
      position:Vec3,
      context:{
        startLoads:Array<Null<materia.robot.model.DriveLoads.AxisLoad>>,
        clearanceStocks:Array<ClearanceStock>,
        rapidDisplacement:Array<Float>,
        interfaceManaged:Bool,
        loadPosition:Array<Float>
      }):{
        compiled:ToolpathProgram,
        program:MotionProgram,
        sourceMap:ToolpathSourceMap,
        kinds:Map<Provenance, MoveKind>
      } {
    final startLoads = context.startLoads;
    final clearanceStocks = context.clearanceStocks;
    final rapidDisplacement = context.rapidDisplacement;
    final interfaceManaged = context.interfaceManaged;
    final loadPosition = context.loadPosition;
    // Homing reports the physical position, which can straddle an authored
    // stop within the nearest-step cell. Canonicalize only the compiler's
    // initial point; retain measured feedback and strict target/travel checks.
    final coordinates = [position.x, position.y, position.z];
    final travel = machine.travel;
    if (travel != null) {
      final lows = [travel.lower.x, travel.lower.y, travel.lower.z];
      final highs = [travel.upper.x, travel.upper.y, travel.upper.z];
      for (index in 0...3) {
        final load = startLoads[index];
        if (load != null) {
          coordinates[index] = load.planningStartAtStop(coordinates[index], lows[index],
            highs[index]);
        }
      }
    }
    final initial = Vec3(coordinates[0], coordinates[1], coordinates[2]);
    final compiled = CncCompiler.compileDetailed(job.source, controller, initial, machine.travel);
    final sourceLines = job.source.split("\n");
    final errors = [for (diagnostic in compiled.diagnostics) if (diagnostic.severity == CncSeverity.Error) {
      var message = diagnostic.toString();
      if (diagnostic.span.line > 0
        && diagnostic.span.line <= sourceLines.length) {
        message += ' [${sourceLines[diagnostic.span.line - 1]}]';
      }
      message;
    }];
    if (errors.length
      > 0) {
      throw 'The machining program from [${position.x}, ${position.y}, ${position.z}] with G54 ${job.workOffset}: ${errors.join("; ")}';
    }
    checkProgramEndFor(compiled.program, interfaceManaged, loadPosition);
    final protectedProgram = RapidClearance.apply(compiled.program,
      clearanceStocks,
      rapidDisplacement,
      job.loadedTool ?? -1);
    final kinds = Map<Provenance, MoveKind>();
    for (op in protectedProgram.ops) {
      switch op {
        case Move(kind, _, _, _, provenance), MachineMove(kind, _, _, _, provenance):
          kinds.set(provenance, kind);
        case _:
      }
    }
    final lowered = ToolpathMotion.lower(protectedProgram, machine);
    final loweredProgram = lowered.program;
    if (loweredProgram
      == null) {
      throw 'The machining program: ${[for (diagnostic in lowered.diagnostics) diagnostic.message].join("; ")}';
    }
    return {
      compiled: compiled.program,
      program: loweredProgram,
      sourceMap: lowered.sourceMap,
      kinds: kinds
    };
  }

  internal static function compileParkingProgram(controller:CncController,
      machine:MachineBinding,
      start:Array<Float>,
      loadPosition:Array<Float>):MotionProgram {
    final parkSource = 'G21 G90 G53 G0 X${machineMillimetres(loadPosition[0])} '
      + 'Y${machineMillimetres(loadPosition[1])} Z${machineMillimetres(loadPosition[2])}\nM2';
    final parked = CncCompiler.compileDetailed(parkSource,
      controller,
      Vec3(start[0], start[1], start[2]),
      machine.travel);
    final parkErrors = [for (diagnostic in parked.diagnostics) if (diagnostic.severity
      == CncSeverity.Error) diagnostic.toString()];
    if (parkErrors.length > 0) throw 'Machine load-position move: ${parkErrors.join("; ")}';
    final loweredPark = ToolpathMotion.lower(parked.program, machine);
    final parkProgram = loweredPark.program;
    if (parkProgram == null) throw "Machine load-position move did not lower";
    return parkProgram;
  }

  /**
   * Geometry of a tool in the spindle for part `toolPart`'s scene object: the tool's profile hung its
   * length below the gauge line, in the part's frame shifted to its preview centre, in metres.
   */
  internal static function toolShapeIn(toolPart:String,
      spindle:String,
      placement:SessionAssemblyPlacement,
      project:SessionBuildContext,
      metresPerUnit:Float):(Tool) -> GeometryData {
    final definition = project.assemblyDefinition();
    final occurrence = definition == null ? [] : [for (item in definition.occurrences) if (item.id == toolPart) item];
    final center = occurrence.length == 1 ? project.assemblyPreviewCenter(occurrence[0].definition) : null;
    if (center == null) throw 'CNC tool part "$toolPart" is not a part of the machine';
    final fromSpindle = AssemblyFrames.compose(AssemblyFrames.inverse(placement.worldPose(toolPart)),
      placement.worldPose(spindle));
    return tool -> CutterGeometry.revolved(tool.profile(), (x, y, z) -> {
      final local = AssemblyFrames.transformPoint(fromSpindle,
        x / metresPerUnit,
        y / metresPerUnit,
        (z - tool.length) / metresPerUnit);
      return [
        (local.x - center[0]) * metresPerUnit,
        (local.y - center[1]) * metresPerUnit,
        (local.z - center[2]) * metresPerUnit
      ];
    }, (x, y, z) -> {
      final turned = AssemblyFrames.transformVector(fromSpindle, x, y, z);
      return [turned.x, turned.y, turned.z];
    });
  }

  internal static function pneumaticDriveFor(robot:AssemblyRobot,
      jointId:String):materia.robot.runtime.RobotRuntimeCylinderDriveBlueprint {
    for (drive in robot.blueprint.cylinderDrives) {
      if (drive.isPneumatic()
        && drive.joint >= 0
        && drive.joint < robot.model.joints.length && robot.model.joints[drive.joint].id == jointId) {
        return drive;
      }
    }
    throw 'Robot-tended CNC machine is missing its pneumatic actuator on joint "$jointId"';
  }

  /** A robot-tended program must end with a G53 move to the job's declared load position. */
  static function checkProgramEndFor(program:ToolpathProgram,
      interfaceManaged:Bool,
      loadPosition:Array<Float>):Void {
    if (!interfaceManaged) return;
    final end = finalMachinePositionFor(program, interfaceManaged);
    for (axis in 0...3) {
      if (Math.abs(end[axis] - loadPosition[axis]) > 1e-9)
        throw 'Robot-tended CNC program ends at $end, not at its load position $loadPosition';
    }
  }

  static function finalMachinePositionFor(program:ToolpathProgram, interfaceManaged:Bool):Array<Float> {
    final frame = ToolpathFrame.of(program);
    var result:Null<Array<Float>> = null;
    var lastWasMachineMove = false;
    for (op in program.ops) {
      frame.advance(op);
      switch op {
        case Move(_, geometry, _, _, _):
          final point = GeometryTools.pointAt(geometry, GeometryTools.length(geometry));
          final offset = frame.toMachine();
          result = [point.x + offset[0], point.y + offset[1], point.z + offset[2]];
          lastWasMachineMove = false;
        case MachineMove(_, geometry, _, _, _):
          final point = GeometryTools.pointAt(geometry, GeometryTools.length(geometry));
          result = [point.x, point.y, point.z];
          lastWasMachineMove = true;
        case _:
      }
    }
    if (result == null) throw "CNC program has no final machine position";
    if (interfaceManaged
      && !lastWasMachineMove) {
      throw "Robot-tended CNC program must end with a G53 move to its load position";
    }
    return result;
  }

  static function machineMillimetres(metres:Float):String return '${(metres * 1000.0).roundTo(6)}';

  /**
   * Every joint the program moves must have something to move it in the simulation: an actuator on it, or one coupled to
   * it (an axis through its screw).
   */
  internal static function requireDriven(model:RobotModel, joints:Array<String>):Void {
    final driven = Map<String, Bool>();
    for (actuator in model.actuators) {
      switch actuator.transmission {
        case SimpleTransmission(id, _, _):
          driven.set(id, true);
      }
    }
    var changed = true;
    while (changed) {
      changed = false;
      for (coupling in model.couplings) {
        final leader:String = coupling.leader;
        final follower:String = coupling.follower;
        if (driven.exists(leader) != driven.exists(follower)) {
          driven.set(leader, true);
          driven.set(follower, true);
          changed = true;
        }
      }
    }
    for (joint in joints) {
      if (!driven.exists(joint)) {
        throw 'The program moves "$joint", which nothing drives in the simulation: give it a motor or cylinder, '
          + 'or run the job as a kinematic preview';
      }
    }
  }

  /**
   * A serial chain of just the machine's axis joints, with their types, axes and limits, for the
   * planner, and each joint's index in the full model, where plans are executed.
   */
  internal static function planningModel(model:RobotModel, axes:Array<String>, steady:SteadyLoads):{
    model:RobotModel,
    indices:Array<Int>
  } {
    final planning = RobotModel(model.name + ".axes");
    var parent = planning.addLink(Link("machine.base"));
    final indices:Array<Int> = [];
    final limits = PlanningLimits.of(model, axes, steady);
    for (slot in 0...axes.length) {
      final id = axes[slot];
      var index = -1;
      for (candidate in 0...model.joints.length) {
        if ('${model.joints[candidate].id}' == id) index = candidate;
      }
      if (index < 0) throw 'CNC axis "$id" is not a joint of the machine';
      final source = model.joints[index];
      final child = planning.addLink(Link(id + ".carriage"));
      final joint = planning.addJoint(Joint(id, source.type, parent, child, source.id));
      joint.axis = source.axis.copy();
      joint.limits = model.coupledLimits(id, steady, false, limits.velocity[slot]);
      indices.push(index);
      parent = child;
    }
    return {model: planning, indices: indices};
  }
}
