package materia.toolpath.motion;

import materia.motion.kinematics.KinematicsSolver;
import materia.motion.robot.AxisKinematics;
import materia.motion.robot.CompiledProgram;
import materia.motion.robot.MotionSystemBlueprint;
import materia.motion.robot.ProgramCompiler;
import materia.motion.robot.StartTolerances;
import materia.motion.robot.WireAxisKinematics;
import materia.motion.trajectory.ValidationLimits;
import materia.spatial.Vec3;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.TravelEnvelope;
import std.Int64;

/** The exact lowering and owned plans that passed compilation and domain checks. */
typedef ToolpathCompilation = {
  var program:materia.motion.program.MotionProgram;
  var sourceMap:ToolpathSourceMap;
  var compiled:CompiledProgram;
}

/** Binds authored point or ruled programs to a machine's physical joints. */
class ToolpathMotionBinding {
  public final solver:KinematicsSolver;
  public final compiler:ProgramCompiler;

  static function statedJerk(bound:materia.robot.model.JointLimits, id:String):Float {
    if (bound.maxJerk == null) throw 'CNC joint "$id" needs a stated drive jerk ceiling and source';
    return bound.requireJerk();
  }

  static function reachesDrive(model:materia.robot.model.RobotModel, id:String):Bool {
    final reached = [id];
    var next = 0;
    while (next < reached.length) {
      final current = reached[next++];
      for (actuator in model.actuators) {
        switch actuator.transmission {
          case SimpleTransmission(target, _, _):
            if (target == current) return true;
        }
      }
      for (coupling in model.couplings) {
        if (coupling.leader == current
          && !reached.contains(coupling.follower)) {
          reached.push(coupling.follower);
        }
      }
    }
    return false;
  }

