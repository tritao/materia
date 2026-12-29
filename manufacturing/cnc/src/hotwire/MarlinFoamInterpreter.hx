package materia.cnc.hotwire;

import materia.cnc.CncDiagnostic;
import materia.cnc.parse.CncBlock;
import materia.cnc.parse.CncWord;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.RuledGeometry;
import materia.toolpath.path.ToolpathOp;
import std.collections.ReadonlyArray;

/**
  One command per line, native XY/IJ tower coordinates. Unsupported
  firmware features are diagnosed; refused lines restore all modal state.
 **/
class MarlinFoamInterpreter {
  public private(set) var diagnostics:Array<CncDiagnostic> = [];
  final firmware:MarlinFoamSettings;
  final initial:Array<Float>;
  var ops:Array<ToolpathOp> = [];
  var q:Array<Float>;
  var feed:Float;
  var fast:Float;
  var unit = 0.001;
  var absolute = true;

  public function new(final settings:HotWireSettings, initial:Array<Float>) {
    final marlin = settings.marlin;
    if (marlin == null) throw "Marlin reader needs its firmware configuration";
    HotWireSettings.requireAxes(initial);
    firmware = marlin;
    this.initial = initial.copy();
    q = initial.copy();
    feed = firmware.initialFeed;
    fast = switch firmware.rapid {
      case SeparateFeed(speed), FixedFeed(speed):
        speed;
      case SharedFeed:
        feed;
    };
  }

  public function interpret(blocks:Array<CncBlock>):ReadonlyArray<ToolpathOp> {
    diagnostics = [];
    ops = [];
    q = initial.copy();
    feed = firmware.initialFeed;
    unit = 0.001;
    absolute = true;
    fast = switch firmware.rapid {
      case SeparateFeed(speed), FixedFeed(speed):
        speed;
      case SharedFeed:
        feed;
    };
    for (block in blocks) {
      final oldQ = q.copy();
      final oldFeed = feed;
      final oldFast = fast;
      final oldUnit = unit;
      final oldAbsolute = absolute;
      final count = ops.length;
      try process(block) catch (error:CncDiagnostic) {
        q = oldQ;
        feed = oldFeed;
        fast = oldFast;
        unit = oldUnit;
        absolute = oldAbsolute;
        while (ops.length > count) ops.pop();
        diagnostics.push(error);
      }
    }
    return ops;
  }

  @:noReturn function fail(block:CncBlock, message:String):Void throw CncDiagnostic(Error,
    "CNC_MARLIN_FOAM",
    block.span,
    message);

  function process(block:CncBlock):Void {
    var command:Null<CncWord> = null;
    final values:Map<String, CncWord> = Map();
    for (word in block.words) {
      if (word.letter == "N") continue;
      if (word.letter == "G" || word.letter == "M") {
        if (command != null) fail(block, "Marlin foam requires one command per line");
        if (word.value != Math.floor(word.value) || word.value < 0 || word.value > 99999)
          fail(block, "Unsupported Marlin command code");
        command = word;
      } else {
        if (values.exists(word.letter)) fail(block, 'Duplicate ${word.letter} word');
        values.set(word.letter, word);
      }
    }
    if (command == null) {
      if (values.keys().hasNext()) fail(block, "Marlin foam requires explicit G0/G1 commands");
      return;
    }
    final code = command.value.toInt();
    final letter = command.letter;
    function only(allowed:String):Void {
      for (key in values.keys()) {
        if (!allowed.contains(key)) fail(block, 'Unsupported $letter$code parameter $key');
      }
    }
    if (command.letter == "G") {
      switch code {
        case 0, 1:
          only(settings.axisLetters().join("") + "F");
          final f = values.get("F");
          var speed = feed;
          if (f != null && (!(f.value > 0) || !Math.isFinite(f.value * unit / 60)))
            fail(block, "Feed F must be finite and positive");
          if (code == 0) {
            switch firmware.rapid {
              case SharedFeed:
                if (f != null) feed = f.value * unit / 60;
                speed = feed;
              case FixedFeed(fixed):
                if (f != null) feed = f.value * unit / 60;
                speed = fixed;
              case SeparateFeed(_):
                if (f != null) fast = f.value * unit / 60;
                speed = fast;
            }
          } else {
            if (f != null) feed = f.value * unit / 60;
            speed = feed;
          }
          final next = q.copy();
          var moved = false;
          for (key => entry in values) {
            if (key != "F") {
              final word = entry;
              if (word == null) continue;
              final index = settings.axisIndex(key);
              final value = word.value * unit;
              next[index] = absolute ? value : q[index] + value;
              if (!Math.isFinite(next[index])) fail(block, "Tower coordinate overflow");
              if (next[index] != q[index]) moved = true;
            }
          }
          if (moved) {
            var geometry:PathGeometry;
            try {
              geometry = settings.geometry(q, next);
              RuledGeometry.length(geometry);
            } catch (error:Exception) {
              fail(block, 'Invalid Marlin wire geometry: $error');
              return;
            }
            ops.push(Move(code == 0 ? Rapid : Cut, geometry, speed, 0, block.span));
          }
          q = next;
        case 4:
          only("PS");
          final p = values.get("P");
          final s = values.get("S");
          var seconds = 0.0;
          if (s != null) {
            // Marlin S seconds converts a float to integer milliseconds.
            try seconds = settings.marlinDwellSeconds(s.value) catch (error:Exception) {
              fail(block, '$error');
              return;
            }
          } else if (p != null) {
            try seconds = settings.dwellSeconds(p.value) catch (error:Exception) {
              fail(block, '$error');
              return;
            }
          }
          ops.push(Dwell(seconds, block.span));
        case 20, 21:
          only("");
          unit = code == 20 ? 0.0254 : 0.001;
        case 90, 91:
          only("");
          absolute = code == 90;
        case _:
          fail(block, 'Unsupported Marlin foam G$code');
      }
    } else {
      switch code {
        case 3:
          only("S");
          final s = values.get("S");
          final value = s?.value ?? firmware.startupS;
          if (value < 0 || value > settings.fullScaleS)
            fail(block, "S is outside the configured hot-wire output range");
          ops.push(Heat("wire", Power(settings.power(value)), false, block.span));
        case 5:
          only("");
          ops.push(Heat("wire", Power(0), false, block.span));
        case 0, 1:
          only("");
          ops.push(ProgramStop(block.span));
        case 400:
          only("");
          ops.push(Dwell(0, block.span));
        case _:
          fail(block, 'Unsupported Marlin foam M$code');
      }
    }
  }
}
