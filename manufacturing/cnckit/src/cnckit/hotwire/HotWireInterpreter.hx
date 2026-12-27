package cnckit.hotwire;

import cnckit.CncDiagnostic;
import cnckit.parse.CncBlock;
import cnckit.parse.CncWord;
import std.collections.ReadonlyArray;
import toolpathkit.geometry.PathGeometry;
import toolpathkit.path.RuledGeometry;
import toolpathkit.path.ToolpathOp;

private class WireState {
  public var q:Array<Float>;
  public var unit = 0.001;
  public var absolute = true;
  public var inverse = false;
  public var feed = Math.NaN;
  public var motion = -1;
  public var work = 54;
  public var s = 0.0;
  /** How far a feed move may leave the corner into the next: 0 under G61. */
  public var blend = 0.0;
  public var on = false;
  public var ended = false;

  public function new(q:Array<Float>) this.q = q.copy();

  public function copy():WireState {
    var value = new WireState(q) {
      unit,
      absolute,
      inverse,
      feed,
      motion,
      work,
      s,
      blend,
      on,
      ended
    };
    return value;
  }
}

/**
  Linear four-axis G-code. A refused line rolls back both modal state and
  operations. Feed is converted from controller distance/time to the IR's
  faster station speed; acceleration and spring checks belong to binding.
 **/
class HotWireInterpreter {
  public final settings:HotWireSettings;
  public private(set) var ops:Array<ToolpathOp> = [];
  public private(set) var diagnostics:Array<CncDiagnostic> = [];
  final initial:Array<Float>;
  var state:WireState;

  public function new(settings:HotWireSettings, initial:Array<Float>) {
    HotWireSettings.requireAxes(initial);
    this.settings = settings;
    this.initial = initial.copy();
    state = new WireState(initial);
  }

  public function interpret(blocks:Array<CncBlock>):ReadonlyArray<ToolpathOp> {
    if (settings.flavour == MarlinFoam) {
      var reader = new MarlinFoamInterpreter(settings, initial);
      ops = reader.interpret(blocks).copy();
      diagnostics = reader.diagnostics;
      return ops;
    }
    state = new WireState(initial);
    ops = [];
    diagnostics = [];
    for (block in blocks) {
      var before = state.copy(), count = ops.length;
      try process(block) catch (error:CncDiagnostic) {
        state = before;
        while (ops.length > count) ops.pop();
        diagnostics.push(error);
      }
    }
    return ops;
  }

  @:noReturn function fail(block:CncBlock, message:String, ?word:CncWord):Void throw new CncDiagnostic(Error,
    "CNC_HOT_WIRE",
    word?.span ?? block.span,
    message);

  function integer(block:CncBlock, word:CncWord):Int {
    if (word.value != Math.floor(word.value) || word.value < 0 || word.value > 99999)
      fail(block, "Expected a nonnegative integer code", word);
    return word.value.toInt();
  }

