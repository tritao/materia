package materia.cnc.interp;

import materia.cnc.CncController;
import materia.cnc.CncDiagnostic.CncSeverity;
import materia.cnc.CncDiagnostic;
import materia.cnc.interp.CncInterpOp;
import materia.cnc.parse.CncBlock;
import materia.cnc.parse.CncWord;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;
import materia.toolpath.geometry.ArcPlane;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.SpindleDirection;
import materia.toolpath.path.ToolpathOp;

private typedef CncMoveWords = {
  x:Null<CncWord>,
  y:Null<CncWord>,
  z:Null<CncWord>,
  i:Null<CncWord>,
  j:Null<CncWord>,
  k:Null<CncWord>,
  r:Null<CncWord>
}

private typedef CncDrillWords = {
  x:Null<CncWord>,
  y:Null<CncWord>,
  z:Null<CncWord>,
  r:Null<CncWord>,
  q:Null<CncWord>,
  p:Null<CncWord>,
  l:Null<CncWord>
}

/** Interprets LinuxCNC blocks into plain metre geometry and ordered CNC ops. */
class CncInterpreter {
  public private(set) var state:CncState;
  public private(set) var ops:Array<CncInterpOp> = [];
  public private(set) var diagnostics:Array<CncDiagnostic> = [];

  public function new(public final controller:CncController, public final start:Vec3) {
    state = CncState(start);
  }

  /** Interprets blocks and returns `Err` when any error-severity diagnostic was recorded. */
  public function tryInterpret(blocks:Array<CncBlock>):Result<ReadonlyArray<CncInterpOp>, Array<CncDiagnostic>> {
    final result = interpret(blocks);
    final errors = [for (d in diagnostics) if (d.severity == CncSeverity.Error) d];
    return errors.length == 0 ? Ok(result) : Err(errors);
  }

  public function interpret(blocks:Array<CncBlock>):ReadonlyArray<CncInterpOp> {
    state = CncState(start);
    ops = [];
    diagnostics = [];
    for (block in blocks) {
      final previous = state.copy();
      final count = ops.length;
      try {
        if (state.ended) fail(block.span.line, block.words[0].column, "code after M2/M30 program end");
        compileLine(block);
      } catch (error:CncDiagnostic) {
        state = previous;
        while (ops.length > count) ops.pop();
        diagnostics.push(error);
      }
    }
    return ops;
  }

  function emit(op:ToolpathOp):Void ops.push(CncInterpOp.Path(op));

