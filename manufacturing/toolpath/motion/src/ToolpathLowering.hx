package materia.toolpath.motion;

import materia.motion.MotionOptions;
import materia.motion.event.EventValue;
import materia.motion.event.PathEvent;
import materia.motion.path.ArcSegment;
import materia.motion.path.CircularPlane;
import materia.motion.path.CircularSegment;
import materia.motion.path.CornerBlender;
import materia.motion.path.DistanceDrive;
import materia.motion.path.DistanceDrive.DriveInterval;
import materia.motion.path.GeometricPath;
import materia.motion.path.LineSegment;
import materia.motion.path.PathPoint;
import materia.motion.path.PathPrimitive;
import materia.motion.path.PoseGeometry;
import materia.motion.path.PosePath;
import materia.motion.path.PosePrimitive;
import materia.motion.program.Blend;
import materia.motion.program.InputPredicate;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.program.MoveTarget;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.ToolpathOp;

private typedef PendingOutputEvent = {
  var boundary:Int;
  var channel:String;
  var value:EventValue;
  var span:Provenance;
  var wire:Null<WireMotionContext>;
}

/** Converts plain CNC operations to MotionKit paths, barriers, and source map. */
class ToolpathLowering {
  var motionOps:Array<MotionOp> = [];
  var sourceMap:ToolpathSourceMap = ToolpathSourceMap();
  var diagnostics:Array<ToolpathDiagnostic> = [];
  var pending:Array<PathPrimitive> = [];
  var pendingWire:Array<RuledWirePrimitive> = [];
  var wireSpans:Array<Provenance> = [];
  var wireTolerances:Array<Float> = [];
  var pendingSpans:Array<Provenance> = [];
  var pendingTolerances:Array<Float> = [];
  var pendingSpeeds:Array<Float> = [];
  /** Radians of the extruder per metre of each pending move: zero for travels and unfed moves. */
  var pendingRates:Array<Float> = [];
  /** The cross-section of the bead in force (`Deposit`), 0 when none. */
  var bead:Float = 0.0;
  var pendingEvents:Array<PendingOutputEvent> = [];
  var queuedEvents:Array<PendingOutputEvent> = [];
  var pendingBlend:Float = 0.0;
  var spindleOn:Bool = false;
  var activeWireContext:Null<WireMotionContext> = null;
  var spindleRpm:Float = 0;
  var gearRatios:Map<String, Float> = Map();
  var revolutionFeed:Float = 0;
  var revolutionMaster:String = "";
  var revolutionAxis:String = "";
  var stops:Map<String, Int> = Map();

  public function new(public final machine:MachineBinding) {}

  public function tryLower(ops:Array<ToolpathOp>, ?wireMoves:Map<Int, RuledWirePrimitive>,
      ?wireContexts:Map<Int, WireMotionContext>):Result<ToolpathLoweringResult, ToolpathLoweringError> {
    for (opIndex in 0...ops.length) {
      switch ops[opIndex] {
        case Move(_, Ruled(_, _), _, _, _):
          final wireMove = wireMoves?.get(opIndex);
          if (machine.wire == null || wireMove == null)
            return Err(MissingWireBinding("Ruled paths need a projected wire motion binding"));
        case MachineMove(_, _, _, _, _):
          return Err(UnprojectedMachineMove("machine moves must be projected before lowering"));
        case _:
      }
    }
    try {
      return Ok(lower(ops, wireMoves, wireContexts));
    } catch (error:Exception) {
      return Err(InvalidInput(error.message));
    }
  }

