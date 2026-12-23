package toolpathkit.motion;

import spatialkit.Vec3;
import toolpathkit.geometry.GeometryOffset;
import toolpathkit.geometry.PathGeometry;
import toolpathkit.path.ToolpathFrame;
import toolpathkit.path.ToolpathOp;
import toolpathkit.path.ToolpathProgram;

/**
  Entry point for executing authored toolpaths on a bound machine. Moves are
  lowered at the machine's controlled point: work origin plus G43 length.
**/
class ToolpathMotion {
  public static function lower(program:ToolpathProgram, binding:MachineBinding,
      ?wireContexts:Map<Int, WireMotionContext>):ToolpathLoweringResult {
    if (program == null || binding == null) throw "toolpath execution needs a program and a machine binding";
    var machineOps:Array<ToolpathOp> = [];
    var wireBinding = binding.wire;
    if (wireBinding != null) for (setup in program.setups) if (setup.wireFrame != null) wireBinding.validateSet(setup);
    var wireMoves:Map<Int, RuledWirePrimitive> = new Map();
    var frame = ToolpathFrame.of(program);
    for (opIndex in 0...program.ops.length) {
      var op = program.ops[opIndex];
      frame.advance(op);
      switch op {
        case Heat(name, Power(_), _, _):
          var heater = binding.heaters.get(name);
          var setupSet = frame.setup.wireSet;
          if (wireBinding != null && heater != null && heater.wires != (setupSet == null ? 1 : setupSet.count))
            throw "Wire heater count differs from the installed wire set";
          machineOps.push(op);
        case Move(kind, Ruled(a, b), feed, tolerance, provenance),
          MachineMove(kind, Ruled(a, b), feed, tolerance, provenance):
          var geometry = PathGeometry.Ruled(a, b);
          if (wireBinding == null)
            throw 'toolpath operation ${provenance.operationId == null ? provenance.line : provenance.operationId}: ruled paths require a wire motion binding';
          var wire = frame.setup.wireFrame;
          if (wire == null || frame.toolLength != 0) throw "Wire motion needs a wire frame and no tool length offset";
          var machineMove = switch op {
            case MachineMove(_, _, _, _, _): true;
            case _: false;
          };
          var origin = machineMove ? new Vec3(0, 0, 0) : frame.setup.workOrigin;
          var rapid = kind == Rapid || kind == Link || kind == Retract;
          var rapidFeed = rapid ? wireBinding.rapidFeed(geometry, wire, binding.rapidSpeed) : 0;
          // Wire rapid F is explicit (e.g. Marlin G0), while zero requests
          // the guide rapid limit. Point-machine travel policy is separate.
          var speed = rapid ? ((binding.rapidsAtFeed || feed > 0) ? Math.min(feed, rapidFeed) : rapidFeed) : feed;
          wireMoves.set(machineOps.length, new RuledWirePrimitive(geometry, wire, origin, speed,
            binding.positionTolerance, binding.orientationTolerance,
            wireContexts == null ? null : wireContexts.get(opIndex)));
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
    var travel = binding.travel;
    var violations = travel == null ? [] : travel.check(program);
    if (violations.length > 0) {
      var first = violations[0];
      throw 'toolpath operation ${first.provenance.operationId == null ? first.provenance.line : first.provenance.operationId}: ${first.message()}';
    }
    return new ToolpathLowering(binding).lower(machineOps, wireMoves, wireContexts);
  }
}
