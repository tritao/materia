package materia.arch.commands;

import materia.arch.BuildingExtension;
import materia.arch.Plan;
import materia.arch.PlanTransaction;
import materia.arch.commands.ArchCommandService;
import materia.bim.core.Boundary.Face;
import materia.project.HxonInput;
import std.bytes.Bytes;
import std.fs.Files;

/** Holds the open plan and its undo history, and carries out the building commands on it. */
class ArchCommandHandler implements ArchCommandService {
  static inline final HISTORY_LIMIT = 100;

  /** The open plan, for a caller to show or save. */
  public private(set) var plan:Null<Plan>;

  /** The text to keep in the file `path` for the source of the open plan, or why it cannot be kept there. */
  final written:(path:String, source:String) -> Result<String, String>;
  final buildingExtensions:Array<BuildingExtension>;
  final undone:Array<Plan> = [];
  final done:Array<Plan> = [];

  /** A plan composed from several files passes `written`, so that saving it does not merge them into one. */
  public function new(?plan:Plan, escaping ?written:(path:String, source:String) -> Result<String, String>,
      ?buildingExtensions:Array<BuildingExtension>) {
    this.plan = plan;
    this.written = written ?? (_, source) -> Ok(source);
    this.buildingExtensions = buildingExtensions ?? plan?.extensions ?? [];
  }

  /** Makes `next` the open plan, as a change that can be undone. */
  public function open(next:Plan):Void {
    final previous = plan;
    if (previous == next) return;
    if (previous != null) done.push(previous);
    if (done.length > HISTORY_LIMIT) done.shift();
    undone.truncate(0);
    plan = next;
  }

  function current():Result<Plan, String> {
    final open = plan;
    return open == null ? Err("No plan is open") : Ok(open);
  }

  public function listRooms(request:ListRoomsRequest):Result<RoomList, String> {
    final open = try current();
    final level = request.level;
    if (level != null && !open.levels.exists(item -> item.id == level)) return Err('Unknown storey #$level');
    return Ok(RoomList([for (room in rooms(open)) if (level == null || room.level == level) room]));
  }

  public function inspectPlan():Result<PlanSummary, String> return Ok(summarize(try current()));

  public function validatePlan(request:ValidatePlanRequest):Result<PlanCheck, String> {
    final text = switch HxonInput.resolveOptionalText(request.path, request.source) {
      case Ok(loaded): loaded;
      case Err(ReadFailed(path, reason)): return Ok(PlanCheck(false, 'Cannot read "$path": $reason', []));
      case Err(error): return Err(HxonInput.describeError(error));
    };
    // Only a plan that resolved can be open, so the open one is valid.
    final checked = text == null ? try current() : switch Plan.load(text, null, buildingExtensions) {
      case Ok(loaded): loaded;
      case Err(problem): return Ok(PlanCheck(false, problem, []));
    };
    return Ok(PlanCheck(true, null, [for (level in checked.levels) for (warning in checked.warnings(level).entries())
      PlanWarning(level.id, warning.id, warning.reason)]));
  }

  public function readHxon():Result<PlanSource, String>
    return Ok(PlanSource((try current()).binding.document.source));

  public function applyHxon(request:PlanInput):Result<PlanSummary, String> {
    final text = try HxonInput.resolveText(request.path, request.source).mapErr(HxonInput.describeError);
    final loaded = try Plan.load(text, null, buildingExtensions);
    open(loaded);
    return Ok(summarize(loaded));
  }

  public function resizeRoom(request:ResizeRoomRequest):Result<ResizeRoomResult, String> {
    final before = try current();
    final face:Face = switch request.side {
      case South: South;
      case East: East;
      case North: North;
      case West: West;
    };
    final after = try PlanTransaction.move(before, RoomEdge(request.room, face, request.target, request.keepOutline));
    final previous = [for (room in rooms(before)) room.id => room];
    var resized:Null<RoomSummary> = null;
    final others:Array<RoomSummary> = [];
    for (room in rooms(after)) {
      if (room.id == request.room) resized = room;
      else if (previous.get(room.id)?.bounds != room.bounds) others.push(room);
    }
    if (resized == null) return Err('Unknown space #${request.room}');
    // A side already in place leaves the source, and so the history, as it was.
    if (after.binding.document.source != before.binding.document.source) open(after);
    return Ok(ResizeRoomResult(resized, others));
  }

  public function savePlan(request:SavePlanRequest):Result<SavedPlan, String> {
    final path = request.path;
    final source = (try current()).binding.document.source;
    final content = Bytes.ofString(try written(path, source));
    try (request.overwrite ? Files.writeAtomic(path, content) : Files.create(path,
      content)).mapErr(error -> switch error {
        case AlreadyExists: 'There is already a file at "$path"; set overwrite to replace it';
        case _: 'Cannot write $path: $error';
      });
    return Ok(SavedPlan(path));
  }

  public function undo():Result<PlanSummary, String> return step(done, undone, "undo");

  public function redo():Result<PlanSummary, String> return step(undone, done, "redo");

  function step(from:Array<Plan>, to:Array<Plan>, verb:String):Result<PlanSummary, String> {
    final open = try current();
    final next = from.pop();
    if (next == null) return Err('There is nothing to $verb');
    to.push(open);
    plan = next;
    return Ok(summarize(next));
  }

  static function rooms(plan:Plan):Array<RoomSummary> {
    final found:Array<RoomSummary> = [];
    for (level in plan.levels) {
      for (room in level.spaces) {
        found.push(RoomSummary(room.id, room.label, plan.roomNumber(room.id), level.id,
          room.areaM2(), RoomBounds(room.x, room.y, room.east(), room.north())));
      }
      for (room in level.polygons) {
        found.push(RoomSummary(room.id, room.label, plan.roomNumber(room.id), level.id,
          room.areaM2, null));
      }
    }
    return found;
  }

  static function summarize(plan:Plan):PlanSummary return PlanSummary(plan.id, plan.label, plan.usableAreaM2(),
    [for (level in plan.levels) LevelSummary(level.id, level.label, level.elevation, level.height,
    rooms: level.spaces.length + level.polygons.length,
    walls: level.walls.length,
    openings: level.openingHosts().fold(0, (total, host) -> total + host.openings.length),
    areaM2: level.areaM2())]);
}
