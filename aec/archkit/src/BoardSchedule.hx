package archkit;

import archkit.BuildingInput.CircuitInput;
import bimkit.core.ServiceBox;
import drawingkit.Sheet.PaperContent;
import drawingkit.Table;

/** Starting sizes for one kind of final circuit. The electrical designer confirms them. */
struct CircuitType {
  public final key:String;
  public final label:String;
  public final breaker:Int;
  /** Copper section in mm². */
  public final cable:Float;

  public static final all = [
    new CircuitType("lighting", "Lighting", 10, 1.5),
    new CircuitType("sockets", "Sockets", 16, 2.5),
    new CircuitType("appliance", "Appliance", 16, 2.5),
    new CircuitType("air-conditioning", "Air conditioning", 20, 4),
    new CircuitType("oven", "Oven", 25, 4),
    new CircuitType("hob", "Hob", 32, 6)
  ];
}

struct BoardCircuit {
  public final code:String;
  public final label:String;
  public final type:CircuitType;
  /** Circuits of one group share a residual current switch. Without a group, a circuit has its own combined breaker. */
  public final group:String;
  public final points:Int;
  /** All its cable along the routes, in metres and without spare. */
  public final cable:Float;

  public function spaces():Int return group == "" ? 2 : 1;
}

/** What goes in the electrical board, and whether it fits. */
class BoardSchedule {
  /** Main switch and surge protection, for a single-phase supply. */
  static inline final fixed = 4;
  static inline final residual = 2;

  public final box:ServiceBox;
  public final circuits:Array<BoardCircuit> = [];
  public final groups:Array<String> = [];
  public final used:Int;

  public static function inputs(plan:Plan):Result<Array<CircuitInput>, String> {
    final circuits = plan.binding.value.circuit;
    final codes:Map<String, Bool> = [];
    for (c in circuits) {
      final id = try Plan.identity(c.header);
      if (c.code.trim() == "" || codes.exists(c.code)) return Err('Missing or duplicate circuit code on #$id');
      if (!CircuitType.all.exists(t -> t.key == c.type)) return Err('Unknown circuit type "${c.type}" on #$id');
      codes.set(c.code, true);
    }
    if (circuits.length == 0) return Ok(circuits);
    final used:Map<String, Bool> = [];
    for (s in try ServiceLayout.resolve(plan)) if (s.b.circuit != "") {
      if (!codes.exists(s.b.circuit)) return Err('Circuit ${s.b.circuit} of #${s.b.id} has no circuit block');
      used.set(s.b.circuit, true);
    }
    for (c in circuits) if (!used.exists(c.code)) return Err('Circuit ${c.code} has no devices');
    return Ok(circuits);
  }

  /** Null while the building has no board with counted spaces. */
  public static function resolve(plan:Plan):Result<Null<BoardSchedule>, String> {
    final circuits = try inputs(plan);
    final box = plan.building.serviceBoxes.find(b -> b.spaces > 0);
    if (box == null) return Ok(null);
    final board = new BoardSchedule(plan, circuits, box);
    if (board.used + board.spare() > box.spaces)
      return Err('Board #${box.id} has ${box.spaces} spaces and needs ${board.used} plus ${board.spare()} spare');
    return Ok(board);
  }

  function new(plan:Plan, inputs:Array<CircuitInput>, box:ServiceBox) {
    this.box = box;
    final cables = CableRun.all(plan, []);
    var spaces = fixed;
    for (c in inputs) {
      final type = CircuitType.all.find(t -> t.key == c.type) ?? throw new Exception('Unchecked circuit ${c.code}');
      final own = cables.filter(r -> r.device.circuit == c.code);
      var metres = 0.0;
      for (r in own) metres += r.length;
      final circuit = new BoardCircuit(c.code, c.header.labels[0], type, c.group, own.length, metres);
      circuits.push(circuit);
      spaces += circuit.spaces();
      if (c.group != "" && !groups.contains(c.group)) {
        groups.push(c.group);
        spaces += residual;
      }
    }
    circuits.sort((a, b) -> std.Comparison.compare(a.code, b.code));
    used = spaces;
  }

  /** Room for later circuits: a tenth of the spaces in use. */
  public function spare():Int return Math.ceil(used / 10);

  static function decimal(value:Float):String return '${Math.round(value * 10) / 10}';

  static final headings = [
    "Circuit",
    "Name",
    "Type",
    "Breaker (A)",
    "Cable (mm²)",
    "Residual current",
    "Spaces",
    "Points",
    "Cable (m)"
  ];

  static function cells(c:BoardCircuit):Array<String> return [
    c.code,
    c.label,
    c.type.label,
    '${c.type.breaker}',
    decimal(c.type.cable),
    c.group == "" ? "Own" : "Shared " + c.group,
    '${c.spaces()}',
    '${c.points}',
    decimal(c.cable)
  ];

  function rows():Array<Array<String>> {
    final result = [for (c in circuits) cells(c)];
    function add(name:String, spaces:Int):Void result.push(["", name, "", "", "", "", '$spaces', "", ""]);
    add("Main switch and surge protection", fixed);
    for (g in groups) add("Residual current switch " + g, residual);
    add("Free", box.spaces - used);
    return result;
  }

  function total():Array<String> {
    var points = 0, metres = 0.0;
    for (c in circuits) {
      points += c.points;
      metres += c.cable;
    }
    return ["", "Total", "", "", "", "", '${box.spaces}', '$points', decimal(metres)];
  }

  public function layout():Result<PaperContent, String> {
    final pages = try Table.layout(box.label, headings, rows(), total());
    return Ok(pages[0]);
  }

  public function csv():String {
    final lines = ["circuit,name,type,breaker_a,cable_mm2,residual_current,spaces,points,cable_m"];
    for (row in rows().concat([total()])) lines.push([for (v in row) QuantityExport.field(v)].join(","));
    return lines.join("\r\n") + "\r\n";
  }
}
