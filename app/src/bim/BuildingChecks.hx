package app.bim;

import app.ArchitectureInspector;
import app.ArchitectureSession;
import app.FramingInspector;
import app.plugins.LgsWorkbench;
import app.workbench.ArchitectureWorkbenchAdapter;
import bimkit.core.Building;
import framingkit.ConnectionAudit;
import framingkit.ResolvedFraming;

/** Where a warning leads. */
enum WarningTarget {
  /** A room or an opening on the plan. */
  PlanElement;
  /** An entry of the building's drainage issues. */
  DrainageIssue(index:Int);
  /** An entry of the connection audit's errors and reviews. */
  FramingIssue(index:Int);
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
 * The checks of the whole building: the warnings of its levels, drainage and steel frame, and the way from a warning to
 * the element it is about. The session holds what is shown; this class only moves it there.
 */
class BuildingChecks {
  final state:ArchitectureSession;

  // Panels ask for the warnings while they build, so the audit of an accepted building is kept outside observed state.
  var audited:Null<Building>;
  var framing:Array<BuildingWarning> = [];

  public function new(state:ArchitectureSession) {
    this.state = state;
  }

  public function count():Int {
    var total = state.plan.building.drainageIssues.length + framingWarnings().length;
    for (level in state.plan.levels) total += state.plan.warnings(level).count;
    return total;
  }

  /** The warnings of every level, from the lowest level up, then those of the site and of the steel frame. */
  public function all():Array<BuildingWarning>
    return planWarnings().concat(drainageWarnings()).concat(framingWarnings());

  function framingWarnings():Array<BuildingWarning> {
    final current = state.plan.building;
    if (audited != current) {
      framing = ResolvedFraming.connected(current) ? list(current, FramingInspector.audit(state)) : [];
      audited = current;
    }
    return framing;
  }

