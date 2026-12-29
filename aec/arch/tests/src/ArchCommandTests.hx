import materia.arch.commands.ArchCommandHandler;
import materia.arch.commands.ArchCommandService;
import materia.arch.commands.ArchCommandService.archCommands;
import materia.arch.Plan;
import std.fs.Files;
import std.fs.TempDir;
import std.json.Json;
import std.test.Expect;

function stack():ArchCommandHandler
  return ArchCommandHandler(Plan.load(Embed.text("../../examples/stack.hxon")).unwrap());

function east(handler:ArchCommandHandler, id:String):Int
  return handler.listRooms(ListRoomsRequest()).unwrap().rooms.find(room -> room.id == id)?.bounds?.east ?? -1;

/** Calls a command as a JSON caller does: `ok` or `error` and the text. */
function callJson(handler:ArchCommandHandler, name:String, args:String):String {
  final command = archCommands(handler).find(item -> item.name == name);
  if (command == null) throw Exception('No command $name');
  return switch command.invokeJson(Json.parse(args).unwrap()) {
    case Ok(value): 'ok ${Json.print(value)}';
    case Err(error): 'error ${error.describe()}';
  };
}

@:test function resizeUndoRedo():Void {
  final handler = stack();
  final before = handler.readHxon().unwrap().source;
  final moved = handler.resizeRoom(ResizeRoomRequest("a0", East, 4500)).unwrap();
  Expect.equal(moved.room.areaM2, 13.5);
  Expect.equal(moved.alsoChanged.map(room -> room.id).join(","), "b0");
  Expect.equal(moved.alsoChanged[0].bounds?.west ?? -1, 4500);
  final after = handler.readHxon().unwrap().source;
  Expect.equal(Plan.load(after).unwrap().levels[0].spaces[0].width, 4500);

  _ = handler.undo().unwrap();
  Expect.equal(east(handler, "a0"), 4000);
  Expect.equal(handler.readHxon().unwrap().source, before);
  Expect.that(handler.undo().isErr());
  _ = handler.redo().unwrap();
  Expect.equal(east(handler, "a0"), 4500);
  Expect.equal(handler.readHxon().unwrap().source, after);
  Expect.that(handler.redo().isErr());

  _ = handler.undo().unwrap();
  _ = handler.resizeRoom(ResizeRoomRequest("a0", North, 3500)).unwrap();
  Expect.that(handler.redo().isErr());
}

@:test function refusedResizeChangesNothing():Void {
  final handler = stack();
  final plan = handler.plan;
  Expect.that(handler.resizeRoom(ResizeRoomRequest("zz", East, 4500)).isErr());
  Expect.that(handler.resizeRoom(ResizeRoomRequest("a0", East, -1)).isErr());
  Expect.that(handler.resizeRoom(ResizeRoomRequest("a0", West, -500, keepOutline: true)).isErr());
  _ = handler.resizeRoom(ResizeRoomRequest("a0", East, 4000)).unwrap();
  Expect.that(handler.plan == plan);
  Expect.that(handler.undo().isErr());
}

@:test function openAndInspectPlans():Void {
  final handler = ArchCommandHandler();
  Expect.that(handler.inspectPlan().isErr());
  Expect.that(handler.validatePlan(ValidatePlanRequest()).isErr());
  final source = Embed.text("../../examples/rooms.hxon");
  final summary = handler.applyHxon(PlanInput(source)).unwrap();
  Expect.equal(summary.levels.map(level -> '${level.id}:${level.rooms}').join(","), "10:3,20:3");
  Expect.equal(handler.listRooms(ListRoomsRequest("20")).unwrap().rooms.map(room -> room.number).join(","),
    "101,102,103");
  Expect.that(handler.listRooms(ListRoomsRequest("30")).isErr());

  final broken = handler.validatePlan(ValidatePlanRequest(source.replace("width = 4m", "width = -4m"))).unwrap();
  Expect.that(!broken.valid && broken.problem != null);
  Expect.that(handler.applyHxon(PlanInput("Building")).isErr());
  final open = handler.validatePlan(ValidatePlanRequest()).unwrap();
  Expect.that(open.valid);
  Expect.that(open.warnings.any(warning -> warning.element == "a1" && warning.message == "No clear entrance"));

  _ = handler.applyHxon(PlanInput(Embed.text("../../examples/polygon-room.hxon"))).unwrap();
  Expect.that(handler.listRooms(ListRoomsRequest()).unwrap().rooms.any(room -> room.bounds == null));
  Expect.equal(handler.undo().unwrap().label, summary.label);

  // Path-based validate and apply
  final dir = TempDir.create().unwrap();
  defer dir.dispose();
  final planPath = '${dir.path}/rooms.hxon';
  _ = Files.writeText(planPath, source).unwrap();
  final pathValid = handler.validatePlan(ValidatePlanRequest(null, planPath)).unwrap();
  Expect.that(pathValid.valid);
  final pathApplied = handler.applyHxon(PlanInput(null, planPath)).unwrap();
  Expect.equal(pathApplied.levels.length, 2);
}

@:test function dispatchOverJson():Void {
  final handler = stack();
  Expect.equal([for (command in archCommands(handler))(command.readOnly ? "" : "!") + command.name].join(" "),
    "arch.list_rooms arch.inspect_plan arch.validate_plan arch.read_hxon !arch.apply_hxon !arch.resize_room !arch.save_plan !arch.undo "
    + "!arch.redo");
  final schema = archCommands(handler).find(item -> item.name == "arch.resize_room")?.inputSchema;
  Expect.equal(schema?.field("required")?.toString() ?? "", '["room","side","target"]');
  Expect.equal(schema?.field("properties")?.field("side")?.field("enum")?.toString() ?? "",
    '["South","East","North","West"]');
  Expect.equal(schema?.field("properties")?.field("target")?.field("type")?.asText() ?? "", "integer");

  final typed = stack().resizeRoom(ResizeRoomRequest("a0", East, 4500)).unwrap();
  Expect.equal(callJson(handler, "arch.resize_room", '{"room":"a0","side":"East","target":4500}'),
    'ok ${Json.encode(typed)}');
  Expect.equal(east(handler, "a0"), 4500);
  Expect.that(callJson(handler, "arch.undo", "{}").startsWith("ok "));
  Expect.equal(east(handler, "a0"), 4000);
  Expect.equal(callJson(handler, "arch.resize_room", '{"room":"zz","side":"East","target":1}'),
    "error Unknown space #zz");
  Expect.equal(callJson(handler, "arch.resize_room", '{"room":"a0","side":"East"}'),
    'error Missing required argument "target"');
  Expect.that(callJson(handler, "arch.resize_room",
    '{"room":"a0","side":"Up","target":1}').startsWith("error Invalid"));
}
