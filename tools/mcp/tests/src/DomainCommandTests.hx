import materia.cad.commands.CadCommandHandler;
import materia.cad.commands.CadCommandService;
import materia.cad.commands.CadCommandService.cadCommands;
import materia.cad.commands.CadCommandTypes.InspectRequest;
import materia.cad.commands.CadCommandTypes.PartInspection;
import materia.cnc.commands.CncCommandHandler;
import materia.cnc.commands.CncCommandService;
import materia.cnc.commands.CncCommandService.cncCommands;
import haxeon.mcp.CommandRegistry;
import haxeon.mcp.McpProtocol;
import materia.sim.commands.SimulationCommandHandler;
import materia.sim.commands.SimulationCommandService;
import materia.sim.commands.SimulationCommandService.simulationCommands;
import std.bytes.Bytes;
import std.fs.Files;
import std.fs.TempDir;
import std.json.Json;
import std.json.JsonValue;
import std.rpc.ServiceDispatch;
import std.test.Expect;
import materia.stock.commands.StockCommandHandler;
import materia.stock.commands.StockCommandService;
import materia.stock.commands.StockCommandService.stockCommands;
import materia.toolpath.path.ToolpathProgram;

/** An MCP client of some commands, which checks how each call ends. */
private class Client {
  final protocol:McpProtocol;

  public function new(commands:Array<ServiceMethodInfo>) {
    final registry = CommandRegistry();
    registry.register(commands);
    protocol = McpProtocol(registry, "test", "materia");
  }

  function call(name:String, args:String):JsonValue {
    final answer =
      protocol.handle('{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"$name","arguments":$args}}');
    return Json.parse(answer ?? "").unwrap();
  }

  /** What a call that succeeds returns. */
  public function answer(name:String, args:String = "{}"):String {
    final result = call(name, args).field("result");
    Expect.that(result?.field("isError")?.asBool() == false);
    return result?.field("content")?.at(0)?.field("text")?.asText() ?? "";
  }

  /** Checks that a command refuses with an error whose structured form has `code`. */
  public function refuses(code:String, name:String, args:String = "{}"):Void {
    final result = call(name, args).field("result");
    Expect.that(result?.field("isError")?.asBool() == true);
    Expect.equal(result?.field("structuredContent")?.field("error")?.field("code")?.asText() ?? "", code);
    Expect.that((result?.field("content")?.at(0)?.field("text")?.asText() ?? "").startsWith('$code: '));
  }

  /** Checks that the arguments never reach the command, and returns why. */
  public function invalid(name:String, args:String):String {
    final response = call(name, args);
    Expect.that(response.field("result") == null);
    Expect.equal(response.field("error")?.field("code")?.toString() ?? "", "-32602");
    return response.field("error")?.field("message")?.asText() ?? "";
  }
}

/** The code a typed call refuses with. */
function cadCode<T>(result:Result<T, CadCommandError>):String return switch result {
  case Ok(_): "ok";
  case Err(error): error.code;
}

function simulationCode<T>(result:Result<T, SimulationCommandError>):String return switch result {
  case Ok(_): "ok";
  case Err(error): error.code;
}

function inspected(cad:CadCommandHandler, include:Array<String>, ?density:Float):PartInspection
  return cad.inspect(InspectRequest(include:, density:)).unwrap();

function sizeX(cad:CadCommandHandler):Float return inspected(cad, ["bounds"]).boundsMm?.size?.x ?? Math.NaN;

function features(cad:CadCommandHandler):Int return inspected(cad, ["summary"]).summary?.timeline?.length ?? -1;