  function compileLine(block:CncBlock):Void {
    final words = block.words;
    final line = block.span.line;
    final values:Map<String, CncWord> = Map();
    final gWords:Array<CncWord> = [];
    final mWords:Array<CncWord> = [];
    for (word in words) {
      switch word.letter {
        case "G":
          gWords.push(word);
        case "M":
          mWords.push(word);
        case "N", "O":
          integer(word, line);
        case "X", "Y", "Z", "A", "B", "C", "I", "J", "K", "R", "F", "S", "P", "H", "T", "Q", "L", "D":
          if (values.exists(word.letter)) fail(line, word.column, 'duplicate ${word.letter} word');
          values.set(word.letter, word);
        case _:
          fail(line, word.column, 'unsupported ${word.letter} word');
      }
    }
    var modalMotion = -1;
    var dwell = false;
    var setToolOffset = false;
    var clearToolOffset = false;
    var setBlend = false;
    var useBlend = false;
    var cycleChange = -1;
    var homeCode = 0;
    var machineCoordinates = false;
    var retractChange = -1;
    var lineBlend = state.blendTolerance;
    var unitChange = -1;
    var distanceChange = -1;
    var nextWcs = -1;
    var planeChange = -1;
    var cutterChange = -1;
    for (word in gWords) {
      final code = gCode(word, line);
      switch code {
        case 0, 1, 2, 3:
          if (modalMotion >= 0) fail(line, word.column, "multiple motion G codes");
          modalMotion = code;
        case 4:
          if (dwell) fail(line, word.column, "duplicate G4");
          dwell = true;
        case 17, 18, 19:
          if (planeChange >= 0) fail(line, word.column, "multiple arc planes");
          planeChange = code;
        case 28, 30:
          if (homeCode != 0) fail(line, word.column, "multiple home G codes");
          homeCode = code;
        case 40, 41, 42:
          if (cutterChange >= 0) fail(line, word.column, "multiple cutter compensation codes");
          cutterChange = code;
        case 53:
          machineCoordinates = true;
        case 73, 81, 82, 83:
          if (cycleChange >= 0) fail(line, word.column, "multiple drilling cycles");
          cycleChange = code;
        case 80:
          if (cycleChange >= 0) fail(line, word.column, "multiple motion G codes");
          cycleChange = 80;
        case 20, 21:
          if (unitChange >= 0) fail(line, word.column, "multiple unit modes");
          unitChange = code;
        case 90, 91:
          if (distanceChange >= 0) fail(line, word.column, "multiple distance modes");
          distanceChange = code;
        case 54, 55, 56, 57, 58, 59:
          if (nextWcs >= 0) fail(line, word.column, "multiple work offsets");
          nextWcs = code;
        case 43:
          setToolOffset = true;
        case 49:
          clearToolOffset = true;
        case 94:
        // Units per minute is the only supported feed mode.
        case 93:
          fail(line, word.column, "G93 inverse-time feed is unsupported");
        case 95:
          fail(line, word.column, "G95 units-per-revolution feed is unsupported");
        case 98, 99:
          retractChange = code;
        case 911:
        // LinuxCNC incremental I/J centres are already the default.
        case 901:
          fail(line, word.column, "G90.1 absolute arc centres are unsupported");
        case 92:
          fail(line, word.column, "G92 persistent offsets are unsupported");
        case 61:
          if (setBlend) fail(line, word.column, "multiple path-control G codes");
          setBlend = true;
          lineBlend = 0.0;
        case 64:
          if (setBlend) fail(line, word.column, "multiple path-control G codes");
          setBlend = true;
          useBlend = true;
          final p = values.get("P");
          if (p == null) fail(line, word.column, "G64 requires P tolerance");
        case _:
          fail(line, word.column, 'unsupported G$code');
      }
    }
    if (useBlend) {
      final blendP = values.get("P");
      if (blendP == null) {
        fail(line, gWords[0].column, "G64 requires P tolerance");
        return;
      }
      lineBlend = blendP.value * (if (unitChange == 20) 0.0254 else if (unitChange == 21) 0.001 else unitScale());
      if (!Math.isFinite(lineBlend) || lineBlend <= 0.0) fail(line, blendP.column, "G64 P tolerance must be positive");
    }
    if (modalMotion >= 0 && dwell) fail(line, gWords[0].column, "G4 cannot share a block with motion");
    if (cycleChange > 0 && cycleChange != 80 && modalMotion >= 0) {
      fail(line,
        gWords[0].column,
        "drilling cycle conflicts with G0-G3");
    }
    if (cycleChange == 80 && modalMotion >= 0) fail(line, gWords[0].column, "multiple motion G codes");
    if (homeCode != 0 && (modalMotion >= 0 || cycleChange > 0 || machineCoordinates)) {
      fail(line,
        gWords[0].column,
        "G28/G30 cannot share a block with motion or G53");
    }
    if (machineCoordinates && (homeCode != 0 || cycleChange > 0 || dwell)) {
      fail(line,
        gWords[0].column,
        "G53 requires G0/G1 motion");
    }
    if (machineCoordinates && state.cycleCode != 0) {
      fail(line,
        gColumn(gWords, 53),
        "G53 requires G80 before machine-coordinate motion");
    }
    if (setToolOffset && clearToolOffset) fail(line, gWords[0].column, "G43 and G49 conflict");
    final h = values.get("H");
    final d = values.get("D");
    if (d != null && cutterChange != 41 && cutterChange != 42) fail(line, d.column, "D requires G41 or G42");
    if (setToolOffset && h == null) fail(line, gWords[0].column, "G43 requires H tool length");
    if (!setToolOffset && h != null) fail(line, h.column, "H requires G43 in the same block");
    final p = values.get("P");
    final cycleForBlock = if (cycleChange > 0 && cycleChange != 80) cycleChange else if (cycleChange == 80) 0
      else state.cycleCode;
    if (p != null && !dwell && !(setBlend && lineBlend > 0.0) && cycleForBlock != 82) {
      fail(line,
        p.column,
        "P requires G4, G64 or G82");
    }
    if (dwell && p == null) fail(line, gWords[0].column, "G4 requires P seconds");
    final r = values.get("R");
    final q = values.get("Q");
    final l = values.get("L");
    if (state.cutterSide != 0 && cutterChange != 40) {
      if (homeCode != 0) fail(line, gColumn(gWords, homeCode), "G28/G30 require G40 before cutter-compensated motion");
      if (cycleChange > 0 && cycleChange != 80) {
        fail(line,
          gColumn(gWords, cycleChange),
          "drilling cycles require G40 before cutter-compensated motion");
      }
      if (cycleChange != 80 && state.cycleCode != 0 && (values.exists("X")
        || values.exists("Y") || values.exists("Z") || r != null || q != null || l != null || p != null)) {
        fail(line,
          words[0].column,
          "drilling cycles require G40 before cutter-compensated motion");
      }
    }
    if ((cutterChange == 41 || cutterChange == 42)
      && (homeCode != 0 || (cycleChange > 0 && cycleChange != 80))) {
      fail(line,
        gColumn(gWords, homeCode != 0 ? homeCode : cycleChange),
        "G28/G30 and drilling cycles require G40 before cutter compensation");
    }
    final effectiveMotion = modalMotion >= 0 ? modalMotion : state.motionMode;
    if (r != null && cycleForBlock == 0 && effectiveMotion != 2 && effectiveMotion != 3) {
      fail(line,
        r.column,
        "R requires an arc or drilling cycle");
    }
    if (q != null && cycleForBlock != 73 && cycleForBlock != 83) fail(line, q.column, "Q requires G73 or G83");
    if (l != null && cycleForBlock == 0) fail(line, l.column, "L requires a drilling cycle");
    // LinuxCNC block order: F/S, T, M6, spindle, coolant, dwell,
    // modal state, motion, then operator and program stops.
    final f = values.get("F");
    if (f != null) {
      if (f.value <= 0.0) fail(line, f.column, "F feed must be positive");
      state.feedCommand = f.value;
    }
    final s = values.get("S");
    if (s != null) {
      if (s.value < 0.0) fail(line, s.column, "S spindle speed must be non-negative");
      state.spindleSpeed = s.value;
    }
    final t = values.get("T");
    if (t != null) state.selectedTool = integer(t, line);

    var spindleCode = -1;
    var endCode = -1;
    for (word in mWords) {
      final code = integer(word, line);
      switch code {
        case 3, 4, 5:
          if (spindleCode >= 0) fail(line, word.column, "multiple spindle M codes");
          spindleCode = code;
        case 0, 1, 2, 6, 7, 8, 9, 30:
          if (code == 2 || code == 30) endCode = code;
        case _:
          fail(line, word.column, 'unsupported M$code');
      }
    }
    if (s != null && state.spindleDirection != 0 && spindleCode < 0) spindle(block.span);
    for (word in mWords) {
      if (integer(word, line) == 6) {
        if (state.selectedTool < 0) fail(line, word.column, "M6 requires selected T tool");
        if (state.cutterSide != 0) fail(line, word.column, "M6 requires G40 before tool change");
        state.activeTool = state.selectedTool;
        emit(ToolpathOp.ToolChange(state.selectedTool, block.span));
      }
    }
    if (spindleCode == 3 || spindleCode == 4) {
      state.spindleDirection = spindleCode == 3 ? 1 : -1;
      spindle(block.span);
    } else if (spindleCode == 5) {
      state.spindleDirection = 0;
      spindle(block.span);
    }
    for (word in mWords) {
      switch integer(word, line) {
        case 7:
          state.coolantMist = true;
          coolant(block.span);
        case 8:
          state.coolantFlood = true;
          coolant(block.span);
        case 9:
          state.coolantMist = false;
          state.coolantFlood = false;
          coolant(block.span);
        case _:
      }
    }

    if (dwell) {
      final dwellP = p;
      if (dwellP == null) {
        fail(line, gWords[0].column, "G4 requires P seconds");
        return;
      }
      if (dwellP.value <= 0.0) fail(line, dwellP.column, "G4 P seconds must be positive");
      emit(ToolpathOp.Dwell(dwellP.value, block.span));
    }
    if (unitChange >= 0) state.metric = unitChange == 21;
    if (distanceChange >= 0) state.absolute = distanceChange == 90;
    if (nextWcs >= 0) {
      state.wcs = nextWcs;
      emit(ToolpathOp.SetSetup(controller.setupId(nextWcs), block.span));
    }
    if (state.cutterSide != 0 && cutterChange != 40 && planeChange >= 0 && planeChange != state.plane) {
      fail(line,
        gWords[0].column,
        "cutter compensation plane cannot change before G40");
    }
    if (planeChange >= 0) state.plane = planeChange;
    if (cutterChange == 40 && state.cutterSide != 0) {
      ops.push(CncInterpOp.CutterCompEnd(block.span));
      state.cutterSide = 0;
    }
    if (cutterChange == 41 || cutterChange == 42) {
      if (state.cutterSide != 0) fail(line, gWords[0].column, "cutter compensation is already active");
      if (state.plane == 19) fail(line, gWords[0].column, "G41/G42 cutter compensation is unsupported in G19 YZ plane");
      final number = d == null ? state.activeTool : integer(d, line);
      if (number < 0) fail(line, gWords[0].column, "G41/G42 requires a loaded tool or D number");
      final tool = try d == null
        ? controller.toolLibrary.tool(number) : controller.toolForD(number) catch (error:Exception)
        throw diagnostic(line, d?.column ?? gWords[0].column, '$error');
      if (tool.diameter <= 0.0) {
        fail(line,
          d?.column ?? gWords[0].column,
          "G41/G42 requires a positive tool diameter");
      }
      state.cutterSide = cutterChange == 41 ? 1 : -1;
      ops.push(CncInterpOp.CutterCompStart(state.cutterSide,
        tool.diameter * 0.5,
        if (state.plane == 17) ArcPlane.XY else if (state.plane == 18) ArcPlane.XZ else ArcPlane.YZ,
        block.span));
    }
    if (retractChange >= 0) state.retractToInitial = retractChange == 98;
    if (setToolOffset) {
      final hWord = h;
      if (hWord == null) {
        fail(line, gWords[0].column, "G43 requires H tool length");
        return;
      }
      final number = integer(hWord, line);
      try state.toolLength = controller.toolLength(number) catch (error:Exception) fail(line,
        hWord.column,
        '$error');
      emit(ToolpathOp.ToolLengthOffset(number, state.toolLength, block.span));
    }
    if (clearToolOffset) {
      state.toolLength = 0.0;
      emit(ToolpathOp.ToolLengthOffset(0, 0.0, block.span));
    }
    if (setBlend && lineBlend != state.blendTolerance) {
      state.blendTolerance = lineBlend;
    }

    if (cycleChange == 80) {
      state.cycleCode = 0;
      state.motionMode = -1;
      state.cycleSpan = null;
    }
    if (modalMotion >= 0) {
      state.motionMode = modalMotion;
      state.cycleCode = 0;
      state.cycleSpan = null;
    }
    if (cycleChange > 0 && cycleChange != 80) {
      if (state.cycleCode == 0) state.cycleInitialZ = state.position[2];
      state.cycleCode = cycleChange;
      state.motionMode = -1;
      state.cycleSpan = block.span;
    }
    final x = values.get("X");
    final y = values.get("Y");
    final z = values.get("Z");
    final i = values.get("I");
    final j = values.get("J");
    final k = values.get("K");
    final hasCoordinates = x != null || y != null || z != null || i != null || j != null || k != null || r != null;
    if (dwell && hasCoordinates) fail(line, gWords[0].column, "G4 cannot include axis or arc words");
    final rotaries = [values.get("A"), values.get("B"), values.get("C")];
    if (rotaries.any(word -> word != null)) {
      // First, so that no G28 or drilling cycle block drops a rotary word unread.
      index(line, rotaries, hasCoordinates, homeCode != 0, machineCoordinates, block.span);
    } else if (homeCode != 0) {
      if (i != null || j != null || k != null || r != null || q != null || l != null) {
        fail(line,
          words[0].column,
          "G28/G30 accept only XYZ axes");
      }
      home(homeCode, x, y, z, block.span);
    } else if (state.cycleCode != 0
      && (cycleChange > 0 || x != null || y != null || z != null || r != null || q != null || p != null || l != null)) {
      if (i != null || j != null || k != null) {
        fail(line,
          column(i, column(j, column(k, 1))),
          "I/J/K are unsupported in drilling cycles");
      }
      drill(state.cycleCode, {x: x, y: y, z: z, r: r, q: q, p: p, l: l}, state.cycleSpan ?? block.span, line);
    } else if (hasCoordinates) {
      if (state.motionMode < 0) fail(line, words[0].column, "axis words need G0-G3 motion mode");
      move(line, state.motionMode, {x: x, y: y, z: z, i: i, j: j, k: k, r: r}, machineCoordinates, block.span);
    } else if (machineCoordinates) {
      fail(line, gWords[0].column, "G53 requires axis words");
    }
    for (word in mWords) {
      switch integer(word, line) {
        case 0, 1:
          emit(integer(word, line) == 1 ? ToolpathOp.OptionalStop(block.span) : ToolpathOp.ProgramStop(block.span));
        case _:
      }
    }
    if (endCode >= 0) {
      if (state.spindleDirection != 0) {
        state.spindleDirection = 0;
        spindle(block.span);
      }
      if (state.coolantMist || state.coolantFlood) {
        state.coolantMist = false;
        state.coolantFlood = false;
        coolant(block.span);
      }
      emit(ToolpathOp.End(block.span));
      state.ended = true;
    }
  }