  /** One warning for each kind of issue on a wall, floor or roof, however many of its members have it. */
  static function list(building:Building, audit:ConnectionAudit):Array<BuildingWarning> {
    final issues = audit.findings.filter(f -> f.severity != "info");
    final groups = new Map<String, {first:Int, count:Int}>();
    for (i => issue in issues) {
      final key = host(issue) + "/" + issue.code;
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
        elementLabel: hostLabel(building, host(issue)),
        reason: FramingInspector.words(issue.code) + (group.count > 1 ? " (" + group.count + ")" : "")
          + ": " + issue.detail
      }
    }];
  }

  static function host(issue:AuditFinding):String return issue.host.split("/")[0];

  static function hostLabel(building:Building, id:String):String {
    for (level in building.storeys) {
      final wall = level.walls.find(w -> w.id == id);
      if (wall != null) return level.label + " / " + wall.label;
      final panel = level.horizontalPanels().find(p -> p.id == id);
      if (panel != null) return level.label + " / " + panel.space.label + " floor";
    }
    return building.roofs.find(r -> r.spec.id == id)?.spec?.label ?? "Steel frame";
  }

  function drainageWarnings():Array<BuildingWarning>
    return [for (i => issue in state.plan.building.drainageIssues) {
      target: DrainageIssue(i),
      levelId: "site",
      levelLabel: "Site & Drainage",
      elementId: "" + (i + 1),
      elementLabel: ArchitectureInspector.drainageSummary(issue.kind),
      reason: issue.message
    }];

  function planWarnings():Array<BuildingWarning>
    return [for (level in state.plan.levels) for (entry in state.plan.warnings(level).entries()) {
      target: PlanElement,
      levelId: level.id,
      levelLabel: level.label,
      elementId: entry.id,
      elementLabel: warnedLabel(level, entry.id),
      reason: entry.reason
    }];

  function warnedLabel(level:bimkit.core.Storey, id:String):String {
    final room = level.spaces.find(s -> s.id == id);
    if (room != null) return state.plan.roomLabel(level, room);
    final tag = state.plan.openingTag(id);
    for (wall in level.walls) {
      for (cut in wall.openings) {
        if (cut.id == id)
          return tag == "" ? cut.label : cut.label + " " + tag;
      }
    }
    for (polygon in level.polygons) {
      for (part in polygon.parts) {
        for (cut in part.openings) {
          if (cut.id == id)
            return tag == "" ? cut.label : cut.label + " " + tag;
        }
      }
    }
    return "#" + id;
  }

  /** Shows the warned element's level and centres the plan on the element. Returns what to select, or null. */
  function locateWarned(warning:BuildingWarning):Null<String> {
    state.selectFloor(warning.levelId);
    final level = state.plan.levels[state.floorIndex], id = warning.elementId;
    if (level.id != warning.levelId) return null;
    final room = level.spaces.find(s -> s.id == id);
    if (room != null) {
      state.camera.locateRegion(room.x, room.y, room.x + room.width, room.y + room.depth);
      return level.slabs.find(panel -> panel.space.id == id)?.id;
    }
    for (wall in level.walls) {
      for (cut in wall.openings) {
        if (cut.id == id) {
          final centre = cut.along + cut.width / 2;
          final x = wall.x + (wall.vertical ? 0.0 : centre), y = wall.y + (wall.vertical ? centre : 0.0);
          final dx = wall.vertical ? 0.5 : 0.0, dy = wall.vertical ? 0.0 : 0.5;
          // The rooms on both sides show what is in the way and where else the opening could go.
          final rooms = [for (adjacent in [
            archkit.PlanDrawing.room(level, x - dx, y - dy),
            archkit.PlanDrawing.room(level, x + dx, y + dy)
          ]) if (adjacent != null) adjacent];
          var left = x, right = x, bottom = y, top = y;
          for (adjacent in rooms) {
            left = Math.min(left, adjacent.x);
            bottom = Math.min(bottom, adjacent.y);
            right = Math.max(right, adjacent.x + adjacent.width);
            top = Math.max(top, adjacent.y + adjacent.depth);
          }
          state.camera.locateRegion(left, bottom, right, top);
          return id;
        }
      }
    }
    for (polygon in level.polygons) {
      for (part in polygon.parts) {
        for (cut in part.openings) {
          if (cut.id == id) {
            final dx = part.end.x - part.start.x, dy = part.end.y - part.start.y;
            final share = (cut.along + cut.width / 2) / Math.max(1, Math.sqrt(dx * dx + dy * dy));
            state.camera.locate(part.start.x + dx * share, part.start.y + dy * share);
            return id;
          }
        }
      }
    }
    return null;
  }

  /** Goes to what a warning is about, with the tools that deal with it. */
  public function show(warning:BuildingWarning):Void {
    state.closePopovers();
    switch warning.target {
      case PlanElement: showElement(warning);
      case DrainageIssue(index): showDrainage(index);
      case FramingIssue(index): showFraming(index);
    }
  }

  function showDrainage(index:Int):Void {
    // The simple toolbar has no Terrain tool to show as the one in use.
    state.simpleMode = false;
    state.setTool("Terrain");
    locateDrainage(index);
  }

  /** Turns the framing controls on and marks the issue in the 3D view. */
  function showFraming(index:Int):Void {
    if (state.draft != state.accepted) {
      state.setStatus("Resolve or revert the text in Code first.");
      return;
    }
    state.simpleMode = false;
    if (state.tool != "Select") state.setTool("Select");
    for (bench in state.workbenches.all()) {
      if (bench is ArchitectureWorkbenchAdapter) {
        final lgs = bench.workbench;
        if (!(lgs is LgsWorkbench)) continue;
        if (!lgs.active()) lgs.toggle(state, state.session.scene);
        if (lgs.automatic) lgs.cancelLayout();
        lgs.inspectFinding(state, state.session.scene, index);
      }
    }
  }

  /** Selects the element of a warning on the plan. */
  function showElement(warning:BuildingWarning):Void {
    if (state.tool != "Select") state.setTool("Select");
    final element = locateWarned(warning);
    // A room without a floor of its own is selected in the plan alone.
    state.code.localRoom = element == null ? warning.elementId : "";
    _ = state.session.scene.select(element == null ? "scene" : "hxon:" + element);
  }

  /** Goes to a room that needs a door, ready to place one. */
  public function addDoorFor(warning:BuildingWarning):Void {
    state.closePopovers();
    state.setTool("Door");
    _ = locateWarned(warning);
  }

  public function locateDrainage(index:Int):Void {
    final issues = state.plan.building.drainageIssues;
    if (state.tool != "Terrain" || index >= issues.length) return;
    if (index < 0) {
      state.fit();
      return;
    }
    state.beginSurveyPath(-2);
    state.showFloor(0);
    state.platformId = "";
    state.setDrainageIssue(index);
    state.camera.locate(issues[index].x, issues[index].y);
  }

  /** Cuts a section through the channel of the drainage issue in view. */
  public function showChannelSection():Void {
    if (state.drainageIssue < 0 || state.drainageIssue >= state.plan.building.drainageIssues.length) return;
    final hit = state.plan.building.drainageIssues[state.drainageIssue];
    if (hit.volumes.length == 0) return;
    var west = hit.x, east = west, south = hit.y, north = south;
    for (piece in hit.volumes) {
      for (p in piece.poly) {
        west = Math.min(west, p.x);
        east = Math.max(east, p.x);
        south = Math.min(south, p.y);
        north = Math.max(north, p.y);
      }
    }
    // Slice across the shorter dimension. Leave saved sections untouched.
    final alongX = east - west < north - south;
    state.setTool("Section");
    state.section.detach();
    if (state.section.alongX != alongX) state.section.turn();
    state.section.show(Math.round(alongX ? hit.y : hit.x));
    state.section.camera.locate(alongX ? hit.x : hit.y, hit.from.z);
    state.section.camera.zoomAt(0, 0, 3);
  }
}