  /**
    `heldJoints` are joints the XYZ axes do not move and this binding does not plan (a printer's extruder
    and the motor that turns it): they hold their position.
   **/
  public function new(public final machine:MachineBinding,
      public final blueprint:MotionSystemBlueprint,
      ?modelRevision:Int64,
      ?calibrationRevision:Int64,
      ?heldJoints:Array<String>,
      ?timing:materia.motion.planner.PathTimingBackend) {
    if (machine == null || blueprint == null) throw "CNC binding needs a machine and motion-system blueprint";
    final wire = machine.wire;
    var chosen:KinematicsSolver;
    var axes:Array<materia.motion.axis.MotionAxis>;
    if (wire == null) {
      final point = AxisKinematics(blueprint, machine.xAxisId, machine.yAxisId, machine.zAxisId);
      chosen = point;
      axes = [point.x, point.y, point.z];
    } else {
      final towers = WireAxisKinematics(blueprint, wire.kinematics, wire.axisIds);
      chosen = towers;
      axes = towers.axes;
    }
    solver = chosen;
    final count = solver.jointCount();
    final envelopeLower:Array<Float> = [];
    final envelopeUpper:Array<Float> = [];
    for (axis in axes) {
      var low = axis.lowerLimit;
      var high = axis.upperLimit;
      final zero = [for (_ in 0...count) 0.0];
      final one = zero.copy();
      axis.writeLogicalPosition(zero, 0.0);
      axis.writeLogicalPosition(one, 1.0);
      for (joint in axis.jointIndices) {
        final bounds = blueprint.model.joints[joint].limits;
        final scale = one[joint] - zero[joint];
        if (bounds.lower < bounds.upper && Math.abs(scale) > 1e-12) {
          final a = (bounds.lower - zero[joint]) / scale;
          final b = (bounds.upper - zero[joint]) / scale;
          low = Math.max(low, Math.min(a, b));
          high = Math.min(high, Math.max(a, b));
        }
      }
      envelopeLower.push(low);
      envelopeUpper.push(high);
    }
    final travel = machine.travel;
    if (travel != null) {
      for (axis in 0...3) {
        final lower = [travel.lower.x, travel.lower.y, travel.lower.z];
        final upper = [travel.upper.x, travel.upper.y, travel.upper.z];
        envelopeLower[axis] = Math.max(envelopeLower[axis], lower[axis]);
        envelopeUpper[axis] = Math.min(envelopeUpper[axis], upper[axis]);
      }
    }
    if (wire == null) {
      machine.setTravel(TravelEnvelope(Vec3(envelopeLower[0], envelopeLower[1], envelopeLower[2]),
        Vec3(envelopeUpper[0], envelopeUpper[1], envelopeUpper[2])));
      // A corner is taken in the XY plane, where the weaker of the two axes bounds the acceleration along any direction.
      machine.setCornerAcceleration(Math.min(axes[0].maxAcceleration, axes[1].maxAcceleration));
    } else {
      final wireLower = wire.lower;
      final wireUpper = wire.upper;
      if (wireLower != null && wireUpper != null) {
        for (i in 0...4) {
          envelopeLower[i] = Math.max(envelopeLower[i], wireLower[i]);
          envelopeUpper[i] = Math.min(envelopeUpper[i], wireUpper[i]);
        }
      }
      wire.setTravel(envelopeLower, envelopeUpper);
    }
    final limits = ValidationLimits(count,
      modelRevision ?? Int64.ofInt(blueprint.runtime.revision),
      calibrationRevision ?? Int64.ofInt(blueprint.runtime.calibrationRevision));
    if (blueprint.runtime.clockAdmission != null) {
      final admission = blueprint.runtime.clockAdmission;
      admission.validateCoordinates([for (joint in blueprint.model.joints) joint.id]);
      limits.admitClockSteps(admission);
    }
    final velocity = [for (_ in 0...count) 0.0];
    final acceleration = [for (_ in 0...count) 0.0];
    final jerk = [for (_ in 0...count) 0.0];
    final sources = [for (_ in 0...count) ""];
    final jump = [for (_ in 0...count) 0.1];
    for (axis in axes) {
      if (axis.maxVelocity <= 0.0
        || axis.maxAcceleration <= 0.0) {
        throw 'CNC axis "${axis.id}" needs velocity and acceleration limits';
      }
      for (entry in 0...axis.jointIndices.length) {
        final joint = axis.jointIndices[entry];
        final scale = Math.abs(axis.jointScale(entry));
        velocity[joint] = axis.maxVelocity * scale;
        acceleration[joint] = axis.maxAcceleration * scale;
        // Every coupled motor is retained as its own certified row below.
        // Avoid allocating its jerk a second time through an independent-axis box.
        final drive = blueprint.model.coupledLimits(blueprint.model.joints[joint].id, null, true);
        jerk[joint] = statedJerk(drive, blueprint.model.joints[joint].id);
        sources[joint] = drive.jerkSource;
        jump[joint] = Math.max(0.1, 0.1 * scale);
      }
    }
    // The extruder: a joint the XYZ axes do not move, driven by distance along the path. Its limits are the
    // drive's (its motor through the gears); the melt-rate limit is applied to the speed of the moves that feed it.
    final printer = machine.printer;
    var advanceJoint = -1;
    var driveVelocity = 0.0;
    var driveAcceleration = 0.0;
    var driveJerk = 0.0;
    if (printer != null) {
      var extruder = -1;
      for (joint in 0...count) {
        if (blueprint.model.joints[joint].id == printer.extruderJoint) extruder = joint;
      }
      if (extruder < 0) throw 'Printer extruder joint "${printer.extruderJoint}" is not in the machine';
      // A planning model of the axes alone holds the drive's limits on the joint; the full machine derives them.
      final own = blueprint.model.joints[extruder].limits;
      final drive = (own.velocity != null
        && own.maxAcceleration != null
        && own.maxJerk != null) ? own : blueprint.model.coupledLimits(printer.extruderJoint,
        materia.robot.model.SteadyLoads());
      velocity[extruder] = drive.requireVelocity();
      acceleration[extruder] = drive.requireAcceleration();
      final advance = materia.motion.robot.PressureAdvanceLimits.planning(velocity[extruder],
        acceleration[extruder],
        statedJerk(drive, printer.extruderJoint),
        printer.pressureAdvance,
        printer.pressureAdvanceWindow);
      if (printer.pressureAdvance > 0.0) {
        advanceJoint = extruder;
        driveVelocity = velocity[extruder];
        driveAcceleration = acceleration[extruder];
        driveJerk = statedJerk(drive, printer.extruderJoint);
      }
      velocity[extruder] = advance.velocity;
      acceleration[extruder] = advance.acceleration;
      jerk[extruder] = advance.jerk;
      sources[extruder] = drive.jerkSource + (printer.pressureAdvance > 0.0 ? "; pressure-advance V/A/J reserve, lead "
        + printer.pressureAdvance + ", window " + printer.pressureAdvanceWindow : "");
      jump[extruder] = 0.1;
      printer.bind(extruder);
    }
    // Explicit auxiliary positioning (hob swivel and additive table phase) needs installed limits,
    // while the process spindle remains outside position planning.
    for (id in machine.auxiliaryJoints) {
      final joint = [for (j in blueprint.model.joints) j.id].indexOf(id);
      if (joint < 0 || id == machine.spindleJointId || velocity[joint] > 0) continue;
      if (heldJoints != null && heldJoints.contains(id) && !machine.gearFollowers.contains(id)) continue;
      final own = blueprint.model.coupledLimits(id, materia.robot.model.SteadyLoads());
      if (own.velocity == null || own.maxAcceleration == null) continue;
      velocity[joint] = own.requireVelocity();
      acceleration[joint] = own.requireAcceleration();
      jerk[joint] = statedJerk(own, id);
      sources[joint] = own.jerkSource;
      jump[joint] = 0.1;
    }
    // A joint that follows several axes (a CoreXY motor's pulley) belongs to none, and the plan times it as a column of
    // its own. It moves at most as fast as its terms add up to when the axes run at their limits, and no faster than its
    // own drive allows: the motor's rate bounds the axes through it (on a CoreXY a diagonal turns one motor at the sum of
    // what both axes ask, which is why the axes' limits are shares of the motors', see `RobotModel.coupledLimits`).
    // Its acceleration is the sum alone: the drive's torque limit is the plan check's, since a pulley's own inertia says
    // nothing of the carriage its belt moves.
    final ids = [for (joint in blueprint.model.joints) joint.id];
    final projection = materia.motion.robot.CouplingProjection.of([for (coupling in blueprint.model.couplings) {
      leader: ids.indexOf(coupling.leader),
      follower: ids.indexOf(coupling.follower), ratio: coupling.ratio, offset: coupling.offset
    }], count);
    final derivedLimits = [for (_ in 0...count) false];
    final geometricJerk = [for (_ in 0...count) false];
    for (joint in projection.followers) {
      if (velocity[joint] <= 0.0) {
        final terms = projection.termsOf(joint);
        var ready = true;
        for (term in terms) {
          if (velocity[term.leader] <= 0.0) ready = false;
        }
        if (!ready) continue;
        derivedLimits[joint] = true;
        velocity[joint] = 0.0;
        acceleration[joint] = 0.0;
        jerk[joint] = 0.0;
        jump[joint] = 0.0;
        for (term in terms) {
          final scale = Math.abs(term.ratio);
          velocity[joint] += scale * velocity[term.leader];
          acceleration[joint] += scale * acceleration[term.leader];
          jump[joint] += scale * jump[term.leader];
        }
        final physical = blueprint.model.coupledLimits(ids[joint], null, true);
        // A sum of axis requests is not a drive jerk rating, especially for CoreXY.
        if (physical.maxJerk != null || reachesDrive(blueprint.model, ids[joint])) {
          jerk[joint] = statedJerk(physical, ids[joint]);
          sources[joint] = physical.jerkSource;
        } else {
          // Passive idlers have no independent drive ceiling. This finite
          // certificate bound follows the exact authored coupling identity.
          geometricJerk[joint] = true;
          for (term in terms) jerk[joint] += Math.abs(term.ratio) * jerk[term.leader];
          sources[joint] =
            'Passive joint "${ids[joint]}": derivative of the exact coupling identity, bounded by stated leader jerks';
        }
        final own = physical.velocity;
        if (own != null && own > 0.0) velocity[joint] = Math.min(velocity[joint], own);
      }
    }
    // Timing reserves belong to the unadvanced path. Certify the executed trajectory against the drive's actual
    // capacity, including followers after the advance has been projected onto them.
    final certifiedVelocity = velocity.copy();
    final certifiedAcceleration = acceleration.copy();
    final certifiedJerk = jerk.copy();
    if (advanceJoint >= 0) {
      certifiedVelocity[advanceJoint] = driveVelocity;
      certifiedAcceleration[advanceJoint] = driveAcceleration;
      certifiedJerk[advanceJoint] = driveJerk;
      final affected = [for (joint in 0...count) joint == advanceJoint];
      for (joint in projection.followers) {
        final terms = projection.termsOf(joint);
        var advanced = false;
        for (term in terms) {
          if (affected[term.leader]) advanced = true;
        }
        if (!advanced) continue;
        affected[joint] = true;
        // A follower already bound to an axis keeps that axis's explicit limits.
        if (!derivedLimits[joint]) continue;
        var v = 0.0;
        var a = 0.0;
        for (term in terms) {
          v += Math.abs(term.ratio) * certifiedVelocity[term.leader];
          a += Math.abs(term.ratio) * certifiedAcceleration[term.leader];
        }
        final own = blueprint.model.coupledLimits(ids[joint], null, true).velocity;
        certifiedVelocity[joint] = own != null && own > 0.0 ? Math.min(v, own) : v;
        certifiedAcceleration[joint] = a;
        if (geometricJerk[joint]) {
          certifiedJerk[joint] = 0.0;
          for (term in terms) certifiedJerk[joint] += Math.abs(term.ratio) * certifiedJerk[term.leader];
        }
      }
    }
    for (joint in 0...count) {
      if (velocity[joint] <= 0.0 || acceleration[joint] <= 0.0) {
        if (blueprint.model.joints[joint].type != materia.robot.model.JointType.Fixed
          && (heldJoints == null || !heldJoints.contains(blueprint.model.joints[joint].id))) {
          throw 'CNC joint $joint is not bound to a machine axis';
        }
        // Assembly root and mounting joints remain stationary, but native
        // trajectory validation still needs finite positive limit arrays.
        velocity[joint] = 1.0;
        acceleration[joint] = 1.0;
        jerk[joint] = 1.0;
        certifiedJerk[joint] = 1.0;
        sources[joint] = "Structurally held joint: all derivatives identically zero; finite certificate bound 1";
        certifiedVelocity[joint] = velocity[joint];
        certifiedAcceleration[joint] = acceleration[joint];
      }
      final bounds = blueprint.model.joints[joint].limits;
      var lower = bounds.lower;
      var upper = bounds.upper;
      var bounded = lower < upper;
      if (wire != null) {
        for (i in 0...axes.length) {
          final slot = axes[i].jointIndices.indexOf(joint);
          if (slot < 0) continue;
          final a = axes[i].jointOffset(slot) + axes[i].jointScale(slot) * envelopeLower[i];
          final b = axes[i].jointOffset(slot) + axes[i].jointScale(slot) * envelopeUpper[i];
          lower = bounded ? Math.max(lower, Math.min(a, b)) : Math.min(a, b);
          upper = bounded ? Math.min(upper, Math.max(a, b)) : Math.max(a, b);
          bounded = true;
        }
      }
      if (bounded) limits.position(joint, lower, upper);
      limits.velocity(joint, certifiedVelocity[joint]);
      limits.acceleration(joint, certifiedAcceleration[joint]);
      limits.jerk(joint, certifiedJerk[joint]);
    }
    final startPositionTolerance = [for (_ in 0...count) machine.positionTolerance];
    if (wire != null) {
      final map = solver.affineMap();
      if (map == null) throw "Wire binding needs an affine station map";
      for (joint in 0...count) {
        var scale = 0.0;
        for (column in map.columns) scale += Math.abs(column[joint]);
        startPositionTolerance[joint] = Math.max(1e-9, machine.positionTolerance * scale);
      }
    }
    final startTolerances = StartTolerances(startPositionTolerance,
      [for (joint in 0...count) acceleration[joint] * blueprint.fixedTimestepSeconds],
      [for (joint in 0...count) jerk[joint] * blueprint.fixedTimestepSeconds]);
    compiler = ProgramCompiler(solver,
      limits,
      machine.frameId,
      {
        maxVelocity: velocity,
        maxAcceleration: acceleration,
        maxJerk: jerk,
        jerkProvenance: sources,
        startTolerances: startTolerances
      },
      {
        timing: timing,
        cartesianResolution: 0.002,
        maxJointJump: 0.1,
        positionTolerance: machine.positionTolerance,
        orientationTolerance: machine.orientationTolerance,
        perJointMaxJump: jump,
        jointIds: [for (joint in blueprint.model.joints) joint.id],
        couplings: blueprint.model.couplings,
        controllerPeriodSeconds: blueprint.fixedTimestepSeconds
      });
    machine.setBlendContinuity(compiler.timing.boundsJerk() ? Curvature : Tangent);
    // Rounded corners, like a sliced curve, lower to thousands of segments a second, more than the robot's queue or a
    // device's link takes: runs of them are merged into one quintic each where it follows them closely, up to the
    // robot owner's period.
    if (printer != null || wire != null) compiler.mergeSegmentsSeconds = blueprint.ownerPeriodSeconds();
    if (printer != null) {
      compiler.pressureAdvance = printer.pressureAdvance;
      compiler.pressureAdvanceWindow = printer.pressureAdvanceWindow;
      // The axes with a shaper have their motion convolved with it; the other joints are delayed to keep in step.
      final shapers:Array<Null<materia.motion.trajectory.InputShaper>> = [for (_ in 0...count) null];
      var any = false;
      for (axis in axes) {
        final shaper = printer.shapers.get(axis.id);
        if (shaper == null) continue;
        any = true;
        for (joint in axis.jointIndices) shapers[joint] = shaper;
      }
      if (any) compiler.shapeJoints(shapers);
    }
  }