  /**
    A 3+2 index: each rotary joint named by an A, B or C word moves to it (degrees, modal G90/G91), between cuts.
    Words sharing a block are positioned one after another, in that order.
   **/
  function index(line:Int, words:Array<Null<CncWord>>, hasCoordinates:Bool, homing:Bool, machineCoordinates:Bool,
      span:Provenance):Void {
    for (axis in 0...words.length) {
      final word = words[axis];
      if (word == null) continue;
      final letter = word.letter;
      final joint = controller.rotaryJoint(letter);
      if (joint == null) {
        fail(line, word.column, 'this controller has no rotary axis for $letter');
        return;
      }
      if (homing) fail(line, word.column, 'G28/G30 accept only XYZ axes, not $letter');
      if (hasCoordinates) fail(line, word.column, '$letter indexes on its own: move X, Y and Z in another block');
      if (machineCoordinates) fail(line, word.column, '$letter cannot index in G53 machine coordinates');
      if (state.cycleCode != 0) fail(line, word.column, 'cancel the drilling cycle with G80 before indexing $letter');
      if (state.cutterSide != 0) fail(line, word.column, 'cancel cutter compensation with G40 before indexing $letter');
      if (state.motionMode != 0 && state.motionMode != 1) fail(line, word.column, '$letter indexes in G0 or G1');
      final target = state.absolute ? word.value : state.rotary[axis] + word.value;
      if (!Math.isFinite(target)) fail(line, word.column, '$letter needs a finite angle');
      state.rotary[axis] = target;
      emit(ToolpathOp.PositionJoint(joint, target * Math.PI / 180, span));
    }
  }