@:test function cadTypedCalls():Void {
  final cad = CadCommandHandler();
  defer cad.dispose();
  Expect.equal(cadCode(cad.inspect(InspectRequest())), "no_document");
  final boxSource = 'part "Base" #p0 {\n'
    + '  length_unit = "mm"\n'
    + '  param "width" #w { export = true value = 20mm }\n'
    + '  block "Base" #b1 { x = param.width.value y = 30mm z = 10mm }\n'
    + '}\n';
  final opened = cad.openHxon(CadHxonInput(null, boxSource)).unwrap();
  Expect.equal(opened.lengthUnit, "mm");
  Expect.equal(opened.partLabel, "Base");
  Expect.equal(opened.timeline.length, 1);

  final report = inspected(cad, ["bounds", "mass"], 2700);
  final bounds = report.boundsMm;
  final mass = report.mass;
  if (bounds == null || mass == null) throw Exception("Bounds and mass were asked for");
  Expect.near(bounds.size.x, 20, 1e-4);
  Expect.near(bounds.minimum.y, -15, 1e-4);
  Expect.near(bounds.maximum.z, 10, 1e-4);
  Expect.near(mass.volumeMm3, 6000, 1e-6);
  Expect.near(mass.massKg ?? 0.0, 0.0162, 1e-9);
  Expect.near(mass.surfaceAreaM2 ?? 0.0, 2.2e-3, 1e-9);
  Expect.near(mass.centerOfMassMm?.z ?? 0.0, 5, 1e-6);
  Expect.near(mass.inertia?.xx ?? 0.0, 0.0162 * (0.03 * 0.03 + 0.01 * 0.01) / 12, 1e-12);

  // A change shows in what is measured, and undo and redo move between the two.
  _ = cad.editHxonField(EditHxonFieldRequest("w", "value", "50mm")).unwrap();
  Expect.near(sizeX(cad), 50, 1e-4);
  _ = cad.undo().unwrap();
  Expect.near(sizeX(cad), 20, 1e-4);
  _ = cad.redo().unwrap();
  Expect.near(sizeX(cad), 50, 1e-4);
  Expect.equal(cadCode(cad.redo()), "nothing_to_redo");

  final before = cad.readHxon().unwrap().source;
  Expect.that(cad.editHxonField(EditHxonFieldRequest("w", "value", "-1mm")).isErr());
  Expect.equal(cad.readHxon().unwrap().source, before);
  Expect.near(sizeX(cad), 50, 1e-4);
  Expect.equal(cadCode(cad.editHxonField(EditHxonFieldRequest("nope", "value", "1mm"))), "invalid_edit");

  // Broken HXON leaves the open document untouched.
  Expect.equal(cadCode(cad.openHxon(CadHxonInput(null, "part {"))), "invalid_hxon");
  Expect.equal(features(cad), 1);
  Expect.equal(cad.readHxon().unwrap().source, before);
}

@:test function cadExportsStep():Void {
  final cad = CadCommandHandler();
  defer cad.dispose();
  final directory = TempDir.create().unwrap();
  defer directory.dispose();
  final path = '${directory.path}/box.step';
  Expect.equal(cadCode(cad.export(CadExportRequest("step", path))), "no_document");
  _ = cad.openHxon(CadHxonInput(null, 'part "Box" #b { block "Box" #k { x = 1mm y = 2mm z = 3mm } }\n')).unwrap();
  Expect.equal(cad.export(CadExportRequest("step", path)).unwrap().outputPath, path);
  Expect.that(Files.readText(path).unwrap().startsWith("ISO-10303-21"));
  Expect.equal(cadCode(cad.export(CadExportRequest("step", path))), "file_exists");
  Expect.that(cad.export(CadExportRequest("step", path, overwrite: true)).isOk());
  Expect.equal(cadCode(cad.export(CadExportRequest("step", path, overwrite: true, deflection: 0.1))),
    "invalid_input");
}