  public function lower(ops:Array<ToolpathOp>, ?wireMoves:Map<Int, RuledWirePrimitive>,
      ?wireContexts:Map<Int, WireMotionContext>):ToolpathLoweringResult {
    motionOps = [];
    sourceMap = ToolpathSourceMap();
    diagnostics = [];
    pendingWire = [];
    wireSpans = [];
    wireTolerances = [];
    pending = [];
    pendingSpans = [];
    pendingTolerances = [];
    pendingSpeeds = [];
    pendingRates = [];
    pendingEvents = [];
    queuedEvents = [];
    spindleOn = false;
    activeWireContext = null;
    bead = 0.0;
    pendingBlend = 0.0;
    stops = Map();
    spindleRpm = 0;
    gearRatios = Map();
    revolutionFeed = 0;
    for (opIndex in 0...ops.length) {
      final op = ops[opIndex];
      activeWireContext = wireContexts?.get(opIndex);
      switch op {
        case Move(kind, Ruled(_, _), _, blend, span):
          final wireMove = wireMoves?.get(opIndex);
          if (machine.wire == null || wireMove == null) throw "Ruled paths need a projected wire motion binding";
          // Travel keeps its exact stops, as a mill's rapids do.
          addWire(wireMove, kind == Rapid || kind == Link || kind == Retract ? 0.0 : blend, span);
        case SetSetup(_, _):
          flush();
        case MachineMove(_, _, _, _, _):
          throw "machine moves must be projected before lowering";
        case Move(Rapid, geometry, speed, blend, span), Move(Link, geometry, speed, blend, span), Move(Retract,
          geometry,
          speed,
          blend,
          span):
          if (machine.rapidsAtFeed) addMove(primitive(geometry), Math.min(speed, machine.rapidSpeed), blend, span);
          else addMove(primitive(geometry), machine.rapidSpeed, 0.0, span);
        case Move(kind, geometry, speed, blend, span):
          if (kind == Cut && revolutionFeed > 0) speed = revolutionSpeed(geometry);
          final printer = machine.printer;
          if (printer != null && kind == materia.toolpath.path.MoveKind.Cut && bead > 0.0) {
            // The hotend melts so much filament a second: a bead is laid no faster than that.
            addMove(primitive(geometry),
              Math.min(speed, printer.maxFlow / bead),
              blend,
              span,
              printer.radiansPerMetre(bead));
          } else {
            addMove(primitive(geometry), speed, blend, span);
          }
        case PositionJoint(joint, position, span):
          flush();
          drainQueued();
          final index = machine.gearJointIds.indexOf(joint);
          if (index < 0 || joint == machine.spindleJointId) throw 'Unknown or process-owned auxiliary joint $joint';
          add(MotionOp.MoveJ(MoveTarget.JointPosition(index, position), MotionOptions(), Blend.ExactStop), span);
        case WaitSignal(channel, expected, timeout, span):
          flush();
          drainQueued();
          add(MotionOp.WaitInput(channel, InputPredicate.Equals(EventValue.Digital(expected)), timeout), span);
        case FeedPerRevolution(master, axis, distance, _):
          flush();
          drainQueued();
          if (axis != machine.xAxisId
            && axis != machine.yAxisId && axis != machine.zAxisId) {
            throw 'Unknown revolution-feed axis $axis';
          }
          revolutionFeed = distance;
          revolutionMaster = master;
          revolutionAxis = axis;
        case ElectronicGear(follower, terms, span):
          flush();
          drainQueued();
          final index = machine.gearJointIds.indexOf(follower);
          if (index < 0
            || !machine.gearFollowers.contains(follower)) {
            throw 'Unknown electronic gear follower $follower';
          }
          final followerEncoder = machine.gearEncoders.get(follower);
          if (followerEncoder == null || followerEncoder.loopHz
            <= 0) {
            throw 'Electronic gear follower $follower needs installed servo/controller timing';
          }
          var loopHz = followerEncoder.loopHz;
          final resolved:Array<materia.robot.execution.GearTerm> = [];
          for (term in terms) {
            final master = machine.gearJointIds.indexOf(term.master);
            final encoder = machine.gearEncoders.get(term.master);
            if (master < 0 || encoder == null || !Math.isFinite(encoder.loopHz) || encoder.loopHz
              <= 0) {
              throw 'Electronic gear master ${term.master} needs installed encoder and controller timing';
            }
            loopHz = Math.min(loopHz, encoder.loopHz);
            resolved.push(materia.robot.execution.GearTerm(master, term.ratio, encoder.latencyNs, encoder.quantum));
          }
          if (terms.length == 1 && terms[0].master == machine.spindleJointId) gearRatios.set(follower, terms[0].ratio);
          else gearRatios.remove(follower);
          for (value in materia.robot.execution.GearEvents.engage(index, resolved, loopHz)) {
            switch value {
              case Process(command, argument):
                add(MotionOp.SetOutput(materia.robot.execution.GearEvents.channel(index),
                  EventValue.Process(command, argument)),
                  span);
              case _:
                throw "Unexpected gear event";
            }
          }
        case ReleaseGear(follower, span):
          gearRatios.remove(follower);
          flush();
          drainQueued();
          final index = machine.gearJointIds.indexOf(follower);
          if (index < 0
            || !machine.gearFollowers.contains(follower)) {
            throw 'Unknown electronic gear follower $follower';
          }
          add(MotionOp.SetOutput(materia.robot.execution.GearEvents.channel(index),
            EventValue.Process("gear.release", 0)),
            span);
        case Dwell(seconds, span):
          if (!Math.isFinite(seconds) || seconds < 0) throw "toolpath dwell must be finite and nonnegative";
          // G4 P0 drains a controller's queue without requesting elapsed time.
          // Keep the path boundary, but MotionKit's timed dwell must be positive.
          flush();
          drainQueued();
          if (seconds > 0) add(MotionOp.Dwell(seconds), span, wireContexts?.get(opIndex));
        case Spindle(direction, rpm, span):
          if (machine.wire != null) throw "Wire programs use Heat power rather than spindle commands";
          spindleRpm = direction == Off ? 0 : rpm;
          final spindleDrive = machine.spindleDrive;
          final speedValue = spindleDrive?.speed(rpm) ?? rpm;
          final directionSign = switch direction {
            case Off:
              0.0;
            case Clockwise:
              1.0;
            case CounterClockwise:
              -1.0;
          };
          final directionValue = EventValue.Analog(spindleDrive?.direction(directionSign) ?? directionSign);
          if (direction != Off && !spindleOn) {
            flush();
            drainQueued();
            add(MotionOp.SetOutput(machine.channels.spindleDirection, directionValue), span);
            add(MotionOp.SetOutput(machine.channels.spindleSpeed, EventValue.Analog(speedValue)), span);
            add(MotionOp.WaitInput(machine.channels.spindleAtSpeed, InputPredicate.Equals(EventValue.Digital(true)),
              null),
              span);
          } else {
            outputEvent(machine.channels.spindleDirection, directionValue, span);
            outputEvent(machine.channels.spindleSpeed, EventValue.Analog(speedValue), span);
          }
          spindleOn = direction != Off;
        case Coolant(mist, flood, span):
          if (machine.wire != null) throw "Wire programs do not use coolant";
          outputEvent(machine.channels.coolantMist, EventValue.Digital(mist), span);
          outputEvent(machine.channels.coolantFlood, EventValue.Digital(flood), span);
        case ToolChange(number, span):
          if (machine.wire != null) throw "Wire programs do not change point tools";
          flush();
          drainQueued();
          add(MotionOp.WaitInput(machine.channels.toolChange(number),
            InputPredicate.Equals(EventValue.Digital(true)), null),
            span);
        case ToolLengthOffset(_, _, _):
        // ToolpathMotion already moved Z to the controlled point.
        case OptionalStop(span), ProgramStop(span):
          flush();
          drainQueued();
          add(MotionOp.WaitInput(machine.channels.operatorResume, InputPredicate.Equals(EventValue.Digital(true)),
            null),
            span);
        case End(_):
          flush();
          drainQueued();
        case Layer(_, _, _), Feature(_, _), PrintObject(_, _, _):
        // Markers for preview, restart and cancel-object: they take no motion.
        case Deposit(area, _, _, span):
          if (machine.printer == null) throw 'toolpath line ${span.line}: printing operations need a printer binding';
          bead = area;
        case DepositOff(span):
          if (machine.printer == null) throw 'toolpath line ${span.line}: printing operations need a printer binding';
          bead = 0.0;
        case FilamentMove(length, speed, span):
          final printer = machine.printer;
          if (printer == null) throw 'toolpath line ${span.line}: printing operations need a printer binding';
          // An extruder-only move: the printer holds still, so the path before it ends and the next begins after.
          flush();
          drainQueued();
          add(MotionOp.MoveJ(MoveTarget.JointOffset(printer.extruderIndex, printer.radians(length)),
            MotionOptions(speed / printer.gearRadius),
            Blend.ExactStop),
            span);
        case Heat(heater, setpoint, wait, span):
          var heaterBinding = machine.heaters.get(heater);
          if (heaterBinding == null) {
            if (machine.printer == null)
              throw 'toolpath line ${span.line}: heat operations need a printer binding or a declared heater binding';
            heaterBinding = HeaterBinding();
          }
          final command = heaterBinding.command(setpoint);
          final value = EventValue.Analog(command);
          if (wait && command > 0.0) {
            // Later moves wait until it is there: a barrier, like a spindle coming up to speed.
            flush();
            drainQueued();
            add(MotionOp.SetOutput(machine.channels.heaterTarget(heater), value), span);
            add(MotionOp.WaitInput(heaterBinding.ready(machine.channels, heater),
              InputPredicate.Equals(EventValue.Digital(true)),
              null),
              span);
          } else {
            outputEvent(machine.channels.heaterTarget(heater), value, span);
          }
        case Fan(fan, duty, span):
          if (machine.printer == null) throw 'toolpath line ${span.line}: printing operations need a printer binding';
          outputEvent(machine.channels.fan(fan), EventValue.Analog(duty), span);
      }
    }
    flush();
    drainQueued();
    final program = motionOps.length == 0 ? null : MotionProgram(motionOps);
    return ToolpathLoweringResult(program, sourceMap, diagnostics.copy(), stops);
  }

