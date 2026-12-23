package archkit;

import std.rpc.ServiceDispatch;

/** A side of a rectangular room, by compass point. */
enum RoomSide:String {
  South = "south";
  East = "east";
  North = "north";
  West = "west";
}

@:wire struct ListRoomsRequest {
  /** Only the rooms of this storey ID. */
  @:id(1) public final level:Null<String> = null;
}

/** The rectangle around a room in building coordinates, in millimetres. */
@:wire struct RoomBounds implements Equatable {
  @:id(1) public final west:Int;
  @:id(2) public final south:Int;
  @:id(3) public final east:Int;
  @:id(4) public final north:Int;
}

@:wire struct RoomSummary {
  @:id(1) public final id:String;
  @:id(2) public final label:String;
  /** The room number, empty when it has none. */
  @:id(3) public final number:String;
  /** The storey's ID. */
  @:id(4) public final level:String;
  @:id(5) public final areaM2:Float;
  /** Null for a room drawn as a polygon, which `arch.resize_room` does not resize. */
  @:id(6) public final bounds:Null<RoomBounds>;
}

@:wire struct RoomList {
  @:id(1) public final rooms:Array<RoomSummary>;
}

@:wire struct LevelSummary {
  @:id(1) public final id:String;
  @:id(2) public final label:String;
  /** Millimetres. */
  @:id(3) public final elevation:Int;
  /** Millimetres. */
  @:id(4) public final height:Int;
  @:id(5) public final rooms:Int;
  @:id(6) public final walls:Int;
  @:id(7) public final openings:Int;
  @:id(8) public final areaM2:Float;
}

@:wire struct PlanSummary {
  @:id(1) public final id:String;
  @:id(2) public final label:String;
  /** Floor area inside the walls. */
  @:id(3) public final usableAreaM2:Float;
  @:id(4) public final levels:Array<LevelSummary>;
}

@:wire struct ValidatePlanRequest {
  /** The HXD text to check; the open plan when left out. */
  @:id(1) public final source:Null<String> = null;
}

/** Advice about a valid plan, such as a door whose swing is blocked. */
@:wire struct PlanWarning {
  /** The storey's ID. */
  @:id(1) public final level:String;
  /** The ID of the room or opening. */
  @:id(2) public final element:String;
  @:id(3) public final message:String;
}

@:wire struct PlanCheck {
  @:id(1) public final valid:Bool;
  /** What is wrong with an invalid plan. */
  @:id(2) public final problem:Null<String>;
  @:id(3) public final warnings:Array<PlanWarning>;
}

@:wire struct PlanSource {
  /** The text of a building `.hxd` file. */
  @:id(1) public final source:String;
}

@:wire struct ResizeRoomRequest {
  /** The room's ID. */
  @:id(1) public final room:String;
  /** The side to move. */
  @:id(2) public final side:RoomSide;
  /** Where the side goes: its x (east, west) or y (north, south) in building coordinates, in millimetres. */
  @:id(3) public final target:Int;
  /** Move only a side shared with other rooms, and refuse a move that changes the building's outline. */
  @:id(4) public final keepOutline:Bool = false;
}

@:wire struct ResizeRoomResult {
  @:id(1) public final room:RoomSummary;
  /** The other rooms that moved or changed size with it. */
  @:id(2) public final alsoChanged:Array<RoomSummary>;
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

  /** Checks HXD building source, or the open plan, and lists its warnings. */
  @:readOnly @:name("arch.validate_plan")
  function validatePlan(request:ValidatePlanRequest):Result<PlanCheck, String>;

  /** Returns the HXD source of the open plan, with the changes made to it. */
  @:readOnly @:name("arch.read_hxd")
  function readHxd():Result<PlanSource, String>;

  /** Opens HXD building source in place of the current plan. */
  @:mutating @:name("arch.apply_hxd")
  function applyHxd(request:PlanSource):Result<PlanSummary, String>;

  /** Moves one side of a rectangular room. Rooms that share the side, and dimensions tied to it, follow. */
  @:mutating @:name("arch.resize_room")
  function resizeRoom(request:ResizeRoomRequest):Result<ResizeRoomResult, String>;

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