@:test function cadOverMcp():Void {
  final cad = CadCommandHandler();
  defer cad.dispose();
  final client = Client(cadCommands(cad));
  client.refuses("no_document", "cad.inspect");
  final src = 'part "Box" #p0 { block "Box" #b1 { x = 20mm y = 30mm z = 10mm } }\n';
  Expect.that(client.answer("cad.open_hxon", '{"source":${Json.print(Text(src))}}').contains('"partLabel":"Box"'));
  Expect.equal(client.answer("cad.inspect", '{"include":["mass"],"density":7850}'),
    Json.encode(inspected(cad, ["mass"], 7850)));
  client.refuses("unknown_feature", "cad.inspect", '{"feature":99}');
  client.refuses("invalid_input", "cad.inspect", '{"feature":1,"include":["mass"]}');
  client.refuses("invalid_edit", "cad.edit_hxon_field", '{"blockId":"nope","field":"x","expression":"1mm"}');

  client.invalid("cad.inspect", '{"include":["mass"],"density":0}');
  client.invalid("cad.inspect", '{"feature":0}');
  client.invalid("cad.edit_hxon_field", '{"blockId":"","field":"x","expression":"1mm"}');
  client.invalid("cad.export", '{"format":"obj","outputPath":"box.obj"}');
  Expect.equal(features(cad), 1);
}

@:test function unknownArgumentsNeverReachTheCommand():Void {
  final cad = CadCommandHandler();
  defer cad.dispose();
  final client = Client(cadCommands(cad));
  client.invalid("cad.inspect", '{"unit":"mm"}');
  Expect.equal(cadCode(cad.inspect(InspectRequest())), "no_document");
  final mistyped = client.invalid("cad.open_hxon", '{"sorce":"part \\"B\\" #b {}"}');
  Expect.that(mistyped.contains('Unknown argument "sorce"'));
  Expect.equal(cadCode(cad.inspect(InspectRequest())), "no_document");
}

@:test function schemasGiveLiteralDefaults():Void {
  final cad = CadCommandHandler();
  defer cad.dispose();
  final inspect = cadCommands(cad).find(command -> command.name == "cad.inspect");
  if (inspect == null) throw Exception("There is no cad.inspect");
  Expect.equal(inspect.inputSchema.field("properties")?.field("limit")?.field("default")?.asInteger()?.toInt() ?? 0,
    128);
}

@:test function simulationTypedCalls():Void {
  final simulation = SimulationCommandHandler();
  defer simulation.dispose();
  Expect.equal(simulationCode(simulation.inspect()), "no_simulation");
  final started = simulation.create(CreateSimulationRequest(timestep: 0.01, gravity: -10)).unwrap();
  Expect.equal(started.ticks, 0);
  Expect.equal(started.fidelity, "Test");

  final ball = AddBodyRequest("ball", Sphere(SphereShape(0.1)), SimulationPose(0, 0, 5), Dynamic, mass: 1);
  Expect.near(simulation.addBody(ball).unwrap().pose.z, 5, 1e-9);
  Expect.equal(simulationCode(simulation.addBody(ball)), "body_exists");
  Expect.equal(simulationCode(simulation.addBody(AddBodyRequest("light", Box(BoxShape(1, 1, 1)),
    SimulationPose(0, 0, 0), Dynamic))), "missing_mass");
  _ = simulation.addBody(AddBodyRequest("floor", Box(BoxShape(4, 4, 0.1)), SimulationPose(9, 0, 0), Static)).unwrap();

  final after = simulation.step(StepSimulationRequest(50)).unwrap();
  Expect.equal(after.ticks, 50);
  Expect.near(after.time, 0.5, 1e-9);
  Expect.equal(after.bodies, 2);
  final falling = simulation.inspectBody(BodyRequest("ball")).unwrap();
  Expect.near(falling.velocity.z, -5, 0.11);
  Expect.near(falling.pose.z, 5 - 1.25, 0.06);
  Expect.near(simulation.inspectBody(BodyRequest("floor")).unwrap().pose.x, 9, 1e-9);
  Expect.equal(simulationCode(simulation.inspectBody(BodyRequest("nope"))), "unknown_body");

  // A body can join a simulation that has run.
  _ = simulation.addBody(AddBodyRequest("late", Cylinder(CylinderShape(0.1, 1)), SimulationPose(3, 0, 1), Kinematic))
    .unwrap();
  Expect.equal(simulation.listBodies().unwrap().bodies.map(body -> body.body).join(","), "ball,floor,late");

  Expect.equal(simulation.reset().unwrap().ticks, 0);
  final again = simulation.inspectBody(BodyRequest("ball")).unwrap();
  Expect.near(again.pose.z, 5, 1e-9);
  Expect.near(again.velocity.z, 0, 1e-9);
  Expect.equal(simulation.create(CreateSimulationRequest()).unwrap().bodies, 0);
}