  public function compile(program:ToolpathProgram, initialJoints:Array<Float>, firstPlanId:Int64):CompiledProgram
    return compileDetailed(program, initialJoints, firstPlanId).compiled;

  public function compileDetailed(program:ToolpathProgram, initialJoints:Array<Float>,
      firstPlanId:Int64):ToolpathCompilation {
    final contexts = machine.wire == null ? null : WireProcessChecks.inspect(program, machine);
    final lowered = ToolpathMotion.lower(program, machine, contexts);
    final loweredProgram = lowered.program;
    if (loweredProgram == null) throw "toolpath has no executable motion";
    var compiled:CompiledProgram;
    try compiled = compiler.compile(loweredProgram, initialJoints, firstPlanId) catch (error:Exception) {
      final message = '$error';
      final split = message.splitOnce("Motion program op ");
      if (machine.wire != null && split != null) {
        final index = parseLeadingInt(split.after);
        if (index != null) {
          final source = lowered.sourceMap.provenanceAt(index, 0);
          if (source != null) {
            throw WireProcessError("WIRE_PLANNING", source,
              "Planning failed in the motion group beginning here: " + message);
          }
        }
      }
      throw error;
    }
    final wire = machine.wire;
    if (wire != null) {
      try {
        final process = wire.process;
        final wireSolver = solver as? WireAxisKinematics
          ?? throw Exception("Wire motion binding requires WireAxisKinematics");
        WireTrajectoryChecks.validate(compiled, wireSolver, wire, lowered.sourceMap,
          process?.maxDepth ?? 24, process?.maxCells ?? 100000);
        if (process != null) {
          WireCompiledClearance.validate(compiled, wireSolver, wire, lowered.sourceMap,
            initialJoints);
        }
      } catch (error:Exception) {
        compiled.dispose();
        throw error;
      }
    }
    return {program: loweredProgram, sourceMap: lowered.sourceMap, compiled: compiled};
  }

  static function parseLeadingInt(text:String):Null<Int> {
    var value = 0;
    var digits = 0;
    for (code in text.codePoints()) {
      if (code < 48 || code > 57) break;
      value = value * 10 + (code - 48);
      digits++;
    }
    return digits > 0 ? value : null;
  }
}