  /**
    Moves join one path until a barrier: the path keeps each move's speed,
    rounds the corners its tolerances allow, and stops at the others when it
    is planned, so a move that carries straight on, at another speed or
    exactly, does not stop.
   **/
  function addMove(geometry:PathPrimitive, speed:Float, blend:Float, span:Provenance, rate:Float = 0.0):Void {
    if (!Math.isFinite(blend) || blend < 0.0) throw "toolpath move needs a nonnegative finite tolerance";
    pending.push(geometry);
    pendingSpans.push(span);
    pendingTolerances.push(blend);
    pendingSpeeds.push(speed);
    pendingRates.push(rate);
    if (pending.length == 1 && queuedEvents.length > 0) {
      pendingEvents = [for (event in queuedEvents) {
        boundary: 0, channel: event.channel, value: event.value, span: event.span, wire: event.wire
      }];
      queuedEvents = [];
    }
    pendingBlend = Math.max(pendingBlend, blend);
  }

  function addWire(primitive:RuledWirePrimitive, blend:Float, span:Provenance):Void {
    if (pending.length > 0) throw "A motion binding cannot mix point and wire geometry";
    if (!Math.isFinite(blend) || blend < 0.0) throw "toolpath move needs a nonnegative finite tolerance";
    pendingWire.push(primitive);
    wireSpans.push(span);
    wireTolerances.push(blend);
    if (pendingWire.length == 1 && queuedEvents.length > 0) {
      pendingEvents = [for (event in queuedEvents) {
        boundary: 0, channel: event.channel, value: event.value, span: event.span, wire: event.wire
      }];
      queuedEvents = [];
    }
  }