  function process(block:CncBlock):Void {
    if (state.ended) fail(block, "code after M2/M30 program end");
    var values:Map<String, CncWord> = new Map(), codes:Map<String, Int> = new Map(), axes:Map<Int, CncWord> = new Map();
    function group(name:String, code:Int, word:CncWord):Void {
      if (codes.exists(name)) fail(block, 'Multiple $name codes in one block', word);
      codes.set(name, code);
    }
    for (word in block.words) {
      switch word.letter {
        case "N":
          integer(block, word);
        case "G":
          var code = integer(block, word);
          switch code {
            case 0, 1:
              group("motion", code, word);
            case 4:
              group("dwell", code, word);
            case 20, 21:
              group("units", code, word);
            case 90, 91:
              group("distance", code, word);
            case 93, 94:
              group("feed mode", code, word);
            case 53:
              group("machine coordinates", code, word);
            case 54, 55, 56, 57, 58, 59:
              group("work coordinates", code, word);
            case 61, 64:
              group("path control", code, word);
            case _:
              fail(block, 'Unsupported hot-wire G$code', word);
          }
        case "M":
          var code = integer(block, word);
          switch code {
            case 3, 5:
              group("wire power", code, word);
            case 0, 1, 2, 30:
              group("stop", code, word);
            case _:
              fail(block, 'Unsupported hot-wire M$code', word);
          }
        case "F", "S", "P":
          if (values.exists(word.letter)) fail(block, 'Duplicate ${word.letter} word', word);
          values.set(word.letter, word);
        case _:
          var index = settings.axisIndex(word.letter);
          if (index < 0) fail(block, 'Unsupported hot-wire axis ${word.letter}', word);
          if (axes.exists(index)) fail(block, 'Duplicate axis or Mach3 alias ${word.letter}', word);
          axes.set(index, word);
      }
    }
    var unitsCode = codes.get("units");
    if (unitsCode != null) state.unit = unitsCode == 20 ? 0.0254 : 0.001;
    var distanceCode = codes.get("distance");
    if (distanceCode != null) state.absolute = distanceCode == 90;
    var feedModeCode = codes.get("feed mode");
    if (feedModeCode != null) {
      var inverse = feedModeCode == 93;
      if (inverse != state.inverse) state.feed = Math.NaN;
      state.inverse = inverse;
    }
    var workCode = codes.get("work coordinates");
    if (workCode != null) state.work = workCode;
    var motionCode = codes.get("motion");
    if (motionCode != null) state.motion = motionCode;
    var fWord = values.get("F");
    if (fWord != null) {
      if (!(fWord.value > 0)) fail(block, "Feed F must be positive", fWord);
      // In G93 an F without a feed move is ignored, never made modal.
      if (!state.inverse) state.feed = fWord.value * state.unit / 60;
    }
    var sWord = values.get("S");
    if (sWord != null) {
      if (sWord.value < 0 || sWord.value > settings.fullScaleS)
        fail(block, "S is outside the configured hot-wire output range", sWord);
      state.s = sWord.value;
    }
    var hasAxes = axes.keys().hasNext(), dwell = codes.exists("dwell"), machine = codes.exists("machine coordinates");
    if (dwell && (hasAxes || codes.exists("motion") || machine))
      fail(block, "Dwell cannot share a hot-wire motion block");
    var pathCode = codes.get("path control");
    if (pathCode != null) state.blend = pathCode == 61 ? 0.0 : constantVelocity(block, dwell ? null : values.get("P"));
    if (values.exists("P") && !dwell && pathCode != 64) fail(block, "P requires G4 or G64");
    if (machine && (!hasAxes || !state.absolute || (state.motion != 0 && state.motion != 1)))
      fail(block, "G53 needs absolute G0/G1 tower motion");
    var powerCode = codes.get("wire power");
    if (powerCode != null) state.on = powerCode == 3;
    if (powerCode != null || (sWord != null && state.on))
      ops.push(Heat("wire", Power(state.on ? settings.power(state.s) : 0), false, block.span));
    if (dwell) {
      var p = values.get("P");
      if (p == null || p.value < 0 || !Math.isFinite(p.value * settings.dwellPSeconds)) {
        fail(block, "G4 needs a finite nonnegative P duration");
      }
      else {
        var seconds:Float;
        try seconds = settings.dwellSeconds(p.value) catch (error:Exception) {
          fail(block, '$error', p);
          return;
        }
        ops.push(Dwell(seconds, block.span));
      }
    } else if (hasAxes || (motionCode != null && state.motion == 1 && state.inverse)) {
      if (state.motion < 0) fail(block, "Tower coordinates need G0 or G1");
      var next = state.q.copy(), offset = settings.workOffset(state.work);
      for (index => entry in axes) {
        var word = entry;
        if (word == null) continue;
        var value = word.value * state.unit;
        next[index] = state.absolute ? value + (machine ? 0 : offset[index]) : next[index] + value;
        if (!Math.isFinite(next[index])) fail(block, "Tower coordinate overflow", word);
      }
      var moved = false;
      for (i in 0...4) {
        if (next[i] != state.q[i]) moved = true;
      }
      var inverseF = values.get("F");
      if (state.motion == 1 && state.inverse && inverseF == null) fail(block, "G93 requires F on every feed block");
      if (state.motion == 1 && !state.inverse && !(state.feed > 0))
        fail(block, "G94 feed requires F after a feed-mode change");
      if (moved) {
        var geometry = checkedGeometry(block, state.q, next), speed = 0.0;
        if (state.motion == 1) {
          var seconds = settings.feedDistance(state.q, next) / state.feed;
          if (state.inverse) {
            if (inverseF == null)
              throw new CncDiagnostic(Error, "CNC_HOT_WIRE", block.span, "G93 requires F on every feed block");
            seconds = 60 / inverseF.value;
          }
          speed = RuledGeometry.length(geometry) / seconds;
          if (!(speed > 0) || !Math.isFinite(speed)) fail(block, "Hot-wire feed duration must be finite and positive");
        }
        ops.push(Move(state.motion == 0 ? Rapid : Cut, geometry, speed, state.motion == 0 ? 0 : state.blend,
          block.span));
      }
      state.q = next;
    }
    var stopCode = codes.get("stop");
    if (stopCode != null) {
      switch stopCode {
        case 0:
          ops.push(ProgramStop(block.span));
        case 1:
          ops.push(OptionalStop(block.span));
        case _:
          ops.push(Heat("wire", Power(0), false, block.span));
          ops.push(End(block.span));
          state.on = false;
          state.ended = true;
      }
    }
  }

  /** G64's corner tolerance: its P word on LinuxCNC, the configured CV distance on Mach3. */
  function constantVelocity(block:CncBlock, p:Null<CncWord>):Float {
    var tolerance = settings.cvTolerance;
    if (settings.flavour == LinuxCnc) {
      if (p == null) fail(block, "G64 needs a P tolerance");
      if (!(p.value > 0)) fail(block, "G64 P tolerance must be positive", p);
      return p.value * state.unit;
    }
    if (p != null) fail(block, "Only LinuxCNC takes a G64 P tolerance", p);
    if (tolerance == null) fail(block, "G64 needs the controller's configured CV distance tolerance");
    return tolerance;
  }

  function checkedGeometry(block:CncBlock, from:Array<Float>, to:Array<Float>):PathGeometry {
    try {
      var geometry = settings.geometry(from, to);
      RuledGeometry.length(geometry);
      return geometry;
    } catch (error:Exception) {
      throw new CncDiagnostic(Error, "CNC_HOT_WIRE", block.span, 'Invalid hot-wire geometry: $error');
    }
  }
}
