import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.control.ControlCabinet;
import materia.machine.enclosure.cover.BellowsCover;
import materia.machine.enclosure.cover.TelescopicCover;

/** A box in world millimetres. */
typedef ServiceBox = {min:Array<Float>, max:Array<Float>};

/**
  DT8 services for the drill-tap configuration (DRILL_TAP_PLAN.md DT8): way covers, central lubrication, the chip
  budget, and the control cabinet with its safety chain and the MT-D2 robot signal set.

  - Way covers are sized from the built machine: the guarded rails and the moving saddle, table and Z carriage are
    posed at every travel end, and each cover must span what its gap does there.
  - Lubrication points are the machine's rail blocks and ball nuts.
  - Chips come from the process plan's removal per housing.
  - Cabinet I/O is the assembly's drives and switches plus the devices DT8 adds (door, presence, scanner, MQL, lube,
    auger, air) and the MT-D2 signals, with a quarter spare.
  Rates and bulk factors are assumed until suppliers are chosen; each is labelled where it is set.
 **/
class DrillTapServices {
  /** Cover width beyond the rails' outer edges, each side, mm. */
  static inline final COVER_MARGIN:Float = 30;
  /** Lubricant per point per cycle, cm³, and cycles per hour (metered piston distributors, assumed). */
  static inline final LUBE_SHOT:Float = 0.1;
  static inline final LUBE_CYCLES_PER_HOUR:Float = 2;
  /** Loose aluminium chips take this many times the solid volume (assumed for short 6061 chips). */
  static inline final CHIP_BULK:Float = 15;
  /** Tipping chip skips, litres (catalogue sizes); the auger fills one, emptied once a shift. */
  static final SKIPS:Array<Float> = [150, 300, 600, 900, 1200];
  /** Spare I/O kept in the cabinet. */
  static inline final SPARE:Float = 0.25;
  /** Two 8-hour shifts. */
  static inline final SHIFT_MINUTES:Float = 8 * 60;