  function flushWire():Void {
    // Output changes where two moves meet, so that corner is reached exactly.
    final tolerances = [for (i in 0...pendingWire.length - 1) Math.min(wireTolerances[i], wireTolerances[i + 1])];
    for (event in pendingEvents) {
      if (event.boundary > 0 && event.boundary < pendingWire.length) tolerances[event.boundary - 1] = 0.0;
    }
    final rounded = WireCornerBlender.round(pendingWire, tolerances, machine.maxBlendTurnAngleRadians);
    for (index in rounded.stops) {
      diagnostics.push(ToolpathDiagnostic("CNC_EXACT_STOP", wireSpans[index],
        "wire corner cannot be rounded within its tolerance: exact stop"));
      count("wire corner");
    }
    final path = PosePath(machine.frameId, [for (primitive in rounded.primitives) primitive]);
    var speed = 0.0;
    for (primitive in pendingWire) speed = Math.max(speed, primitive.speedLimit());
    // Rounding keeps distances along the authored moves.
    final starts = [0.0];
    for (primitive in pendingWire) starts.push(starts[starts.length - 1] + primitive.length());
    starts[pendingWire.length] = path.length();
    final events:Array<PathEvent> = [];
    final opIndex = motionOps.length;
    for (i in 0...pendingWire.length)
      sourceMap.add(opIndex, starts[i], starts[i + 1], wireSpans[i], pendingWire[i].processContext);
    for (event in pendingEvents) {
      final distance = starts[event.boundary];
      events.push(PathEvent(distance, event.channel, event.value));
      sourceMap.add(opIndex, distance, distance, event.span);
    }
    motionOps.push(MotionOp.FollowPath(path, machine.frameId, speed, events));
    pendingWire = [];
    wireSpans = [];
    wireTolerances = [];
    pendingEvents = [];
  }