  function move(line:Int,
      mode:Int,
      cmd:CncMoveWords,
      machineCoordinates:Bool,
      span:Provenance):Void {
    final x = cmd.x;
    final y = cmd.y;
    final z = cmd.z;
    final i = cmd.i;
    final j = cmd.j;
    final k = cmd.k;
    final r = cmd.r;
    final start = Vec3(state.position[0], state.position[1], state.position[2]);
    final offset = controller.workOffset(state.wcs);
    final words = [x, y, z];
    final target = state.position.copy();
    for (axis in 0...3) {
      final word = words[axis];
      if (word == null) continue;
      final value = word.value * unitScale();
      target[axis] = if (machineCoordinates) value else if (state.absolute) value + offset[axis]
        + (if (axis == 2) state.toolLength else 0.0) else target[axis] + value;
    }
    final end = Vec3(target[0], target[1], target[2]);
    if (mode < 2) {
      if (machineCoordinates && !state.absolute) fail(line, span.column, "G53 requires G90 absolute mode");
      if (i != null || j != null || k != null || r != null) {
        fail(line,
          column(i, column(j, column(k, column(r, 1)))),
          "I/J/K/R require G2 or G3");
      }
      if (start.distanceTo(end) <= 1e-12) return;
      if (machineCoordinates) {
        emit(ToolpathOp.MachineMove(mode == 0 ? MoveKind.Rapid : MoveKind.Cut,
          PathGeometry.Line(start, end),
          mode == 0 ? 0.0 : feed(line),
          mode == 0 ? 0.0 : state.blendTolerance,
          span));
      }
      else if (mode == 0) emit(ToolpathOp.Move(MoveKind.Rapid, PathGeometry.Line(start, end), 0.0, 0.0, span));
      else emit(ToolpathOp.Move(MoveKind.Cut, PathGeometry.Line(start, end), feed(line), state.blendTolerance, span));
    } else {
      if (machineCoordinates) fail(line, span.column, "G53 requires G0/G1 motion");
      final plane = state.plane;
      final first:Null<CncWord> = switch plane {
        case 17, 18:
          i;
        case 19:
          j;
        case _:
          throw "invalid CNC plane";
      };
      final second:Null<CncWord> = switch plane {
        case 17:
          j;
        case 18, 19:
          k;
        case _:
          throw "invalid CNC plane";
      };
      final excluded = if (plane == 17) k else if (plane == 18) j else i;
      if (excluded != null) {
        final pair = if (plane == 17) "I/J" else if (plane == 18) "I/K" else "J/K";
        fail(line, excluded.column, 'G$plane arc centre uses $pair');
      }
      if (r != null && (first != null || second != null)) fail(line, r.column, "R and arc-centre offsets conflict");
      if (r == null && first == null && second == null) fail(line, 1, "G2/G3 require arc-centre offsets or R");
      // G18 uses X,Z coordinate order, whose normal points towards -Y.
      // LinuxCNC defines CW/CCW looking from +Y, so reverse its sweep.
      final orientedMode = if (plane == 18)(if (mode == 2) 3 else 2) else mode;
      final center = r == null ? centerFromOffsets(start,
        plane,
        first == null ? 0.0 : first.value * unitScale(),
        second == null ? 0.0 : second.value * unitScale()) : radiusCenter(start,
        end,
        r.value * unitScale(),
        orientedMode,
        plane,
        line,
        r.column);
      final origin = coordinates(start, plane);
      final finish = coordinates(end, plane);
      final c = coordinates(center, plane);
      final radius = Math.sqrt(Math.pow(origin[0] - c[0], 2) + Math.pow(origin[1] - c[1], 2));
      final endRadius = Math.sqrt(Math.pow(finish[0] - c[0], 2) + Math.pow(finish[1] - c[1], 2));
      if (radius <= 1e-12 || Math.abs(endRadius - radius) > Math.max(1e-8, radius * 1e-5)) {
        fail(line,
          column(first, column(second, 1)),
          "arc endpoint is not on its centre circle");
      }
      final begin = Math.atan2(origin[1] - c[1], origin[0] - c[0]);
      final sweep = arcSweep(start, end, center, orientedMode, plane);
      final rise = finish[2] - origin[2];
      final geometry = if (plane == 17 && Math.abs(rise) <= 1e-12) PathGeometry.Arc(center,
        radius, begin, sweep) else PathGeometry.Circular(center,
        radius,
        begin,
        sweep,
        (if (plane == 17) ArcPlane.XY else if (plane == 18) ArcPlane.XZ else ArcPlane.YZ),
        rise);
      emit(ToolpathOp.Move(MoveKind.Cut, geometry, feed(line), state.blendTolerance, span));
    }
    state.position = target;
  }