@:test function simulationOverMcp():Void {
  final simulation = SimulationCommandHandler();
  defer simulation.dispose();
  final client = Client(simulationCommands(simulation));
  client.refuses("no_simulation", "simulation.step");
  _ = client.answer("simulation.create");
  final shape = Json.encode(BodyShape.Box(BoxShape(1, 1, 1)));
  _ = client.answer("simulation.add_body",
    '{"body":"crate","shape":$shape,"pose":{"x":0,"y":0,"z":2},"motion":"Dynamic","mass":3}');
  Expect.that(client.answer("simulation.step", '{"ticks":10}').contains('"ticks":10'));
  Expect.equal(client.answer("simulation.inspect_body", '{"body":"crate"}'),
    Json.encode(simulation.inspectBody(BodyRequest("crate")).unwrap()));
  client.refuses("unknown_body", "simulation.inspect_body", '{"body":"nope"}');

  for (ticks in ["0", "100001", "1.5", '"many"']) client.invalid("simulation.step", '{"ticks":$ticks}');
  client.invalid("simulation.create", '{"timestep":0}');
  client.invalid("simulation.add_body", '{"body":"","shape":$shape,"pose":{"x":0,"y":0,"z":0},"motion":"Static"}');
  client.invalid("simulation.add_body",
    '{"body":"flat","shape":${shape.replace("1", "0")},"pose":{"x":0,"y":0,"z":0},"motion":"Dynamic","mass":1}');
  client.invalid("simulation.add_body", '{"body":"drum","shape":$shape,"pose":{"x":0,"y":0,"z":0},"motion":"Rolling"}');
  Expect.equal(simulation.inspect().unwrap().bodies, 1);
}

function cncCode<T>(result:Result<T, CncCommandError>):String return switch result {
  case Ok(_): "ok";
  case Err(error): error.code;
}

function stockCode<T>(result:Result<T, StockCommandError>):String return switch result {
  case Ok(_): "ok";
  case Err(error): error.code;
}

/** A slot along X through Y0 with its floor at `floor`, cut with tool 1 by the move on line 6. */
function slot(floor:Float, move:String = "G1 X30 F600"):String return [
  "G21 G90 G17 G54",
  "T1 M6",
  "S8000 M3",
  'G0 X-30 Y0 Z20\nG0 Z$floor',
  move,
  "G0 Z20",
  "M30"
].join("\n");

function endMill(length:Float = 0):CncTool return CncTool(1, Flat(PlainCutter(10, 20)), length);