  function flush():Void {
    if (pendingWire.length > 0) {
      flushWire();
      return;
    }
    if (pending.length == 0) return;
    // Moves of different speeds join in one rounded path: the path keeps each move's speed, and the arc
    // that rounds a corner between them goes at the slower of the two.
    final corners = [for (i in 0...(pending.length - 1)) Math.min(pendingTolerances[i],
      pendingTolerances[i + 1]) * CornerBlender.GEOMETRY_SHARE];
    var rounded = false;
    for (corner in corners) {
      if (corner > 0.0) rounded = true;
    }
    for (i in 0...corners.length) {
      if (corners[i] == 0.0 && turns(pending[i],
        pending[i + 1])) {
        count("no blend tolerance");
      }
    }
    if (rounded) {
      final authored = GeometricPath(pending);
      // A corner is worth rounding only if the machine can take it at a good share of the slower move's speed.
      final minRadii =
        [for (i in 0...corners.length) CornerBlender.minimumRadius(Math.min(pendingSpeeds[i], pendingSpeeds[i + 1]),
        machine.cornerAcceleration)];
      final blended = CornerBlender.blendPerCorner(authored,
        corners,
        machine.maxBlendTurnAngleRadians,
        minRadii,
        machine.blendContinuity);
      final spans = [for (index in blended.sourcePrimitiveIndices) pendingSpans[index]];
      for (warning in 0...blended.diagnostics.length) {
        final index = blended.diagnosticCorners[warning];
        diagnostics.push(ToolpathDiagnostic("CNC_EXACT_STOP", pendingSpans[index], blended.diagnostics[warning]));
        final text = blended.diagnostics[warning];
        final split = text.splitOnce("exact stop (");
        // The angle in "turn angle 2.6 exceeds blend limit" is not part of the reason.
        final extracted = split == null ? text : split.after.splitOnceLast(")")?.before ?? split.after;
        count(stripEmbeddedNumbers(extracted));
      }
      final indices = blended.sourcePrimitiveIndices;
      // A blend arc is listed just before the move it leads into, under that move's index.
      final speeds = [for (k in 0...indices.length)(k + 1 < indices.length
        && indices[k + 1] == indices[k]) ? Math.min(pendingSpeeds[indices[k] - 1],
        pendingSpeeds[indices[k]]) : pendingSpeeds[indices[k]]];
      // Rounding a corner shortens the path, and a bead is laid per metre of the path the nozzle takes: the filament
      // the trimmed ends would have fed is fed by the arc that replaces them, so the corner feeds what was authored.
      // Preserve authored feed by actual trimmed path distance; the chord
      // between arc endpoints undercounts the material removed from an arc.
      function trimmed(source:Int,
          atEnd:Bool):Float return atEnd ? blended.endTrims[source] : blended.startTrims[source];
      final rates = [for (k in 0...indices.length)(k + 1 < indices.length
        && indices[k + 1] == indices[k]) ? (pendingRates[indices[k] - 1] * trimmed(indices[k] - 1,
        true) + pendingRates[indices[k]] * trimmed(indices[k],
        false)) / Math.max(blended.path.primitives[k].length(),
        1e-12) : pendingRates[indices[k]]];
      emitPath(blended.path.primitives, spans, speeds, authored, pendingBlend, indices, rates);
    } else {
      emitPath(pending,
        pendingSpans,
        pendingSpeeds,
        null,
        0.0,
        [for (index in 0...pending.length) index],
        pendingRates);
    }
    pendingWire = [];
    wireSpans = [];
    pending = [];
    pendingSpans = [];
    pendingTolerances = [];
    pendingSpeeds = [];
    pendingRates = [];
    pendingEvents = [];
    pendingBlend = 0.0;
  }