  function home(code:Int, x:Null<CncWord>, y:Null<CncWord>, z:Null<CncWord>, span:Provenance):Void {
    final axes = [x, y, z];
    final intermediate = state.position.copy();
    final offset = controller.workOffset(state.wcs);
    var anyAxis = false;
    for (axis in 0...3) {
      final axisWord = axes[axis];
      if (axisWord != null) {
        anyAxis = true;
        final value = axisWord.value * unitScale();
        intermediate[axis] = if (state.absolute) value + offset[axis]
          + (if (axis == 2) state.toolLength else 0.0) else intermediate[axis] + value;
      }
    }
    if (anyAxis) rapidTo(intermediate, span);
    final stored = controller.homePosition(code);
    final destination = state.position.copy();
    for (axis in 0...3) {
      if (!anyAxis || axes[axis] != null) destination[axis] = stored[axis];
    }
    rapidTo(destination, span, MoveKind.Rapid, true);
  }

  function drill(code:Int,
      cmd:CncDrillWords,
      span:Provenance,
      line:Int):Void {
    final x = cmd.x;
    final y = cmd.y;
    final z = cmd.z;
    final r = cmd.r;
    final q = cmd.q;
    final p = cmd.p;
    final l = cmd.l;
    final offset = controller.workOffset(state.wcs);
    final scale = unitScale();
    if (r != null) {
      state.cycleR = state.absolute
        ? r.value * scale + offset[2] + state.toolLength : state.cycleInitialZ + r.value * scale;
    }
    if (!Math.isFinite(state.cycleR)) fail(line, span.column, 'G$code requires R retract plane');
    if (z != null) {
      state.cycleDepth = state.absolute
        ? z.value * scale + offset[2] + state.toolLength : state.cycleR + z.value * scale;
    }
    if (!Math.isFinite(state.cycleDepth)) fail(line, span.column, 'G$code requires Z depth');
    if (state.cycleDepth >= state.cycleR - 1e-12) {
      fail(line,
        z?.column ?? span.column,
        'G$code Z depth must be below R plane');
    }
    if (q != null) state.cycleQ = q.value * scale;
    if ((code == 73 || code == 83) && (!Math.isFinite(state.cycleQ) || state.cycleQ <= 0.0)) {
      fail(line,
        q?.column ?? span.column,
        'G$code requires positive Q peck distance');
    }
    if (p != null) state.cycleP = p.value;
    if (code == 82 && (!Math.isFinite(state.cycleP) || state.cycleP <= 0.0)) {
      fail(line,
        p?.column ?? span.column,
        "G82 requires positive P dwell seconds");
    }
    final repeats = l == null ? 1 : integer(l, line);
    if (repeats < 1 || repeats > 10000) {
      fail(line,
        l?.column ?? span.column,
        "L repeat count must be 1..10000");
    }
    final speed = feed(line);
    for (_ in 0...repeats) {
      final plane = state.cycleR;
      if (state.position[2] < plane - 1e-12) {
        rapidTo([state.position[0], state.position[1], plane],
          span,
          MoveKind.Retract);
      }
      final target = state.position.copy();
      if (x != null) target[0] = state.absolute ? x.value * scale + offset[0] : target[0] + x.value * scale;
      if (y != null) target[1] = state.absolute ? y.value * scale + offset[1] : target[1] + y.value * scale;
      rapidTo(target, span);
      rapidTo([state.position[0], state.position[1], plane], span);
      final depth = state.cycleDepth;
      if (code == 81 || code == 82) {
        feedTo([state.position[0], state.position[1], depth], speed, span, MoveKind.Plunge);
        if (code == 82) emit(ToolpathOp.Dwell(state.cycleP, span));
      } else {
        var lastCut = plane;
        var guard = 0;
        while (lastCut > depth + 1e-12) {
          if (++guard > 10000) fail(line, span.column, "drilling cycle exceeds 10000 pecks");
          final nextCut = Math.max(depth, lastCut - state.cycleQ);
          if (code == 83 && lastCut < plane - 1e-12) {
            final approach = Math.min(plane, lastCut + 0.000254);
            rapidTo([state.position[0], state.position[1], approach], span);
          }
          feedTo([state.position[0], state.position[1], nextCut], speed, span, MoveKind.Plunge);
          if (nextCut > depth + 1e-12) {
            if (code == 83) rapidTo([state.position[0], state.position[1], plane], span, MoveKind.Retract);
            else rapidTo([state.position[0], state.position[1], Math.min(plane, nextCut + 0.000254)],
              span,
              MoveKind.Retract);
          }
          lastCut = nextCut;
        }
      }
      final retract = state.retractToInitial ? Math.max(state.cycleInitialZ, plane) : plane;
      rapidTo([state.position[0], state.position[1], retract], span, MoveKind.Retract);
    }
  }