@:test function cncTypedCalls():Void {
  final cnc = CncCommandHandler();
  Expect.equal(cncCode(cnc.inspectProgram()), "no_program");
  Expect.equal(cncCode(cnc.readGcode()), "no_program");
  Expect.equal(cnc.inspectMachine().workOffsets.length, 6);

  // A check opens nothing, and says where the problems are.
  final broken = cnc.checkGcode(GcodeInput(source: "G21 G90\nG1 X10\nM30")).unwrap();
  Expect.that(!broken.valid && broken.summary == null);
  Expect.that(broken.problems.any(problem -> problem.severity == Error && problem.line == 2));
  Expect.equal(cncCode(cnc.openGcode(GcodeInput(source: "G21 G90\nG1 X10\nM30"))), "invalid_program");
  Expect.equal(cncCode(cnc.inspectProgram()), "no_program");

  _ = cnc.configureMachine(ConfigureMachineRequest(tools: [endMill()])).unwrap();
  Expect.that(cnc.checkGcode(GcodeInput(source: slot(6))).unwrap().valid);
  Expect.equal(cncCode(cnc.inspectProgram()), "no_program");
  final opened = cnc.openGcode(GcodeInput(source: slot(6))).unwrap();
  Expect.equal(opened.tools.join(","), "1");
  Expect.equal(opened.undefinedTools.length, 0);
  Expect.equal(opened.workOffsets.length, 1);
  Expect.near(opened.feedLength, 60, 1e-6);
  Expect.near(opened.feedSeconds, 6, 1e-6);
  Expect.near(opened.bounds?.minimum?.z ?? Math.NaN, 6, 1e-6);
  Expect.near(opened.bounds?.maximum?.x ?? Math.NaN, 30, 1e-6);
  Expect.near(opened.bounds?.maximum?.z ?? Math.NaN, 20, 1e-6);

  // A work offset moves the open program, and a machine it cannot run on is refused.
  _ = cnc.configureMachine(ConfigureMachineRequest(workOffsets: [WorkOrigin(G54, CncPoint(100, 0, -6))])).unwrap();
  Expect.near(cnc.inspectProgram().unwrap().bounds?.maximum?.x ?? Math.NaN, 130, 1e-6);
  _ = cnc.configureMachine(ConfigureMachineRequest(home: CncPoint(0, 0, 50))).unwrap();
  final tight = CncBounds(CncPoint(0, -50, -50), CncPoint(120, 50, 50));
  Expect.equal(cncCode(cnc.configureMachine(ConfigureMachineRequest(travel: tight))), "invalid_program");
  Expect.that(cnc.inspectMachine().travel == null);
  final inverted = CncBounds(CncPoint(1, 0, 0), CncPoint(0, 1, 1));
  Expect.equal(cncCode(cnc.configureMachine(ConfigureMachineRequest(travel: inverted))), "invalid_travel");

  // The change is judged as a whole: the tight travel only fits with the offset moved along with it.
  // One refused part of it leaves the rest undone too.
  final before = Json.encode(cnc.inspectMachine());
  final summary = Json.encode(cnc.inspectProgram().unwrap());
  final moved = [WorkOrigin(G54, CncPoint(50, 0, -6))];
  final added = [CncTool(2, Flat(PlainCutter(6, 12)))];
  Expect.equal(cncCode(cnc.configureMachine(ConfigureMachineRequest(added, moved, travel: tight))), "ok");
  _ = cnc.configureMachine(ConfigureMachineRequest(workOffsets: [WorkOrigin(G54, CncPoint(100, 0, -6))],
    clearTravel: true)).unwrap();
  final withTwo = Json.encode(cnc.inspectMachine());
  Expect.that(withTwo != before);
  final far = [WorkOrigin(G54, CncPoint(200, 0, -6))];
  final third = [CncTool(3, Flat(PlainCutter(8, 16)))];
  Expect.equal(cncCode(cnc.configureMachine(ConfigureMachineRequest(third, far, travel: tight))), "invalid_program");
  Expect.equal(Json.encode(cnc.inspectMachine()), withTwo);
  Expect.equal(Json.encode(cnc.inspectProgram().unwrap()), summary);
  final bad = [CncTool(3, BullNose(BullNoseCutter(10, 20, 8)))];
  Expect.equal(cncCode(cnc.configureMachine(ConfigureMachineRequest(bad, far))), "invalid_tool");
  Expect.equal(Json.encode(cnc.inspectMachine()), withTwo);
  Expect.equal(cncCode(cnc.configureMachine(ConfigureMachineRequest(travel: tight, clearTravel: true))),
    "invalid_input");
  _ = cnc.configureMachine(ConfigureMachineRequest()).unwrap();
  Expect.equal(Json.encode(cnc.inspectMachine()), withTwo);

  _ = cnc.configureMachine(ConfigureMachineRequest(travel: CncBounds(CncPoint(0, -50, -50),
    CncPoint(200, 50, 50)))).unwrap();
  Expect.equal(cncCode(cnc.configureMachine(ConfigureMachineRequest(home: CncPoint(0, 0, 60)))), "invalid_program");

  final all = cnc.listOperations(ListOperationsRequest()).unwrap();
  Expect.equal(all.operations.length, all.total);
  final feeds = [for (operation in all.operations) switch operation.action {
    case Move(move) if (move.kind == Feed): '${operation.line}:${move.length.round()}:${(move.feed ?? 0).round()}';
    case _: continue;
  }];
  Expect.equal(feeds.join(","), "6:60:600");
  final page = cnc.listOperations(ListOperationsRequest(all.total - 1, 10)).unwrap();
  Expect.equal(page.operations.map(operation -> operation.index).join(","), '${all.total - 1}');
  Expect.equal(cnc.listOperations(ListOperationsRequest(all.total + 5)).unwrap().operations.length, 0);
}