  function count(reason:String):Void stops.set(reason, (stops.exists(reason) ? stops.get(reason) : 0) + 1);

  /** Whether the path changes direction where `before` ends and `after` begins. */
  static function turns(before:PathPrimitive, after:PathPrimitive):Bool {
    final incoming = before.tangentAt(before.length());
    final outgoing = after.tangentAt(0.0);
    var change = 0.0;
    for (axis in 0...3) change = Math.max(change, Math.abs(incoming[axis] - outgoing[axis]));
    return change > 1e-6;
  }

  function emitPath(geometry:Array<PathPrimitive>,
      spans:Array<Provenance>,
      speeds:Array<Float>,
      ?authored:GeometricPath,
      blend:Float = 0.0,
      ?sourceIndices:Array<Int>,
      ?rates:Array<Float>):Void {
    final primitives:Array<PosePrimitive> = [for (index in 0...geometry.length) PoseGeometry(geometry[index],
      speeds[index],
      machine.positionTolerance,
      machine.orientationTolerance)];
    // Each primitive holds its own speed; the op's feed only bounds them.
    var speed = 0.0;
    for (value in speeds) speed = Math.max(speed, value);
    final events:Array<PathEvent> = [];
    for (event in pendingEvents) {
      var eventDistance = 0.0;
      for (i in 0...geometry.length) {
        final sourceIndex = sourceIndices == null ? i : sourceIndices[i];
        if (sourceIndex < event.boundary) eventDistance += geometry[i].length();
      }
      events.push(PathEvent(eventDistance, event.channel, event.value));
    }
    final path = PosePath(machine.frameId, primitives);
    // Curvature steps need an actual rest boundary when no G2 transition
    // fits (including exact G-code tangent line/arc joins).
    if (machine.blendContinuity
      == Curvature) {
      path.withRestBoundaries([for (index in 1...geometry.length) if (!GeometricPath.joinsC2(geometry[index - 1],
        geometry[index])) index]);
    }
    if (authored != null) path.withAuthoredGeometry(authored, blend, blend * CornerBlender.GEOMETRY_SHARE);
    final printer = machine.printer;
    if (printer != null && rates != null) {
      final intervals:Array<DriveInterval> = [];
      var at = 0.0;
      for (i in 0...geometry.length) {
        final length = geometry[i].length();
        if (rates[i] > 0.0) intervals.push(DriveInterval(start: at, end: at + length, rate: rates[i]));
        at += length;
      }
      if (intervals.length > 0) {
        path.withDrive(DistanceDrive(printer.extruderIndex,
          intervals,
          path.length(),
          printer.rampLength));
      }
    }
    final index = motionOps.length;
    var distance = 0.0;
    for (i in 0...geometry.length) {
      final end = distance + geometry[i].length();
      sourceMap.add(index, distance, end, spans[i]);
      distance = end;
    }
    motionOps.push(MotionOp.FollowPath(path, machine.frameId, speed, events));
  }