  function rapidTo(target:Array<Float>, span:Provenance, kind:MoveKind = Rapid, machineCoordinates:Bool = false):Void {
    final start = Vec3(state.position[0], state.position[1], state.position[2]);
    final end = Vec3(target[0], target[1], target[2]);
    if (start.distanceTo(end) > 1e-12) {
      emit(machineCoordinates ? ToolpathOp.MachineMove(kind,
        PathGeometry.Line(start, end),
        0.0,
        0.0,
        span) : ToolpathOp.Move(kind,
        PathGeometry.Line(start, end),
        0.0,
        0.0,
        span));
    }
    state.position = target.copy();
  }

  function feedTo(target:Array<Float>, speed:Float, span:Provenance, kind:MoveKind = Cut):Void {
    final start = Vec3(state.position[0], state.position[1], state.position[2]);
    final end = Vec3(target[0], target[1], target[2]);
    if (start.distanceTo(end) > 1e-12) emit(ToolpathOp.Move(kind, PathGeometry.Line(start, end), speed, 0.0, span));
    state.position = target.copy();
  }

  public static function radiusCenter(start:Vec3,
      end:Vec3, radius:Float, mode:Int, plane:Int, line:Int, column:Int):Vec3 {
    final a = coordinates(start, plane);
    final b = coordinates(end, plane);
    final dx = b[0] - a[0];
    final dy = b[1] - a[1];
    final chord = Math.sqrt(dx * dx + dy * dy);
    final magnitude = Math.abs(radius);
    if (!Math.isFinite(radius) || magnitude <= 1e-12 || chord <= 1e-12 || chord > 2.0 * magnitude + 1e-10) {
      fail(line,
        column,
        "R arc radius cannot reach its endpoint");
    }
    final height = Math.sqrt(Math.max(0.0, magnitude * magnitude - chord * chord * 0.25));
    final mx = (a[0] + b[0]) * 0.5;
    final my = (a[1] + b[1]) * 0.5;
    final nx = -dy / chord;
    final ny = dx / chord;
    final first = fromCoordinates(mx + nx * height, my + ny * height, a[2], plane);
    final second = fromCoordinates(mx - nx * height, my - ny * height, a[2], plane);
    final firstSweep = Math.abs(arcSweep(start, end, first, mode, plane));
    final secondSweep = Math.abs(arcSweep(start, end, second, mode, plane));
    return if (radius >= 0.0)(if (firstSweep <= secondSweep) first else second) else if (firstSweep >= secondSweep)
      first else second;
  }