@:test function cncWritesWhatItReads():Void {
  final cnc = CncCommandHandler();
  _ = cnc.configureMachine(ConfigureMachineRequest(tools: [endMill()])).unwrap();
  final before = cnc.openGcode(GcodeInput(source: slot(6))).unwrap();
  final written = cnc.readGcode().unwrap();
  final directory = TempDir.create().unwrap();
  defer directory.dispose();
  final path = '${directory.path}/slot.ngc';
  Expect.equal(cnc.saveGcode(SaveGcodeRequest(path)).unwrap().path, path);
  Expect.equal(Files.readText(path).unwrap(), written.source);
  Expect.equal(cncCode(cnc.saveGcode(SaveGcodeRequest(path))), "file_exists");
  Expect.that(cnc.saveGcode(SaveGcodeRequest(path, overwrite: true)).isOk());
  final after = cnc.openGcode(GcodeInput(source: written.source)).unwrap();
  Expect.near(after.feedLength, before.feedLength, 1e-3);
  Expect.near(after.bounds?.minimum?.z ?? Math.NaN, before.bounds?.minimum?.z ?? 0, 1e-3);
}

@:test function cncReadsProgramFiles():Void {
  final cnc = CncCommandHandler();
  _ = cnc.configureMachine(ConfigureMachineRequest(tools: [endMill()])).unwrap();
  final directory = TempDir.create().unwrap();
  defer directory.dispose();
  final path = '${directory.path}/slot.ngc';
  Files.create(path, Bytes.ofString(slot(6))).unwrap();
  Expect.that(cnc.checkGcode(GcodeInput(path)).unwrap().valid);
  Expect.equal(cncCode(cnc.inspectProgram()), "no_program");
  Expect.equal(Json.encode(cnc.openGcode(GcodeInput(path)).unwrap()),
    Json.encode(cnc.openGcode(GcodeInput(source: slot(6))).unwrap()));

  final missing = GcodeInput('${directory.path}/none.ngc');
  Expect.equal(cncCode(cnc.checkGcode(missing)), "read_failed");
  Expect.equal(cncCode(cnc.openGcode(missing)), "read_failed");
  for (input in [GcodeInput(), GcodeInput(path, slot(6))]) {
    Expect.equal(cncCode(cnc.checkGcode(input)), "invalid_input");
    Expect.equal(cncCode(cnc.openGcode(input)), "invalid_input");
  }

  final client = Client(cncCommands(cnc));
  final named = Json.encode(GcodeInput(path));
  Expect.that(client.answer("cnc.check_gcode", named).contains('"valid":true'));
  Expect.equal(client.answer("cnc.open_gcode", named), Json.encode(cnc.inspectProgram().unwrap()));
}

