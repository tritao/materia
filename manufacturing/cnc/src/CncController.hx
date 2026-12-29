package materia.cnc;

import materia.toolpath.tool.Tool;
import materia.toolpath.tool.ToolLibrary;
import std.collections.ReadonlyArray;

/** Controller-specific G54–G59, G28/G30, and H/D number mapping. */
class CncController {
  final offsets:Map<Int, Array<Float>> = Map();
  final homes:Map<Int, Array<Float>> = Map();
  public final toolLibrary:ToolLibrary;
  /** Filament and firmware-retract settings; present exactly for the printer dialect. */
  public final printer:Null<PrinterSettings>;
  /** Four-axis hot-wire settings; present exactly for the hot-wire dialect. */
  public final hotwire:Null<materia.cnc.hotwire.HotWireSettings>;
  /**
    The joints the A, B and C words index: auxiliary rotary axes positioned between cuts (3+2 indexing), never
    interpolated with X, Y and Z. A word is refused until `setRotaryAxis` binds its letter.
   **/
  final rotaryJoints:Map<String, String> = Map();
  final hTools:Map<Int, Int> = Map();
  final dTools:Map<Int, Int> = Map();

  public function new(public final dialect:CncDialect = LinuxCnc,
      ?toolLibrary:ToolLibrary, ?printer:PrinterSettings, ?hotwire:materia.cnc.hotwire.HotWireSettings) {
    if (dialect != Printer && printer != null) throw "only a printer controller has printer settings";
    if ((dialect == HotWire) != (hotwire != null)) throw "Hot-wire controller needs explicit wire settings";
    this.printer = dialect == Printer ? (printer ?? PrinterSettings()) : null;
    this.hotwire = hotwire;
    this.toolLibrary = toolLibrary ?? ToolLibrary();
    for (code in 54...60) offsets.set(code, [0.0, 0.0, 0.0]);
    homes.set(28, [0.0, 0.0, 0.0]);
    homes.set(30, [0.0, 0.0, 0.0]);
  }

  public function setupId(code:Int):String {
    if (code < 54 || code > 59) throw 'Unknown CNC work offset G$code';
    return '${code - 53}';
  }

  public function gCodeForSetup(id:String):Int {
    final number = (switch Int.parse(id.trim()) {
      case Ok(v): v;
      case Err(_): null;
    });
    if (number == null
      || number < 1 || number > 6 || '$number' != id) {
      throw 'CNC controller cannot map setup $id to G54-G59';
    }
    return switch dialect {
      case LinuxCnc:
        number + 53;
      case Printer:
        throw "a printer controller has no work offsets";
      case HotWire:
        number + 53;
    };
  }

  /**
    Binds `joint` to the word named by the last part of its name when that is `B` or `C`, and to `A` otherwise.
    A later joint with the same word replaces it.
   **/
  public function setRotaryAxis(joint:String):Void {
    if (joint == null || joint == "") throw "CNC rotary axis needs a joint";
    if (dialect != LinuxCnc) throw "only a LinuxCNC controller indexes a rotary axis";
    final parts = joint.split("/");
    final name = parts[parts.length - 1];
    rotaryJoints.set(name == "B" || name == "C" ? name : "A", joint);
  }

  /** The joint `word` (`A`, `B` or `C`) indexes, or null. */
  public function rotaryJoint(word:String):Null<String> return rotaryJoints.get(word);

  /** The word bound to `joint`, or null. */
  public function rotaryWord(joint:String):Null<String> {
    for (word in ["A", "B", "C"]) {
      if (rotaryJoints.get(word) == joint) return word;
    }
    return null;
  }

  public function setWorkOffset(code:Int, x:Float, y:Float, z:Float):Void {
    if (hotwire != null) throw "Set four-axis work offsets on the hot-wire settings";
    setupId(code);
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) throw "CNC work offset needs finite XYZ";
    offsets.set(code, [x, y, z]);
  }

  public function workOffset(code:Int):ReadonlyArray<Float> {
    setupId(code);
    final offset = offsets.get(code);
    if (offset == null) throw 'Unknown CNC work offset G$code';
    return offset;
  }

  public function setHomePosition(code:Int, x:Float, y:Float, z:Float):Void {
    if ((code != 28 && code != 30) || !Math.isFinite(x)
      || !Math.isFinite(y) || !Math.isFinite(z)) {
      throw "CNC home needs G28 or G30 and finite XYZ metres";
    }
    homes.set(code, [x, y, z]);
  }

  public function homePosition(code:Int):ReadonlyArray<Float> {
    final result = homes.get(code);
    if (result == null) throw 'Unknown CNC home G$code';
    return result;
  }

  public function mapH(number:Int, toolId:Int):Void {
    if (number <= 0 || toolId <= 0) throw "H number and tool ID must be positive";
    hTools.set(number, toolId);
  }

  public function mapD(number:Int, toolId:Int):Void {
    if (number <= 0 || toolId <= 0) throw "D number and tool ID must be positive";
    dTools.set(number, toolId);
  }

  public function toolForH(number:Int):Tool {
    final mapped = hTools.get(number);
    return toolLibrary.tool(mapped ?? number);
  }

  public function toolForD(number:Int):Tool {
    final mapped = dTools.get(number);
    return toolLibrary.tool(mapped ?? number);
  }

  public function setToolLength(h:Int, length:Float):Void {
    final mapped = hTools.get(h);
    final toolId = mapped ?? h;
    final old:Null<Tool> = try toolLibrary.tool(toolId) catch (_:Exception) null;
    toolLibrary.set(old?.withLength(length) ?? Tool(toolId, length, 0.0));
  }

  public function toolLength(h:Int):Float return toolForH(h).length;
}
