package materia.cabinetry;

import materia.bim.core.Building;
import materia.bim.core.CabinetRun;
import materia.bim.core.CabinetRun.CabinetSlotKind;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.bim.core.WallContribution;
import materia.bim.core.WallContribution.WallComponent;
import materia.cabinetry.CabinetModel;
import materia.cabinetry.KitchenCabinetBlueprint.KitchenCabinetBlueprintParams;
import std.text.StringBuilder;
import std.thread.Once;

struct CabinetPart {
  public final component:WallComponent;
  public final length:Float;
  public final width:Float;
  public final thickness:Float;
  public final material:String;
  /** Number of its cabinet along the run, from 1. */
  public final cabinet:Int;

  /** Panels with the same key are cut from interchangeable blanks. */
  public function blank():String return '$material/${length}x${width}x$thickness';

  /** Gross cut-blank surface area in square metres. */
  public function areaM2():Float return length * width / 1e6;
}

/** One blueprint-backed cabinet entry for CNC CSV cut-list export. */
struct BlueprintCabinetEntry {
  public final id:String;
  public final label:String;
  public final params:KitchenCabinetBlueprintParams;
  public final storey:String = "";
  public final wall:String = "";
}

private typedef CabinetPlacement = {
  final cabinet:Int;
  final id:String;
  final labelPrefix:String;
  final along:Float;
  final wallFace:Float;
  final sign:Int;
}

/** Straight base-cabinet runs and CNC panel-blank extraction powered by `CabinetModel`. */
class BaseCabinets implements WallContribution {
  static final STANDARD_PLAN = Once<CabinetPlan>();

  static function standardPlan():CabinetPlan
    return STANDARD_PLAN.get(() -> CabinetModel.plan(CabinetModel.standardBaseSpec()));

  public function new() {}

  public function resolve(wall:Wall, storey:Storey):Array<WallComponent>
    return [for (part in parts(wall, storey)) part.component];

  public static function parts(wall:Wall, storey:Storey):Array<CabinetPart> {
    final result:Array<CabinetPart> = [];
    for (run in wall.allCabinetRuns()) {
      for (part in partsForRun(wall, storey, run)) result.push(part);
    }
    return result;
  }

  /** Project one wall-hosted floor or overhead `CabinetRun` into placed CNC `CabinetPart` panel blanks. */
  public static function partsForRun(wall:Wall, storey:Storey, run:CabinetRun):Array<CabinetPart> {
    final result:Array<CabinetPart> = [];
    final slots = run.resolvedSlots();
    final start = run.along - wall.startTrim;
    final span = run.spanMm() * 1.0;
    final maxHeight = run.maxHeightMm() * 1.0;
    final runTop = run.elevationMm * 1.0 + maxHeight;
    if (slots.length < 1 || start < 0 || start + span > wall.span() || runTop > storey.clearHeight)
      throw Exception('${name(run)} does not fit its host wall');

    var cursor = start;
    for (slot in slots) {
      final slotEnd = cursor + slot.widthMm;
      final slotBase = run.elevationMm * 1.0;
      final slotTop = slotBase + CabinetRun.slotHeightMm(slot.kind);
      for (opening in wall.openings) {
        final x = opening.along - wall.startTrim;
        final oTop = opening.sill * 1.0 + opening.height;
        if (opening.sill < slotTop && oTop > slotBase && x < slotEnd && x + opening.width > cursor)
          throw Exception('${name(run)} intersects opening #${opening.id}');
      }
      cursor = slotEnd;
    }

    final sign = run.positiveSide ? 1 : -1;
    final wallFace = wall.assembly.thickness / 2;
    if (run.slots.length == 0 && !run.isWallRun()) {
      final width = CabinetModel.STANDARD_WIDTH_MM;
      final plan = standardPlan();
      for (i in 0...run.count) {
        final id = run.id + "/cabinet/" + (i + 1);
        appendPlan(result, plan, {
          cabinet: i + 1,
          id: id,
          labelPrefix: run.label + " / " + (i + 1),
          along: start + i * width,
          wallFace: wallFace,
          sign: sign
        });
      }
      return result;
    }

    final facing = if (wall.vertical) {
      run.positiveSide ? "west" : "east";
    } else {
      run.positiveSide ? "north" : "south";
    };
    var along = start;
    for (i in 0...slots.length) {
      final slot = slots[i];
      final effectiveKind = run.isWallRun() ? CabinetSlotKind.Wall : slot.kind;
      final isWall = effectiveKind == CabinetSlotKind.Wall;
      final modelKind = switch effectiveKind {
        case Wall: "wall_unit";
        case Sink: "sink_base";
        case Hob: "hob_base";
        case Tall: "tall";
        case Base | Drawer: "base";
      };
      final depthMm = isWall ? 320.0 : CabinetModel.STANDARD_DEPTH_MM;
      final totalHeightMm = CabinetRun.slotHeightMm(effectiveKind) * 1.0;
      final plinthMm = isWall ? 0.0 : CabinetModel.STANDARD_TOE_MM;
      final carcassHeightMm = isWall ? totalHeightMm : totalHeightMm - plinthMm;
      final hasShelves = slot.shelves > 0 && switch effectiveKind {
        case Sink | Drawer: false;
        case Base | Hob | Tall | Wall: true;
      };
      final spec = CabinetSpec(modelKind, slot.widthMm * 1.0, depthMm, carcassHeightMm, plinthMm,
        CabinetModel.MODULAR_PLINTH_RECESS_MM, CabinetModel.PANEL_THICKNESS_MM, CabinetModel.BACK_THICKNESS_MM,
        "slab", facing, false, hasShelves, true,
        isWall ? run.elevationMm * 1.0 : CabinetModel.WALL_UNIT_ELEVATION_MM);
      final plan = CabinetModel.plan(spec);
      final id = run.id + "/cabinet/" + (i + 1);
      final slotLabel = slot.label != "" ? slot.label : '${i + 1}';
      appendPlan(result, plan, {
        cabinet: i + 1,
        id: id,
        labelPrefix: '${name(run)} / $slotLabel',
        along: along,
        wallFace: wallFace,
        sign: sign
      });
      along += slot.widthMm;
    }
    return result;
  }