  public static function arcSweep(start:Vec3, end:Vec3, center:Vec3, mode:Int, plane:Int):Float {
    final a = coordinates(start, plane);
    final b = coordinates(end, plane);
    final c = coordinates(center, plane);
    final begin = Math.atan2(a[1] - c[1], a[0] - c[0]);
    final finish = Math.atan2(b[1] - c[1], b[0] - c[0]);
    var sweep = finish - begin;
    if (mode == 2) {
      while (sweep >= -1e-12) sweep -= 2.0 * Math.PI;
    }
    else {
      while (sweep <= 1e-12) sweep += 2.0 * Math.PI;
    }
    return sweep;
  }

  public static function centerFromOffsets(start:Vec3, plane:Int, first:Float, second:Float):Vec3 {
    final origin = coordinates(start, plane);
    return fromCoordinates(origin[0] + first, origin[1] + second, origin[2], plane);
  }

  public static function coordinates(point:Vec3, plane:Int):Array<Float> return if (plane == 17) [
    point.x,
    point.y,
    point.z
  ] else if (plane == 18) [
    point.x,
    point.z,
    point.y
  ] else [
    point.y,
    point.z,
    point.x
  ];

  public static function fromCoordinates(u:Float,
      v:Float, axial:Float, plane:Int):Vec3 return if (plane == 17) Vec3(u,
    v,
    axial) else if (plane == 18) Vec3(u,
    axial,
    v) else Vec3(axial,
    u,
    v);

