package app.bim;

import archkit.OpeningSchedule;
import archkit.OpeningSchedule.OpeningQuery;
import archkit.Plan;
import archkit.RoomSchedule;
import archkit.RoomSchedule.RoomQuery;
import archkit.Schedules;
import bimkit.core.QuantityQuery;
import bimkit.core.QuantitySchedule;
import bimkit.core.QuantitySchedule.QuantityRow;
import bimkit.core.QuantitySchedule.QuantitySummary;

/** Session filters survive rebuilds, including temporary missing IDs during undo. */
class QuantityState implements std.Observable {
  public private(set) var schedule:Null<QuantitySchedule>;
  public private(set) var summary:Null<QuantitySummary>;
  public private(set) var query = new QuantityQuery();
  public private(set) var selected:Null<QuantityRow>;
  public var status = "";

  public private(set) var checks:Null<archkit.RoomNumbering>;
  public var reviewing = false;
  public private(set) var mode = "materials";
  public var roomFinishes = false;
  public var roomMode:Bool {
    get return mode == "rooms";
  }

  /** Effective room columns: saved schedule columns, finish columns when `roomFinishes` is on, or standard columns. */
  public function roomColumns(?named:archkit.BuildingInput.ScheduleInput):Array<String> {
    if (named != null) return Schedules.columns(named);
    return roomFinishes ? RoomSchedule.finishColumns() : RoomSchedule.columns();
  }
  public private(set) var openings:Null<OpeningSchedule>;
  public var openingId = "";
  var savedOpenings = new OpeningQuery("doors");
  public private(set) var rooms:Null<RoomSchedule>;
  public private(set) var roomQuery = new RoomQuery();
  public private(set) var roomId = "";
  public private(set) var editingRoom = false;
  public var roomName = "";
  public var roomNumber = "";
  public var roomUse = "";

  public function selectRoom(id:String):Void {
    editingRoom = false;
    status = "";
    roomId = id;
  }

  public function editRoom(row:archkit.RoomSchedule.RoomLine):Void {
    final plan = current;
    if (plan == null || row.id != roomId) return;
    roomName = row.name;
    roomNumber = plan.roomNumber(row.id);
    roomUse = row.use;
    editingRoom = true;
  }

  var savedRooms = new RoomQuery();
  var current:Null<Plan>;

  public private(set) var active = "";
  public var title = "";
  public var confirming = false;
  var savedTitle = "";
  var saved = new QuantityQuery();

  public function new() {}

  static function same(a:QuantityQuery, b:QuantityQuery):Bool
    return a.level == b.level && a.category == b.category && a.material == b.material && a.assembly == b.assembly;

  function sameRooms(q:RoomQuery):Bool
    return q.level == savedRooms.level && q.use == savedRooms.use && q.groupBy == savedRooms.groupBy;

  public function modified():Bool {
    final cuts = openings;
    return title.trim() != savedTitle || (cuts != null ? !cuts.query.same(savedOpenings)
      : roomMode ? !sameRooms(roomQuery) : !same(query, saved));
  }

  public function choose(plan:Plan, id:String):Void {
    final item = Schedules.find(plan, id);
    current = plan;
    if (item != null) {
      mode = item.type;
      roomFinishes = item.type == "rooms"
        && item.columns.exists(c -> c == "floorFinish" || c == "wallFinish" || c == "skirting" || c == "ceiling");
    } else if (id == ":room-finishes") {
      mode = "rooms";
      roomFinishes = true;
    } else {
      mode = id.startsWith(":") ? id.removePrefix(":") : "materials";
      roomFinishes = false;
    }
    openings = null;
    openingId = "";
    selectRoom("");
    active = item == null ? "" : id;
    savedTitle = item == null ? "" : item.header.labels[0];
    savedRooms = item == null || !roomMode ? new RoomQuery() : RoomSchedule.query(item);
    savedOpenings = item != null && OpeningSchedule.supports(mode)
      ? OpeningSchedule.fromDefinition(item) : new OpeningQuery(mode);
    saved = item == null || mode != "materials" ? new QuantityQuery() : Schedules.query(item);
    title = savedTitle;
    selected = null;
    if (OpeningSchedule.supports(mode)) applyOpenings(savedOpenings);
    else if (roomMode) applyRooms(savedRooms);
    else apply(saved);
  }

  public function close():Void {
    selected = null;
    current = null;
    openingId = "";
    selectRoom("");
    rooms = null;
    checks = null;
    reviewing = false;
    schedule = null;
    summary = null;
  }

