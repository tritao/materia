package materia.bim.ui;

import materia.bim.core.Building;
import materia.bim.ui.ArchitectureWorkbenchHooks.FramingFindingInspector;
import materia.building.BuildingWarnings;
import materia.building.BuildingWarnings.BuildingWarning;
import materia.framing.ConnectionAudit;
import materia.framing.ResolvedFraming;

/**
 * Editor navigation controller for building warnings. Delegates warning aggregation and counting to
 * `materia.building.BuildingWarnings` and moves the active editor session to the selected element.
 */
class BuildingChecks {

  // Panels ask for the warnings while they build, so the audit of an accepted building is kept outside observed state.
  var audited:Null<Building>;
  var framing:Array<BuildingWarning> = [];
  var millwork:Array<BuildingWarning> = [];

  public function new(final state:ArchitectureSession) {}

  public function count():Int {
    refreshAudits();
    var total = state.plan.building.drainageIssues.length + framing.length + millwork.length;
    for (level in state.plan.levels) total += state.plan.warnings(level).count;
    return total;
  }

  /** The warnings of every level, from the lowest level up, then site, steel frame, and millwork MEP checks. */
  public function all():Array<BuildingWarning> {
    refreshAudits();
    return BuildingWarnings.planWarnings(state.plan)
      .concat(BuildingWarnings.drainageWarnings(state.plan.building))
      .concat(framing)
      .concat(millwork);
  }

  function refreshAudits():Void {
    final current = state.plan.building;
    if (audited != current) {
      if (ResolvedFraming.connected(current)) {
        final existing = state.geometry.framing;
        final resolved = existing != null && existing.building == current ? existing : ResolvedFraming(current);
        framing = BuildingWarnings.framingWarnings(current, ConnectionAudit(resolved));
      }
      else {
        framing = [];
      }
      millwork = BuildingWarnings.millworkWarnings(state.plan);
      audited = current;
    }
  }

  /** Shows the warned element's level and centres the plan on the element. Returns what to select, or null. */
  function locateWarned(warning:BuildingWarning):Null<String> {
    state.selectFloor(warning.levelId);
    final level = state.plan.levels[state.floorIndex];
    final id = warning.elementId;
    if (level.id != warning.levelId) return null;
    final room = level.spaces.find(s -> s.id == id);
    if (room != null) {
      state.camera.locateRegion(room.x, room.y, room.x + room.width, room.y + room.depth);
      return level.slabs.find(panel -> panel.space.id == id)?.id;
    }
    for (wall in level.walls) {
      final matchedRun = wall.allCabinetRuns().find(r -> r.id == id);
      if (wall.id == id || matchedRun != null) {
        final footprint = matchedRun != null ? materia.arch.PlanDrawing.cabinetFootprint(wall, matchedRun)
          : materia.arch.PlanDrawing.cabinets(wall);
        if (footprint != null) {
          state.camera.locateRegion(footprint.west, footprint.south, footprint.east, footprint.north);
        } else {
          state.camera.locateRegion(wall.left(), wall.bottom(), wall.right(), wall.top());
        }
        return matchedRun?.id ?? wall.cabinetRun?.id ?? wall.id;
      }
      for (cut in wall.openings) {
        if (cut.id == id) {
          final centre = cut.along + cut.width / 2;
          final x = wall.x + (wall.vertical ? 0.0 : centre);
          final y = wall.y + (wall.vertical ? centre : 0.0);
          final dx = wall.vertical ? 0.5 : 0.0;
          final dy = wall.vertical ? 0.0 : 0.5;
          // The rooms on both sides show what is in the way and where else the opening could go.
          final rooms = [for (adjacent in [
            materia.arch.PlanDrawing.room(level, x - dx, y - dy),
            materia.arch.PlanDrawing.room(level, x + dx, y + dy)
          ]) if (adjacent != null) adjacent];
          var left = x;
          var right = x;
          var bottom = y;
          var top = y;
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
            final dx = part.end.x - part.start.x;
            final dy = part.end.y - part.start.y;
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
      case MillworkIssue(_): showElement(warning);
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
      if (bench is FramingFindingInspector) {
        bench.inspectFramingFinding(state, state.session.sceneSurface, index);
      }
    }
  }

  /** Selects the element of a warning on the plan. */
  function showElement(warning:BuildingWarning):Void {
    if (state.tool != "Select") state.setTool("Select");
    final element = locateWarned(warning);
    // A room without a floor of its own is selected in the plan alone.
    state.localRoom = element == null ? warning.elementId : "";
    _ = state.session.sceneSurface.select(element == null ? "scene" : "hxon:" + element);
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
    var west = hit.x;
    var east = west;
    var south = hit.y;
    var north = south;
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