@:test function cncOverMcp():Void {
  final cnc = CncCommandHandler();
  final client = Client(cncCommands(cnc));
  client.refuses("no_program", "cnc.inspect_program");
  final tool = '{"number":1,"shape":${Json.encode(CutterShape.Flat(PlainCutter(10, 20)))}}';
  _ = client.answer("cnc.configure_machine", '{"tools":[$tool]}');
  Expect.that(client.answer("cnc.configure_machine",
    '{"workOffsets":[{"offset":"G55","origin":{"x":1,"y":2,"z":3}}]}').contains('"offset":"G55","origin":{"x":1'));
  client.refuses("invalid_program", "cnc.open_gcode", '{"source":"G1 X10"}');
  Expect.equal(client.answer("cnc.open_gcode", Json.encode(GcodeInput(source: slot(6)))),
    Json.encode(cnc.inspectProgram().unwrap()));
  Expect.equal(client.answer("cnc.list_operations", '{"limit":3}'),
    Json.encode(cnc.listOperations(ListOperationsRequest(limit: 3)).unwrap()));

  client.refuses("invalid_input", "cnc.open_gcode", '{"source":""}');
  client.refuses("invalid_input", "cnc.open_gcode", "{}");
  client.invalid("cnc.configure_machine", '{"tools":[${tool.replace('"number":1', '"number":0')}]}');
  client.invalid("cnc.configure_machine", '{"tools":[${tool.replace("Flat", "Square")}]}');
  client.invalid("cnc.configure_machine", '{"tools":[${tool.replace('"diameter":10', '"diameter":-10')}]}');
  client.invalid("cnc.configure_machine", '{"workOffsets":[{"offset":"G53","origin":{"x":0,"y":0,"z":0}}]}');
  client.invalid("cnc.list_operations", '{"limit":1001}');
  client.invalid("cnc.save_gcode", '{"path":"slot.txt"}');
  Expect.equal(cnc.inspectMachine().tools.length, 1);
}

/** The program of a CNC handler, with no part open. */
private class ProgramOnly implements StockSurroundings {
  final cnc:CncCommandHandler;

  public function new(cnc:CncCommandHandler) this.cnc = cnc;

  public function program():Null<ToolpathProgram> return cnc.program;

  public function part(deflection:Float):Null<PartSolid> return null;
}

function block():CreateStockRequest
  return CreateStockRequest(Block(StockBounds(StockPoint(-20, -15, 0), StockPoint(20, 15, 10))), 0.5);

@:test function stockTypedCalls():Void {
  final cnc = CncCommandHandler();
  final stock = StockCommandHandler(ProgramOnly(cnc));
  defer stock.dispose();
  Expect.equal(stockCode(stock.inspect()), "no_stock");
  Expect.equal(stockCode(stock.create(CreateStockRequest(AroundPart(StockMargins())))), "no_part");
  Expect.equal(stockCode(stock.create(CreateStockRequest(Block(StockBounds(StockPoint(0, 0, 0),
    StockPoint(10, 10, 0)))))), "invalid_block");
  Expect.equal(stockCode(stock.create(CreateStockRequest(Block(StockBounds(StockPoint(0, 0, 0),
    StockPoint(1000, 1000, 1000))), 0.01))), "too_fine");

  final whole = stock.create(block()).unwrap();
  Expect.near(whole.volume, 12000, 1);
  Expect.equal(whole.moves, 0);
  Expect.equal(stockCode(stock.cutProgram()), "no_program");
  Expect.equal(stockCode(stock.comparePart(ComparePartRequest())), "no_part");

  // 40 long, 10 wide and 4 deep.
  _ = cnc.configureMachine(ConfigureMachineRequest(tools: [endMill()])).unwrap();
  _ = cnc.openGcode(GcodeInput(source: slot(6))).unwrap();
  final cut = stock.cutProgram().unwrap();
  Expect.near(cut.removedVolume, 1600, 40);
  Expect.equal(cut.contacts, 0);
  Expect.equal(cut.tools.map(tool -> tool.tool).join(","), "1");
  Expect.near(cut.stock.removedVolume, cut.removedVolume, 1e-3);
  Expect.near(cut.stock.bounds?.maximum?.z ?? Math.NaN, 10, 0.01);
  Expect.equal(cut.stock.pieces, 1);
  Expect.near(stock.cutProgram().unwrap().removedVolume, 0, 1);

  // Through to the bottom it leaves two pieces.
  _ = cnc.openGcode(GcodeInput(source: slot(-1))).unwrap();
  Expect.equal(stock.cutProgram().unwrap().stock.pieces, 2);

  final again = stock.reset().unwrap();
  Expect.near(again.removedVolume, 0, 1e-3);
  Expect.equal(again.moves, 0);

  // The tool's length and G43 cancel out, and a rapid move through material is reported with its line.
  _ = cnc.configureMachine(ConfigureMachineRequest(tools: [endMill(50)])).unwrap();
  _ = cnc.openGcode(GcodeInput(source: slot(6, "G0 X30").replace("S8000", "G43 H1 S8000"))).unwrap();
  final crashed = stock.cutProgram().unwrap();
  Expect.near(crashed.removedVolume, 1600, 40);
  Expect.equal(crashed.firstContacts.map(contact -> '${contact.line}:${contact.tool}').join(","), "6:1");
  Expect.that(crashed.firstContacts[0].kind == Rapid);
}