  public function refresh(plan:Plan):Void {
    current = plan;
    editingRoom = false;
    schedule = null;
    // Keep unsaved filters across geometry edits. Reload changes to the saved definition on undo/redo.
    final item = Schedules.find(plan, active);
    final cuts = openings;
    if (active != "" && (item == null || item.header.labels[0] != savedTitle || item.type != mode
      || (OpeningSchedule.supports(mode) ? !OpeningSchedule.fromDefinition(item).same(savedOpenings)
      : roomMode ? !sameRooms(RoomSchedule.query(item)) : !same(Schedules.query(item), saved)))) {
      choose(plan, active);
    }
    else if (OpeningSchedule.supports(mode)) applyOpenings(cuts?.query ?? savedOpenings);
    else if (roomMode) applyRooms(roomQuery);
    else apply(query);
  }

  public function applyOpenings(next:OpeningQuery):Void {
    final plan = current;
    if (plan == null) return;
    confirming = false;
    status = "";
    summary = null;
    rooms = null;
    checks = null;
    reviewing = false;
    final result = new OpeningSchedule(plan, next);
    openings = result;
    for (row in result.lines) {
      if (row.id == openingId) return;
    }
    openingId = "";
  }

  public function applyRooms(next:RoomQuery):Void {
    confirming = false;
    status = "";
    summary = null;
    roomQuery = next;
    final plan = current;
    if (plan == null) return;
    final result = new RoomSchedule(plan, next);
    rooms = result;
    checks = new archkit.RoomNumbering(plan, next);
    reviewing = false;
    for (row in result.lines) {
      if (row.id == roomId) return;
    }
    selectRoom("");
  }

  public function materialElements(row:QuantityRow):Array<String> {
    final ids:Array<String> = [];
    for (id in row.elements) {
      final ceiling = id.contains(":derived:ceiling-");
      final skirting = id.contains(":derived:skirting-");
      final pair = id.splitOnce(skirting ? ":derived:skirting-" : ceiling ? ":derived:ceiling-" : ":derived:finish-");
      final plan = current;
      final parts = pair == null || plan == null ? null : (skirting ? plan.building.skirtings : ceiling
        ? plan.building.roomCeilings : plan.building.floorFinishes).get(pair.before);
      if (parts == null) ids.push("hxon:" + id);
      else for (part in parts) ids.push("hxon:" + part.id);
    }
    return ids;
  }

  public function roomElements():Array<String> {
    final ids:Array<String> = [];
    final plan = current;
    if (plan == null || roomId == "") return ids;
    for (level in plan.levels) {
      for (panel in level.slabs) {
        if (panel.space.id == roomId) ids.push("hxon:" + panel.id);
      }
    }
    if (ids.length == 0) {
      for (level in plan.levels) {
        for (wall in level.walls) {
          if (wall.owner == roomId || wall.neighbor == roomId) ids.push("hxon:" + wall.id);
        }
      }
    }
    return ids;
  }

  public function setLevel(id:String):Void
    apply(new QuantityQuery(level: id, category: query.category, assembly: query.assembly, material: query.material));

  public function setAssembly(id:String):Void
    apply(new QuantityQuery(level: query.level, category: query.category, assembly: id, material: query.material));

  public function setMaterial(key:String):Void
    apply(new QuantityQuery(level: query.level, category: query.category, assembly: query.assembly, material: key));

  public function setCategory(category:Null<bimkit.core.QuantityQuery.ElementCategory>):Void
    apply(new QuantityQuery(level: query.level, category:, assembly: query.assembly,
      material: query.material));

  public function apply(next:QuantityQuery):Void {
    confirming = false;
    rooms = null;
    checks = null;
    reviewing = false;
    final plan = current;
    if (schedule == null && plan != null) schedule = new QuantitySchedule(plan.building);
    query = next;
    status = "";
    final data = schedule;
    if (data == null) return;
    final result = data.summarize(next);
    summary = result;
    final key = selected?.key;
    selected = null;
    if (key != null) {
      for (row in result.rows) {
        if (row.key == key) selected = row;
      }
    }
  }

  public function toggle(row:QuantityRow):Void selected = selected?.key == row.key ? null : row;

  public function reset():Void {
    selected = null;
    selectRoom("");
    openingId = "";
    if (OpeningSchedule.supports(mode)) applyOpenings(new OpeningQuery(mode));
    else if (roomMode) applyRooms(new RoomQuery());
    else apply(new QuantityQuery());
  }
}
