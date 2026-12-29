package materia.arch.commands;

import std.rpc.ServiceDispatch;

/** A side of a rectangular room, by compass point. */
@:wire(string) enum RoomSide {
  South;
  East;
  North;
  West;
}

@:wire struct ListRoomsRequest {
  /** Only the rooms of this storey ID. */
  @:minLength(1) public final level:Null<String> = null;
}

/** The rectangle around a room in building coordinates, in millimetres. */
@:wire struct RoomBounds implements Equatable {
  public final west:Int;
  public final south:Int;
  public final east:Int;
  public final north:Int;
}

@:wire struct RoomSummary {
  public final id:String;
  public final label:String;
  /** The room number, empty when it has none. */
  public final number:String;
  /** The storey's ID. */
  public final level:String;
  public final areaM2:Float;
  /** Null for a room drawn as a polygon, which `arch.resize_room` does not resize. */
  public final bounds:Null<RoomBounds>;
}

@:wire struct RoomList {
  public final rooms:Array<RoomSummary>;
}

@:wire struct LevelSummary {
  public final id:String;
  public final label:String;
  /** Millimetres. */
  public final elevation:Int;
  /** Millimetres. */
  public final height:Int;
  public final rooms:Int;
  public final walls:Int;
  public final openings:Int;
  public final areaM2:Float;
}

@:wire struct PlanSummary {
  public final id:String;
  public final label:String;
  /** Floor area inside the walls. */
  public final usableAreaM2:Float;
  public final levels:Array<LevelSummary>;
}

@:wire struct ValidatePlanRequest {
  /** Inline HXON text to check (provide `source`, `path`, or omit both to check the open plan). */
  public final source:Null<String> = null;
  /** Filesystem path to a building `.hxon` file to validate without opening it. */
  public final path:Null<String> = null;
}

/** Advice about a valid plan, such as a door whose swing is blocked. */
@:wire struct PlanWarning {
  /** The storey's ID. */
  public final level:String;
  /** The ID of the room or opening. */
  public final element:String;
  public final message:String;
}

@:wire struct PlanCheck {
  public final valid:Bool;
  /** What is wrong with an invalid plan. */
  public final problem:Null<String>;
  public final warnings:Array<PlanWarning>;
}

@:wire struct PlanSource {
  /** The text of a building `.hxon` file. */
  @:minLength(1) public final source:String;
}

@:wire struct PlanInput {
  /** Inline text of a building `.hxon` file (provide either `source` or `path`). */
  public final source:Null<String> = null;
  /** Filesystem path to a building `.hxon` file. */
  public final path:Null<String> = null;
}

@:wire struct SavePlanRequest {
  /** The building file to write, ending in `.hxon`. */
  @:pattern("\\.hxon$") public final path:String;
  /** Replace a file that is already there. */
  public final overwrite:Bool = false;
}

@:wire struct SavedPlan {
  public final path:String;
}

@:wire struct ResizeRoomRequest {
  /** The room's ID. */
  @:minLength(1) public final room:String;
  /** The side to move. */
  public final side:RoomSide;
  /** Where the side goes: its x (east, west) or y (north, south) in building coordinates, in millimetres. */
  public final target:Int;
  /** Move only a side shared with other rooms, and refuse a move that changes the building's outline. */
  public final keepOutline:Bool = false;
}

@:wire struct ResizeRoomResult {
  public final room:RoomSummary;
  /** The other rooms that moved or changed size with it. */
  public final alsoChanged:Array<RoomSummary>;
}

/**
 * What can be asked of an open building plan and done to it, without a user interface. A change applies whole or not at all, and
 * `arch.undo` takes it back.
 */
interface ArchCommandService {
  /** Lists the rooms of the open plan with their areas and bounds. */
  @:readOnly @:name("arch.list_rooms")
  function listRooms(request:ListRoomsRequest):Result<RoomList, String>;

  /** Summarizes the open plan storey by storey. */
  @:readOnly @:name("arch.inspect_plan")
  function inspectPlan():Result<PlanSummary, String>;

  /** Checks HXON building source, or the open plan, and lists its warnings. */
  @:readOnly @:name("arch.validate_plan")
  function validatePlan(request:ValidatePlanRequest):Result<PlanCheck, String>;

  /** Returns the HXON source of the open plan, with the changes made to it. */
  @:readOnly @:name("arch.read_hxon")
  function readHxon():Result<PlanSource, String>;

  /** Opens HXON building source or file path in place of the current plan. */
  @:mutating @:name("arch.apply_hxon")
  function applyHxon(request:PlanInput):Result<PlanSummary, String>;

  /** Moves one side of a rectangular room. Rooms that share the side, and dimensions tied to it, follow. */
  @:mutating @:name("arch.resize_room")
  function resizeRoom(request:ResizeRoomRequest):Result<ResizeRoomResult, String>;

  /** Writes the open plan to a file, with the changes made to it. */
  @:mutating @:name("arch.save_plan")
  function savePlan(request:SavePlanRequest):Result<SavedPlan, String>;

  /** Takes back the last change, or the opening of a plan over another. */
  @:mutating @:name("arch.undo")
  function undo():Result<PlanSummary, String>;

  /** Repeats the change last undone. */
  @:mutating @:name("arch.redo")
  function redo():Result<PlanSummary, String>;
}

/** The building commands as a table for `CommandRegistry.register`. */
function archCommands(service:ArchCommandService):Array<ServiceMethodInfo>
  return ServiceDispatch.of<ArchCommandService>(service);
