package materia.toolpath.motion;

import materia.spatial.Vec3;
import materia.toolpath.geometry.GeometryOffset;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.ToolpathFrame;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;

/**
  Entry point for executing authored toolpaths on a bound machine. Moves are
  lowered at the machine's controlled point: work origin plus G43 length.
 **/
class ToolpathMotion {
  public static function lower(program:ToolpathProgram, binding:MachineBinding,
      ?wireContexts:Map<Int, WireMotionContext>):ToolpathLoweringResult {
    if (program == null || binding == null) throw "toolpath execution needs a program and a machine binding";
    final machineOps:Array<ToolpathOp> = [];
    final wireBinding = binding.wire;
    if (wireBinding != null) {
      for (setup in program.setups) {
        if (setup.wireFrame != null) wireBinding.validateSet(setup);
      }
    }
    final wireMoves:Map<Int, RuledWirePrimitive> = Map();
    final frame = ToolpathFrame.of(program);
    for (opIndex in 0...program.ops.length) {
      final op = program.ops[opIndex];
      frame.advance(op);
      switch op {
        case Heat(name, Power(_), _, _):
          final heater = binding.heaters.get(name);
          final setupSet = frame.setup.wireSet;
          if (wireBinding != null && heater != null && heater.wires != (setupSet?.count ?? 1))
            throw "Wire heater count differs from the installed wire set";
          machineOps.push(op);
        case Move(kind, Ruled(a, b), feed, tolerance, provenance),
          MachineMove(kind, Ruled(a, b), feed, tolerance, provenance):
          final geometry = PathGeometry.Ruled(a, b);
          if (wireBinding == null)
            throw 'toolpath operation ${provenance.operationId ?? provenance.line}: ruled paths require a wire motion binding';
          final wire = frame.setup.wireFrame;
          if (wire == null || frame.toolLength != 0) throw "Wire motion needs a wire frame and no tool length offset";
          final machineMove = switch op {
            case MachineMove(_, _, _, _, _): true;
            case _: false;
          };
          final origin = machineMove ? Vec3(0, 0, 0) : frame.setup.workOrigin;
          final rapid = kind == Rapid || kind == Link || kind == Retract;
          final rapidFeed = rapid ? wireBinding.rapidFeed(geometry, wire, binding.rapidSpeed) : 0;
          // Wire rapid F is explicit (e.g. Marlin G0), while zero requests
          // the guide rapid limit. Point-machine travel policy is separate.
          final speed = if (rapid)(if (binding.rapidsAtFeed || feed > 0) Math.min(feed, rapidFeed) else rapidFeed)
            else feed;
          wireMoves.set(machineOps.length, RuledWirePrimitive(geometry, wire, origin, speed,
            binding.positionTolerance, binding.orientationTolerance,
            wireContexts?.get(opIndex)));
          machineOps.push(ToolpathOp.Move(kind, geometry, feed, tolerance, provenance));
        case Move(kind, geometry, feed, tolerance, provenance):
          if (wireBinding != null) throw "Wire motion needs paired station geometry";
          machineOps.push(ToolpathOp.Move(kind,
            GeometryOffset.translate(geometry, frame.toMachine()),
            feed,
            tolerance,
            provenance));
        case MachineMove(kind, geometry, feed, tolerance, provenance):
          if (wireBinding != null) throw "Wire motion needs paired station geometry";
          machineOps.push(ToolpathOp.Move(kind, geometry, feed, tolerance, provenance));
        case _:
          machineOps.push(op);
      }
    }
    final travel = binding.travel;
    final violations = travel?.check(program) ?? [];
    if (violations.length > 0) {
      final first = violations[0];
      throw 'toolpath operation ${first.provenance.operationId ?? first.provenance.line}: ${first.message()}';
    }
    return ToolpathLowering(binding).lower(machineOps, wireMoves, wireContexts);
  }
}