  function outputEvent(channel:String, value:EventValue, span:Provenance):Void {
    if (pending.length + pendingWire.length > 0) {
      pendingEvents.push({
        boundary: pending.length + pendingWire.length,
        channel: channel,
        value: value,
        span: span,
        wire: activeWireContext
      });
      return;
    }
    final last = motionOps.length - 1;
    if (last >= 0) {
      if (motionOps[last] is FollowPath(path, frame, speed, events)) {
        final attached = events.copy();
        attached.push(PathEvent(path.length(), channel, value));
        motionOps[last] = MotionOp.FollowPath(path, frame, speed, attached);
        sourceMap.add(last, path.length(), path.length(), span);
        return;
      }
    }
    queuedEvents.push({boundary: 0, channel: channel, value: value, span: span, wire: activeWireContext});
  }

  function drainQueued():Void {
    for (event in queuedEvents) add(MotionOp.SetOutput(event.channel, event.value), event.span, event.wire);
    queuedEvents = [];
  }

  function add(op:MotionOp, span:Provenance, ?wire:WireMotionContext):Void {
    sourceMap.add(motionOps.length, 0.0, 0.0, span, wire ?? activeWireContext);
    motionOps.push(op);
  }

  function revolutionSpeed(geometry:PathGeometry):Float {
    final ratio:Null<Float> = revolutionMaster == machine.spindleJointId ? 1.0 : gearRatios.get(revolutionMaster);
    if (ratio == null
      || spindleRpm <= 0) {
      throw 'Revolution feed master $revolutionMaster needs an active spindle and gear relation';
    }
    final delta = switch geometry {
      case Line(a, b):
        if (revolutionAxis == machine.xAxisId)
          b.x - a.x else if (revolutionAxis == machine.yAxisId) b.y - a.y else b.z - a.z;
      case _:
        throw "Revolution feed currently requires axial line segments";
    };
    if (Math.abs(delta) < 1e-15) throw "Revolution feed line does not advance its axial coordinate";
    return revolutionFeed
      * Math.abs(ratio) * spindleRpm / 60 * materia.toolpath.geometry.GeometryTools.length(geometry) / Math.abs(delta);
  }

  static function stripEmbeddedNumbers(text:String):String {
    final out = std.text.StringBuilder();
    final bytes = text.utf8Bytes();
    var i = 0;
    final len = bytes.length;
    var spanStart = 0;
    while (i < len) {
      if (bytes.get(i) == 32 && i + 1 < len) {
        final c = bytes.get(i + 1);
        if (c >= 48 && c <= 57) {
          var j = i + 2;
          while (j < len) {
            final ch = bytes.get(j);
            if ((ch >= 48 && ch <= 57) || ch == 46 || ch == 101 || ch == 69 || ch == 43 || ch == 45) j++;
            else break;
          }
          if (j < len && bytes.get(j) == 32) {
            out.append(text.slice(bytes.textIndex(spanStart), bytes.textIndex(i)));
            out.append(" ");
            i = j + 1;
            spanStart = i;
            continue;
          }
        }
      }
      i++;
    }
    if (spanStart < len) out.append(text.slice(bytes.textIndex(spanStart)));
    return out.toString();
  }

  static function primitive(geometry:PathGeometry):PathPrimitive return switch geometry {
    case Line(start, end):
      LineSegment(point(start), point(end));
    case Arc(center, radius, startAngle, sweep):
      ArcSegment(point(center), radius, startAngle, sweep);
    case Circular(center, radius, startAngle, sweep, plane, rise):
      CircularSegment(point(center), radius, startAngle, sweep, switch plane {
        case XY:
          CircularPlane.XY;
        case XZ:
          CircularPlane.XZ;
        case YZ:
          CircularPlane.YZ;
      }, rise);
    case Ruled(_, _):
      throw "Ruled paths require wire kinematics lowering";
  };

  static function point(value:materia.spatial.Vec3):PathPoint return PathPoint(value.x, value.y, value.z);
}