@:test function stockOverMcp():Void {
  final cnc = CncCommandHandler();
  final stock = StockCommandHandler(ProgramOnly(cnc));
  defer stock.dispose();
  final client = Client(stockCommands(stock));
  client.refuses("no_stock", "stock.inspect");
  final request = Json.encode(block());
  Expect.equal(client.answer("stock.create", request), Json.encode(stock.inspect().unwrap()));
  client.refuses("no_program", "stock.cut_program");
  client.refuses("no_part", "stock.compare_part");

  client.invalid("stock.create", "{}");
  client.invalid("stock.create", request.replace('"resolution":0.5', '"resolution":0'));
  client.invalid("stock.create", request.replace("Block", "Drum"));
  client.invalid("stock.compare_part", '{"tolerance":"fine"}');
  client.invalid("stock.cut_program", '{"program":"slot"}');
  Expect.near(stock.inspect().unwrap().volume, 12000, 1);
}

/** What a command reports in process, as typed events. */
private class Progress {
  public final events:Array<ProgressEvent> = [];

  public function new() {}

  public function reporter():ProgressReporter return ProgressReporter(event -> {
    events.push(event);
  });

  /** Checks that the reports rise to `total`, and that there are `count` of them. */
  public function reaches(total:Float, count:Int):Void {
    Expect.equal(events.length, count);
    var last = 0.0;
    for (event in events) {
      Expect.that(event.current > last && event.total == total);
      last = event.current;
    }
    Expect.equal(last, total);
  }
}

@:test function simulationReportsItsTicks():Void {
  final simulation = SimulationCommandHandler();
  defer simulation.dispose();
  final refused = Progress();
  Expect.equal(simulationCode(simulation.step(StepSimulationRequest(5), refused.reporter())), "no_simulation");
  Expect.equal(refused.events.length, 0);
  _ = simulation.create(CreateSimulationRequest()).unwrap();
  for (ticks => reports in [1 => 1, 7 => 7, 250 => 84, 1000 => 100]) {
    final progress = Progress();
    final before = simulation.inspect().unwrap().ticks;
    Expect.equal(simulation.step(StepSimulationRequest(ticks), progress.reporter()).unwrap().ticks, before + ticks);
    progress.reaches(ticks, reports);
  }
}

@:test function stockReportsItsMovesAndCutsTheSame():Void {
  final cnc = CncCommandHandler();
  final stock = StockCommandHandler(ProgramOnly(cnc));
  defer stock.dispose();
  _ = cnc.configureMachine(ConfigureMachineRequest(tools: [endMill()])).unwrap();
  // Passes that overlap, more of them than there are reports, and a rapid move through what is left.
  final passes = [for (pass in 0...150) 'G1 X${pass % 2 == 0 ? 25 : -25} Y${pass * 0.1 - 7} Z${9 - pass * 0.02} F600'];
  _ = cnc.openGcode(GcodeInput(source: slot(9, passes.join("\n") + "\nG0 X0 Y12"))).unwrap();
  _ = stock.create(block()).unwrap();
  final whole = stock.cutProgram().unwrap();
  Expect.that(whole.contacts > 0 && whole.moves > 150);
  _ = stock.reset().unwrap();
  final progress = Progress();
  Expect.equal(Json.encode(stock.cutProgram(progress.reporter()).unwrap()), Json.encode(whole));
  progress.reaches(whole.moves, Math.ceil(whole.moves / 2));
  Expect.that((progress.events[0].message ?? "").startsWith("line "));
}