  /** The run as its author named it, or by its ID when it has no name. */
  static function name(run:CabinetRun):String {
    if (run.label != "") return run.label;
    return run.isWallRun() ? 'Wall run #${run.id}' : 'Base run #${run.id}';
  }

  /** A single standard cabinet in local coordinates for independent cut schedules. */
  public static function standardParts(id:String, label:String):Array<CabinetPart>
    return fromPlan(standardPlan(), id, label);

  /** Project any canonical `CabinetPlan` into CNC `CabinetPart` panel blanks in wall-local or cabinet-local space. */
  public static function fromPlan(plan:CabinetPlan, id:String, label:String, cabinet:Int = 1, along:Float = 0.0,
      wallFace:Float = 0.0, sign:Int = 1):Array<CabinetPart> {
    final result:Array<CabinetPart> = [];
    appendPlan(result, plan, {
      cabinet: cabinet,
      id: id,
      labelPrefix: label,
      along: along,
      wallFace: wallFace,
      sign: sign
    });
    return result;
  }

  /** Derive CNC `CabinetPart` panel blanks from any `CabinetSpec`. */
  public static function fromSpec(spec:CabinetSpec, id:String, label:String, cabinet:Int = 1, along:Float = 0.0,
      wallFace:Float = 0.0, sign:Int = 1):Array<CabinetPart>
    return fromPlan(CabinetModel.plan(spec), id, label, cabinet, along, wallFace, sign);

  /** Derive CNC `CabinetPart` panel blanks directly from ADR-006 `KitchenCabinetBlueprintParams`. */
  public static function fromBlueprint(params:KitchenCabinetBlueprintParams, id:String = "cabinet/1",
      label:String = "Kitchen Cabinet", cabinet:Int = 1):Array<CabinetPart>
    return fromPlan(CabinetModel.plan(CabinetModel.fromBlueprintParams(params)), id, label, cabinet);

  /** Total gross board area in square metres across a list of `CabinetPart` blanks. */
  public static function boardAreaM2(parts:Array<CabinetPart>):Float {
    var total = 0.0;
    for (part in parts) total += part.areaM2();
    return CabinetModel.round3(total);
  }

  static function appendPlan(result:Array<CabinetPart>, plan:CabinetPlan, placement:CabinetPlacement):Void {
    for (panel in plan.panels) {
      final offset = placement.sign * (placement.wallFace + panel.y + panel.sizeY / 2);
      final component = WallComponent(placement.id + "/" + panel.key, placement.labelPrefix + " / " + panel.label,
        placement.along + panel.x, panel.z, panel.sizeX, panel.sizeZ, panel.sizeY, offset:);
      result.push(CabinetPart(component, panel.cutLength, panel.cutWidth, panel.thickness, panel.material,
        placement.cabinet));
    }
  }

  static function appendCsvRows(csv:StringBuilder, storey:String, wall:String, parts:Array<CabinetPart>):Void {
    for (part in parts)
      csv.append('$storey,$wall,${part.component.id},${part.material},${part.length},${part.width},${part.thickness}\n');
  }

  /** CSV cut list for all wall-hosted base cabinet runs in a `Building`. */
  public static function cutList(building:Building):String {
    final csv = StringBuilder();
    csv.append("storey,wall,part,material,length_mm,width_mm,thickness_mm\n");
    for (storey in building.storeys) {
      for (wall in storey.walls)
        appendCsvRows(csv, storey.id, wall.id, parts(wall, storey));
    }
    return csv.toString();
  }

  /** CSV cut list for one or more ADR-006 `KitchenCabinetBlueprint` entries using the exact same schema. */
  public static function cutListForBlueprints(entries:Array<BlueprintCabinetEntry>):String {
    final csv = StringBuilder();
    csv.append("storey,wall,part,material,length_mm,width_mm,thickness_mm\n");
    for (i in 0...entries.length) {
      final entry = entries[i];
      appendCsvRows(csv, entry.storey, entry.wall, fromBlueprint(entry.params, entry.id, entry.label, i + 1));
    }
    return csv.toString();
  }
}
