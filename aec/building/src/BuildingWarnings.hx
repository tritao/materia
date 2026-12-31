package materia.building;

import materia.arch.Plan;
import materia.bim.core.Building;
import materia.bim.core.Storey;
import materia.building.BuildingMillworkSummary.BuildingMillworkOrigin;
import materia.building.BuildingSteel.BuildingSteelFinding;
import materia.building.BuildingSteel.BuildingSteelReport;

/** Where a warning leads. */
enum WarningTarget {
  /** A room or an opening on the plan. */
  PlanElement;
  /** An entry of the building's drainage issues. */
  DrainageIssue(index:Int);
  /** An entry of the connection audit's errors and reviews. */
  FramingIssue(index:Int);
  /** An entry of the building's cabinetry-vs-MEP coordination audit. */
  MillworkIssue(index:Int);
}

/** A check of the whole building that did not pass, and the element it is about. The site and the frame are levels. */
typedef BuildingWarning = {
  final target:WarningTarget;
  final levelId:String;
  final levelLabel:String;
  final elementId:String;
  final elementLabel:String;
  final reason:String;
}

/**
 * Pure headless building warning aggregation across storeys (rooms and openings), site drainage,
 * structural steel framing connection audits, and cabinetry-vs-MEP clearances.
 */
class BuildingWarnings {
  /** Total count of warnings across all levels, drainage issues, steel framing audits, and millwork MEP checks. */
  public static function count(plan:Plan, ?domains:BuildingDomains):Int {
    var total = plan.building.drainageIssues.length
      + framingWarnings(plan.building, audited(plan.building, domains)).length
      + millworkWarnings(millworkOf(plan, domains)).length;
    for (level in plan.levels) total += plan.warnings(level).count;
    return total;
  }

  /** All warnings of every level from lowest up, followed by site drainage, steel framing, and millwork MEP checks. */
  public static function all(plan:Plan, ?domains:BuildingDomains):Array<BuildingWarning>
    return planWarnings(plan).concat(drainageWarnings(plan.building))
      .concat(framingWarnings(plan.building, audited(plan.building, domains)))
      .concat(millworkWarnings(millworkOf(plan, domains)));

  /** Warnings from cabinetry-vs-MEP clearance audits across all wall cabinet runs and kitchen millwork. */
  public static function millworkWarnings(report:BuildingMillworkSummary):Array<BuildingWarning> {
    if (report.issues.length == 0) return [];
    final originByUnit = Map<String, BuildingMillworkOrigin>();
    for (origin in report.origins) originByUnit.set(origin.unitId, origin);
    return [for (i => issue in report.issues) {
      final origin = originByUnit.get(issue.unitId);
      {
        target: MillworkIssue(i),
        levelId: origin?.levelId ?? "millwork",
        levelLabel: origin != null ? '${origin.levelLabel} · Millwork' : "Millwork",
        elementId: origin?.hostId ?? issue.unitId,
        elementLabel: origin != null ? '${origin.label} (${origin.hostLabel})' : issue.unitId,
        reason: issue.message
      }
    }];
  }

  static function audited(building:Building, domains:Null<BuildingDomains>):Null<BuildingSteelReport> {
    final steel = domains?.steel;
    return steel != null && steel.connected(building) ? steel.audit(building) : null;
  }

  static function millworkOf(plan:Plan, domains:Null<BuildingDomains>):BuildingMillworkSummary
    return domains?.millwork?.summarize(plan) ?? BuildingMillworkSummary.empty();

  /** Warnings from each storey's room and opening checks. */
  public static function planWarnings(plan:Plan):Array<BuildingWarning>
    return [for (level in plan.levels) for (entry in plan.warnings(level).entries()) {
      target: PlanElement,
      levelId: level.id,
      levelLabel: level.label,
      elementId: entry.id,
      elementLabel: warnedLabel(plan, level, entry.id),
      reason: entry.reason
    }];

  /** Warnings from site drainage analysis on `building`. */
  public static function drainageWarnings(building:Building):Array<BuildingWarning>
    return [for (i => issue in building.drainageIssues) {
      target: DrainageIssue(i),
      levelId: "site",
      levelLabel: "Site & Drainage",
      elementId: "" + (i + 1),
      elementLabel: drainageSummary(issue.kind),
      reason: issue.message
    }];

  /** One warning for each kind of issue on a wall, floor or roof, however many of its members have it. */
  public static function framingWarnings(building:Building, audit:Null<BuildingSteelReport>):Array<BuildingWarning> {
    if (audit == null) return [];
    final issues = audit.findings.filter(f -> f.severity != "info");
    final groups = Map<String, {first:Int, count:Int}>();
    for (i => issue in issues) {
      final key = findingHost(issue) + "/" + issue.code;
      final group = groups.get(key);
      if (group == null) groups.set(key, {first: i, count: 1});
      else groups.set(key, {first: group.first, count: group.count + 1});
    }
    return [for (key => group in groups) {
      final issue = issues[group.first];
      {
        target: FramingIssue(group.first),
        levelId: "framing",
        levelLabel: "Steel framing",
        elementId: key,
        elementLabel: hostLabel(building, findingHost(issue)),
        reason: auditCodeWords(issue.code) + (group.count > 1 ? " (" + group.count + ")" : "") + ": " + issue.detail
      }
    }];
  }

  /** Human-readable label for a room or opening warned on `level`. */
  public static function warnedLabel(plan:Plan, level:Storey, id:String):String {
    final room = level.spaces.find(s -> s.id == id);
    if (room != null) return plan.roomLabel(level, room);
    final tag = plan.openingTag(id);
    for (wall in level.walls) {
      for (cut in wall.openings) {
        if (cut.id == id) return tag == "" ? cut.label : cut.label + " " + tag;
      }
    }
    for (polygon in level.polygons) {
      for (part in polygon.parts) {
        for (cut in part.openings) {
          if (cut.id == id) return tag == "" ? cut.label : cut.label + " " + tag;
        }
      }
    }
    return "#" + id;
  }

  /** Human-readable label for a framing host (wall, horizontal panel, or roof) on `building`. */
  public static function hostLabel(building:Building, id:String):String {
    for (level in building.storeys) {
      final wall = level.walls.find(w -> w.id == id);
      if (wall != null) return level.label + " / " + wall.label;
      final panel = level.horizontalPanels().find(p -> p.id == id);
      if (panel != null) return level.label + " / " + panel.space.label + " floor";
    }
    return building.roofs.find(r -> r.spec.id == id)?.spec?.label ?? "Steel frame";
  }

  /** Short label describing a site drainage issue kind. */
  public static function drainageSummary(kind:String):String return switch kind {
    case "disconnected": "Not connected";
    case "trappedPipe": "Pipe to low point";
    case "trapped": "Trapped runoff";
    case "crossing": "Crosses building";
    case "foundation": "Enters foundation";
    case "channelFoundation": "Cuts foundation";
    case "channelBuilding": "Enters building";
    default: "Check drainage";
  }

  /** Format a framing audit code such as `LIP_NOTCH` into words: `"Lip notch"`. */
  public static function auditCodeWords(code:String):String {
    if (code == "") return "";
    final next = code.indexAfter(code.startIndex());
    return code.slice(code.startIndex(), next).toUpperCase() + code.slice(next).toLowerCase().replace("_", " ");
  }

  static function findingHost(issue:BuildingSteelFinding):String return issue.host.split("/")[0];
}