  function spindle(span:Provenance):Void emit(ToolpathOp.Spindle(if (state.spindleDirection == 0) Off
    else if (state.spindleDirection > 0) Clockwise else CounterClockwise,
    state.spindleDirection == 0 ? 0.0 : state.spindleSpeed,
    span));

  function coolant(span:Provenance):Void emit(ToolpathOp.Coolant(state.coolantMist, state.coolantFlood, span));

  static function gColumn(words:Array<CncWord>, code:Int):Int {
    for (word in words) {
      if (gCode(word, 1) == code) return word.column;
    }
    return words.length == 0 ? 1 : words[0].column;
  }

  function feed(line:Int):Float {
    if (!Math.isFinite(state.feedCommand)) fail(line, 1, "G1/G2/G3 require F feed");
    return state.feedCommand * unitScale() / 60.0;
  }

  function unitScale():Float return state.metric ? 0.001 : 0.0254;

  static function integer(word:CncWord, line:Int):Int {
    if (word == null || word.value < 0.0 || word.value != Math.floor(word.value)) {
      fail(line,
        word?.column ?? 1,
        "code must be a non-negative integer");
    }
    return word.value.toInt();
  }

  static function gCode(word:CncWord, line:Int):Int {
    if (Math.abs(word.value - 91.1) < 1e-8) return 911;
    if (Math.abs(word.value - 90.1) < 1e-8) return 901;
    return integer(word, line);
  }

  static function column(word:Null<CncWord>, fallback:Int):Int return word?.column ?? fallback;

  static function diagnostic(line:Int, column:Int, message:String):CncDiagnostic return CncDiagnostic(Error,
    "CNC_INTERPRET",
    Provenance(line, column, 1),
    message);

  static function fail(line:Int, column:Int, message:String):Void throw diagnostic(line, column, message);
}