  static var assertions = 0;

  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }

  static function round(v:Float, digits:Int = 1):Float {
    final scale = Math.pow(10, digits);
    return Math.fround(v * scale) / scale;
  }

  /** The world box of the members whose ids start with any of `prefixes`, at `state`. */
  static function boxOf(assembly:MachineAssembly, state:AssemblyState, prefixes:Array<String>):ServiceBox {
    final lo = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final hi = [for (_ in 0...3) Math.NEGATIVE_INFINITY];
    var found = false;
    for (row in assembly.components()) {
      var match = false;
      for (p in prefixes) {
        if (row.id.startsWith(p)) match = true;
      }
      if (!match) continue;
      found = true;
      final part = row.component.geometry();
      final local = PosedParts.boxOf(part);
      final pose:AssemblyFrame = state.worldPose(row.id);
      part.close();
      for (x in [local.minX, local.maxX]) {
        for (y in [local.minY, local.maxY]) {
          for (z in [local.minZ, local.maxZ]) {
            final p = F.transformPoint(pose, x, y, z);
            final v = [p.x, p.y, p.z];
            for (k in 0...3) {
              lo[k] = Math.min(lo[k], v[k]);
              hi[k] = Math.max(hi[k], v[k]);
            }
          }
        }
      }
    }
    if (!found) throw 'No members ${prefixes.join(", ")}';
    return {min: lo, max: hi};
  }

  public static function main():Void {
    final l = DrillTapLayout();
    final c = l.capacity;
    final assembly = DrillTapStudy.build(l);
    final model = AssemblyModel("mm");
    assembly.addTo(model, "");
    final definition = model.definition("drill-tap-services");
    final state = AssemblyState(definition);
    function at(x:Float, y:Float, z:Float):Void {
      state.setJoint("xyStage/x", x);
      state.setJoint("xyStage/y", y);
      state.setJoint("zAxis/z", z);
      state.forwardKinematics();
    }

    // Way covers. Y: front and rear of the saddle over the base rails. Z: above and below the carriage on the column.
    // X: the table spans its saddle; plates under its ends cover the saddle top it uncovers.
    final xEnd = c.xTravel / 2;
    final yEnd = c.yTravel / 2;
    final stroke = c.zTravel + l.toolChangeHeight;
    at(0, 0, 0);
    final yRails = boxOf(assembly, state, ["xyStage/railY"]);
    final zRails = boxOf(assembly, state, ["zAxis/rail"]);
    // The rear cover's fixed end is the column's face, past the rails' ends; the Z covers' the column's top and foot.
    final column = boxOf(assembly, state, ["frame/column/casting"]);
    check(yRails.max[1] <= column.min[1] + 1e-6,
      'the Y rails end at the column face: ${yRails.max[1]} vs ${column.min[1]}');
    // The upper Z cover hangs from the column top, past the rails' ends.
    check(zRails.max[2] <= column.max[2] + 1e-6 && zRails.min[2] >= column.min[2] - 1e-6,
      'the Z rails lie within the column: ${zRails.min[2]}..${zRails.max[2]} vs ${column.min[2]}..${column.max[2]}');
    final xRails = boxOf(assembly, state, ["xyStage/railX"]);
    final front = [Math.POSITIVE_INFINITY, Math.NEGATIVE_INFINITY];
    final rear = front.copy();
    final above = front.copy();
    final below = front.copy();
    var xExposed = 0.0;
    var tableUnder = Math.POSITIVE_INFINITY;
    var overBase = Math.POSITIVE_INFINITY;
    function grow(range:Array<Float>, v:Float):Void {
      range[0] = Math.min(range[0], v);
      range[1] = Math.max(range[1], v);
    }
    for (x in [-xEnd, xEnd]) {
      for (y in [-yEnd, yEnd]) {
        for (z in [-stroke, 0.0]) {
          at(x, y, z);
          final saddle = boxOf(assembly, state, ["xyStage/saddle"]);
          final table = boxOf(assembly, state, ["xyStage/table"]);
          final carriage = boxOf(assembly, state, ["zAxis/carriage"]);
          grow(front, saddle.min[1] - yRails.min[1]);
          grow(rear, column.min[1] - saddle.max[1]);
          grow(above, column.max[2] - carriage.max[2]);
          grow(below, carriage.min[2] - column.min[2]);
          // The saddle top the table leaves open at either end, within the X rails.
          xExposed = Math.max(xExposed, Math.max(table.min[0] - xRails.min[0], xRails.max[0] - table.max[0]));
          tableUnder = Math.min(tableUnder, table.min[2] - saddle.max[2]);
          overBase = Math.min(overBase, table.min[2] - yRails.min[2]);
        }
      }
    }
    final yWidth = yRails.max[0] - yRails.min[0] + 2 * COVER_MARGIN;
    final zWidth = zRails.max[0] - zRails.min[0] + 2 * COVER_MARGIN;
    final rows:Array<std.json.JsonValue> = [];
    // Steel where it folds into the gap; a bellows where it does not, with what steel would need the gap to open to.
    for (gap in [
      {id: "y-front", range: front, width: yWidth, height: 60.0},
      {id: "y-rear", range: rear, width: yWidth, height: 60.0},
      {id: "z-above", range: above, width: zWidth, height: 40.0},
      {id: "z-below", range: below, width: zWidth, height: 40.0}
    ]) {
      check(gap.range[0] > 2 * BellowsCover.FRAME,
        '${gap.id} has room for a cover at every travel end: ${gap.range[0]} mm');
      final steel = TelescopicCover.spanning(gap.range[0], gap.range[1], gap.width, gap.height);
      if (steel != null) {
        check(steel.covers(gap.range[0]) && steel.covers(gap.range[1]), '${gap.id} steel cover spans its gap');
        // Steel covers on the Y base pass under the table's overhang.
        if (gap.id.startsWith("y-")) {
          check(steel.stackHeight() < overBase,
            '${gap.id} nests under the table: $overBase mm');
        }
        println('${gap.id}: gap ${round(gap.range[0])}-${round(gap.range[1])} mm, steel, ${steel.sections} sections of '
          + '${round(steel.sectionLength)} mm (${round(steel.compressed())}-${round(steel.extended())}), ${round(steel.width)} wide, '
          + 'nest ${round(steel.stackHeight())} high');
        rows.push(materia.cad.parametric.DocumentCodec.toJsonValue({
          id: gap.id,
          kind: "telescopic steel",
          gapMm: gap.range,
          sections: steel.sections,
          sectionMm: steel.sectionLength,
          compressedMm: steel.compressed(),
          extendedMm: steel.extended(),
          widthMm: steel.width
        }));
        continue;
      }
      final found = BellowsCover.spanning(gap.range[0], gap.range[1], gap.width, gap.height);
      if (found == null) throw '${gap.id}: no steel cover or bellows spans ${gap.range[0]}-${gap.range[1]} mm';
      final bellows:BellowsCover = found;
      final steelNeeds = TelescopicCover.shortestFor(gap.range[1]);
      println('${gap.id}: gap ${round(gap.range[0])}-${round(gap.range[1])} mm, bellows (${round(bellows.compressed())} compressed); '
        + 'steel would need the gap to open to ${round(steelNeeds)} mm, ${round(steelNeeds - gap.range[0])} more');
      rows.push(materia.cad.parametric.DocumentCodec.toJsonValue({
        id: gap.id,
        kind: "bellows",
        gapMm: gap.range,
        compressedMm: bellows.compressed(),
        extendedMm: bellows.extendedLength,
        widthMm: bellows.width,
        steelNeedsMm: steelNeeds
      }));
    }
    final plate = Math.ceil((xExposed + 20) / 10) * 10;
    println('X: the table leaves up to ${round(xExposed)} mm of saddle top open at an end; ${plate} mm plates under its ends, '
      + '${round(tableUnder)} mm under the deck for them');
    check(tableUnder > 10, 'room under the table for its plates: ${tableUnder} mm');

    // Central lubrication: one metered point per rail block and ball nut.
    var blocks = 0;
    var nuts = 0;
    for (row in assembly.components()) {
      if ((row.component is materia.machine.motion.LinearRailBlock)) blocks++;
      if ((row.component is materia.machine.motion.SfsNut)) nuts++;
    }
    final points = blocks + nuts;
    final perHour = points * LUBE_SHOT * LUBE_CYCLES_PER_HOUR;
    final perWeek = perHour * 16 * 5;
    check(blocks >= 12 && nuts == 3, 'lubrication finds the X, Y and Z blocks and nuts: $blocks blocks, $nuts nuts');
    println('Lubrication: $points points ($blocks blocks, $nuts nuts), ${round(perHour, 2)} cm³/h, ${round(perWeek / 1000, 2)} L a two-shift week');

    // Chips: every housing's removal, loose.
    final plan = DrillTapProcessPlan.plan(l);
    final perPart = (plan.op1Removal + plan.op2Removal) / 1e6 * CHIP_BULK;
    final partsPerShift = Math.floor(SHIFT_MINUTES / plan.minutes);
    final perShift = perPart * partsPerShift;
    final peak = plan.roughingCm3PerMin / 1000 * CHIP_BULK;
    var skip = Math.POSITIVE_INFINITY;
    for (size in SKIPS) {
      if (size >= perShift && size < skip) skip = size;
    }
    check(Math.isFinite(skip), 'a catalogue skip holds a shift of chips: ${perShift} L');
    println('Chips: ${round(perPart, 2)} L loose per housing, ${round(perShift)} L in a shift of $partsPerShift; '
      + 'the auger carries ${round(peak, 1)} L/min at the roughing peak into a ${skip} L skip, emptied each shift');

    // Cabinet: the model's drives and switches, the devices DT8 adds and the MT-D2 robot signals.
    final described = assembly.describe();
    // Drives: the model's servo records, and the placed servos still without one. Only the spindle may wait, for DT11's
    // named motor and drive; the A axis is a bought unit whose drive torque is unpublished.
    final recorded = [for (m in described.machine.motors) m.motor];
    var valves = described.machine.cylinders.length;
    for (sub in described.subassemblies) {
      for (m in sub.machine.motors) recorded.push(sub.path + "/" + m.motor);
      valves += sub.machine.cylinders.length;
    }
    final waiting = [for (row in assembly.components()) if (row.component.motorDrive() != null
      && !recorded.contains(row.id)) row.id];
    check(waiting.join(",") == "spindle/motor", 'every axis servo has its drive record: waiting $waiting');
    final drives = recorded.length + waiting.length;
    // The machine's digital sensors (the chuck's clamped and released reeds) and physical limit switches.
    final switches = (definition.switches == null ? 0 : definition.switches.length)
      + (definition.sensors == null ? 0 : definition.sensors.length);
    check(switches >= 2, 'the cabinet reads the chuck\'s clamped and released switches: $switches switches');
    final addedInputs = [
      "door-closed", "door-open", "part-present", "robot-zone", "air-pressure", "lube-pressure", "lube-level",
      "auger-overload",
      "estop-healthy", "safety-relay-healthy"
    ];
    final addedOutputs = [
      "door-valve-open",
      "door-valve-close",
      "mql-valve",
      "lube-pump",
      "auger-run",
      "beacon-red",
      "beacon-green"
    ];
    // MT-D2: the robot requests, the mill answers (machine-tending's set, plus the operation the bar or bracket carries).
    final robotIn = [
      "req-door-open",
      "req-door-close",
      "req-clamp",
      "req-unclamp",
      "req-cycle-start",
      "robot-clear",
      "op-select"
    ];
    final robotOut = [
      "ready",
      "door-is-open",
      "door-is-closed",
      "clamped",
      "unclamped",
      "part-present",
      "in-cycle",
      "cycle-complete",
      "alarm"
    ];
    final inputs = switches + addedInputs.length + robotIn.length;
    final outputs = 2 * valves + addedOutputs.length + robotOut.length;
    final sizedInputs = Math.ceil(inputs * (1 + SPARE));
    final sizedOutputs = Math.ceil(outputs * (1 + SPARE));
    final cabinet = ControlCabinet(DrillTapLayout.cabinetValues().setInteger("inputs",
      sizedInputs).setInteger("outputs", sizedOutputs));
    // The cabinet checks its DIN rows hold what it carries when it is built.
    check(cabinet != null, "the cabinet holds the sized I/O");
    check(drives >= 4, 'the cabinet drives every axis and the spindle: $drives drives');
    println('Cabinet: $drives drives, $inputs inputs ($switches machine switches, ${addedInputs.length} services, ${robotIn.length} robot) '
      + 'and $outputs outputs (${valves} valves, ${addedOutputs.length} services, ${robotOut.length} robot), '
      + 'sized $sizedInputs in / $sizedOutputs out with ${Math.round(SPARE * 100)} % spare; safety relay on the door and E-stop');

    final dir = std.process.Environment.variable("MATERIA_ROOT")
      + "/manufacturing/machine/tests/bench-mill/build/drill-tap";
    std.fs.Files.createDirectory(dir).unwrap();
    std.fs.Files.writeText('$dir/services.json', std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
      status: "DT8 services sized from the model",
      covers: rows,
      tableEndPlateMm: plate,
      lubrication: {points: points, blocks: blocks, nuts: nuts, cm3PerHour: perHour},
      chips: {
        litresPerHousing: perPart,
        litresPerShift: perShift,
        partsPerShift: partsPerShift,
        skipLitres: skip,
        augerLitresPerMinute: peak
      },
      cabinet: {
        drives: drives,
        inputs: inputs,
        outputs: outputs,
        sizedInputs: sizedInputs,
        sizedOutputs: sizedOutputs,
        addedInputs: addedInputs,
        addedOutputs: addedOutputs,
        robotInputs: robotIn,
        robotOutputs: robotOut
      }
    }), "  ")).unwrap();
    println('Drill-tap services: $assertions assertions');
  }
}
