import cadkit.commands.AssemblyCommandHandler;
import cadkit.commands.AssemblyCommandService;
import cadkit.commands.AssemblyCommandService.assemblyCommands;
import cadkit.commands.CadCommandHandler;
import cadkit.commands.CadCommandService;
import cadkit.commands.CadCommandService.cadCommands;
import cnckit.commands.CncCommandHandler;
import cnckit.commands.CncCommandService;
import cnckit.commands.CncCommandService.cncCommands;
import projectkit.commands.CommandRegistry;
import projectkit.commands.McpProtocol;
import nativekit.sim.commands.SimulationCommandHandler;
import nativekit.sim.commands.SimulationCommandService;
import nativekit.sim.commands.SimulationCommandService.simulationCommands;
import std.fs.Files;
import std.fs.TempDir;
import std.json.Json;
import std.json.JsonValue;
import std.rpc.ServiceDispatch;
import std.test.Expect;
import stockkit.commands.StockCommandHandler;
import stockkit.commands.StockCommandService;
import stockkit.commands.StockCommandService.stockCommands;
import toolpathkit.path.ToolpathProgram;

/** An MCP client of some commands, which checks how each call ends. */
private class Client {
  final protocol:McpProtocol;

  public function new(commands:Array<ServiceMethodInfo>) {
    final registry = new CommandRegistry();
    registry.register(commands);
    protocol = new McpProtocol(registry, "test");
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

@:test function cadTypedCalls():Void {
  final cad = new CadCommandHandler();
  defer cad.dispose();
  Expect.equal(cadCode(cad.inspectDocument()), "no_document");
  Expect.equal(cad.newDocument().unwrap().lengthUnit, "mm");
  Expect.equal(cadCode(cad.measureBounds(CadShapeRequest())), "no_shape");
  final box = cad.addBox(AddBoxRequest(20, 30, 10, "Base")).unwrap();
  Expect.equal(box.label, "Base");
  Expect.equal(box.parameters.length, 3);

  final bounds = cad.measureBounds(CadShapeRequest()).unwrap();
  Expect.near(bounds.size.x, 20, 1e-4);
  Expect.near(bounds.minimum.y, -15, 1e-4);
  Expect.near(bounds.maximum.z, 10, 1e-4);
  final mass = cad.measureMass(CadMassRequest(2700)).unwrap();
  Expect.near(mass.volumeM3, 6e-6, 1e-12);
  Expect.near(mass.massKg, 0.0162, 1e-9);
  Expect.near(mass.surfaceAreaM2, 2.2e-3, 1e-9);
  Expect.near(mass.centerOfMass.z, 5, 1e-6);
  Expect.near(mass.inertia.xx, 0.0162 * (0.03 * 0.03 + 0.01 * 0.01) / 12, 1e-12);

  // A change shows in what is measured, and undo and redo move between the two.
  final width = box.parameters.find(item -> item.value == 20);
  if (width == null) throw new Exception("The box has no parameter of 20 mm");
  Expect.equal(width.unit, "mm");
  final wider = SetCadParameterRequest(width.name, 50, box.id);
  Expect.equal(cad.setParameter(wider).unwrap().value, 50.0);
  Expect.near(cad.measureBounds(CadShapeRequest()).unwrap().size.x, 50, 1e-4);
  _ = cad.undo().unwrap();
  Expect.near(cad.measureBounds(CadShapeRequest()).unwrap().size.x, 20, 1e-4);
  _ = cad.redo().unwrap();
  Expect.near(cad.measureBounds(CadShapeRequest()).unwrap().size.x, 50, 1e-4);
  Expect.equal(cadCode(cad.redo()), "nothing_to_redo");

  final before = cad.readDocument().unwrap().source;
  Expect.that(cad.setParameter(SetCadParameterRequest(width.name, -1, box.id)).isErr());
  Expect.equal(cad.readDocument().unwrap().source, before);
  Expect.near(cad.measureBounds(CadShapeRequest()).unwrap().size.x, 50, 1e-4);
  Expect.equal(cadCode(cad.setParameter(SetCadParameterRequest("nope", 1, box.id))), "unknown_parameter");
  Expect.equal(cadCode(cad.setParameter(SetCadParameterRequest("nope", 1))), "unknown_parameter");
  Expect.equal(cadCode(cad.setParameter(SetCadParameterRequest(width.name, 1, 99))), "unknown_feature");

  final pin = cad.addCylinder(AddCylinderRequest(5, 40)).unwrap();
  Expect.that(cad.inspectDocument().unwrap().output == pin.id);
  Expect.near(cad.measureBounds(CadShapeRequest()).unwrap().maximum.z, 40, 1e-4);
  Expect.near(cad.measureBounds(CadShapeRequest(box.id)).unwrap().maximum.z, 10, 1e-4);

  // The JSON opens as the same document, and a broken one leaves the open document alone.
  final saved = cad.readDocument().unwrap();
  Expect.equal(cadCode(cad.openDocument(CadDocumentSource("{}"))), "invalid_document");
  Expect.equal(cad.inspectDocument().unwrap().features.length, 2);
  Expect.equal(cad.openDocument(saved).unwrap().features.length, 2);
  Expect.equal(cad.readDocument().unwrap().source, saved.source);
}

@:test function cadExportsStep():Void {
  final cad = new CadCommandHandler();
  defer cad.dispose();
  _ = cad.newDocument().unwrap();
  final directory = TempDir.create().unwrap();
  defer directory.dispose();
  final path = '${directory.path}/box.step';
  Expect.equal(cadCode(cad.exportStep(ExportStepRequest(path))), "no_shape");
  _ = cad.addBox(AddBoxRequest(1, 2, 3)).unwrap();
  Expect.equal(cad.exportStep(ExportStepRequest(path)).unwrap().path, path);
  Expect.that(Files.readText(path).unwrap().startsWith("ISO-10303-21"));
  Expect.equal(cadCode(cad.exportStep(ExportStepRequest(path))), "file_exists");
  Expect.that(cad.exportStep(ExportStepRequest(path, overwrite: true)).isOk());
}

@:test function cadOverMcp():Void {
  final cad = new CadCommandHandler();
  defer cad.dispose();
  final client = new Client(cadCommands(cad));
  client.refuses("no_document", "cad.inspect_document");
  _ = client.answer("cad.new_document");
  Expect.that(client.answer("cad.add_box", '{"x":20,"y":30,"z":10}').contains('"label":"Box"'));
  Expect.equal(client.answer("cad.measure_mass", '{"density":7850}'),
    Json.encode(cad.measureMass(CadMassRequest(7850)).unwrap()));
  client.refuses("unknown_feature", "cad.measure_bounds", '{"feature":99}');
  client.refuses("unknown_parameter", "cad.set_parameter", '{"name":"nope","value":1}');

  for (args in ['{"x":20,"y":30}', '{"x":0,"y":30,"z":10}', '{"x":"20","y":30,"z":10}'])
    client.invalid("cad.add_box", args);
  client.invalid("cad.add_cylinder", '{"radius":-1,"height":1}');
  client.invalid("cad.measure_mass", '{"density":0}');
  client.invalid("cad.measure_bounds", '{"feature":0}');
  client.invalid("cad.set_parameter", '{"name":"","value":1}');
  client.invalid("cad.export_step", '{"path":"box.txt"}');
  Expect.equal(cad.inspectDocument().unwrap().features.length, 1);
}

@:test function unknownArgumentsNeverReachTheCommand():Void {
  final cad = new CadCommandHandler();
  defer cad.dispose();
  final client = new Client(cadCommands(cad));
  client.invalid("cad.new_document", '{"unit":"mm"}');
  Expect.equal(cadCode(cad.inspectDocument()), "no_document");
  _ = cad.newDocument().unwrap();
  // The label is optional, so only its misspelt name is wrong.
  final mistyped = client.invalid("cad.add_box", '{"x":20,"y":30,"z":10,"lable":"Base"}');
  Expect.that(mistyped.contains('Unknown argument "lable"'));
  Expect.equal(cad.inspectDocument().unwrap().features.length, 0);
  _ = client.answer("cad.add_box", '{"x":20,"y":30,"z":10,"label":"Base"}');
  Expect.equal(cad.inspectDocument().unwrap().features.length, 1);

  final assembly = new AssemblyCommandHandler();
  _ = assembly.newAssembly(NewAssemblyRequest("stack")).unwrap();
  final nested = new Client(assemblyCommands(assembly));
  _ = nested.invalid("assembly.set_occurrence",
    '{"occurrence":"plate","component":"plate","pose":{"x":0,"y":0,"z":0,"yaw":1}}');
  Expect.equal(assembly.listOccurrences().unwrap().occurrences.length, 0);
}

@:test function schemasGiveLiteralDefaults():Void {
  final cad = new CadCommandHandler();
  defer cad.dispose();
  final box = cadCommands(cad).find(command -> command.name == "cad.add_box");
  if (box == null) throw new Exception("There is no cad.add_box");
  Expect.equal(box.inputSchema.field("properties")?.field("label")?.field("default")?.asText() ?? "", "Box");
}

/** A grounded plate and a block, each with a connector `face`, the block's 5 below its origin. */
function plateAndBlock():AssemblyCommandHandler {
  final assembly = new AssemblyCommandHandler();
  _ = assembly.newAssembly(NewAssemblyRequest("stack")).unwrap();
  _ = assembly.setOccurrence(SetAssemblyOccurrenceRequest("plate", "plate", grounded: true)).unwrap();
  _ = assembly.setOccurrence(SetAssemblyOccurrenceRequest("block", "block", AssemblyPose(40, 0, 70))).unwrap();
  _ = assembly.setConnector(SetAssemblyConnectorRequest("plate", "face", AssemblyPose(0, 0, 10))).unwrap();
  _ = assembly.setConnector(SetAssemblyConnectorRequest("block", "face", AssemblyPose(0, 0, -5))).unwrap();
  return assembly;
}

@:test function assemblyTypedCalls():Void {
  final empty = new AssemblyCommandHandler();
  Expect.equal(cadCode(empty.listOccurrences()), "no_assembly");
  _ = empty.newAssembly(NewAssemblyRequest("empty")).unwrap();
  Expect.equal(cadCode(empty.checkMates()), "empty_assembly");
  Expect.equal(cadCode(empty.setOccurrence(SetAssemblyOccurrenceRequest("a"))), "missing_component");

  final assembly = plateAndBlock();
  Expect.equal(assembly.listOccurrences().unwrap().occurrences.map(item -> '${item.id}:${item.grounded}').join(","),
    "plate:true,block:false");
  Expect.equal(assembly.checkMates().unwrap().degreesOfFreedom, 6);
  final seat = assembly.setMate(SetAssemblyMateRequest("seat", Planar, "plate", "face", "block", "face", value: 2))
    .unwrap();
  Expect.equal(seat.axis.z, 1.0);

  // Checking moves nothing; solving puts the block's face 2 above the plate's.
  final check = assembly.checkMates().unwrap();
  Expect.that(check.converged);
  Expect.equal(check.degreesOfFreedom, 3);
  Expect.equal(check.movable.join(","), "block");
  final loose = assembly.inspectOccurrence(AssemblyOccurrenceRequest("block")).unwrap();
  Expect.near(loose.worldPose.z, 70, 1e-9);
  Expect.that(assembly.solve().unwrap().converged);
  final seated = assembly.inspectOccurrence(AssemblyOccurrenceRequest("block")).unwrap();
  Expect.near(seated.worldPose.z, 17, 1e-4);
  Expect.near(seated.connectors[0].pose.z, 12, 1e-4);
  Expect.equal(seated.mates.map(mate -> mate.id).join(","), "seat");

  _ = assembly.undo().unwrap();
  Expect.near(assembly.inspectOccurrence(AssemblyOccurrenceRequest("block")).unwrap().worldPose.z, 70, 1e-9);
  _ = assembly.redo().unwrap();
  Expect.equal(cadCode(assembly.redo()), "nothing_to_redo");

  // Mates that contradict each other are reported, and move nothing.
  _ = assembly.setMate(SetAssemblyMateRequest("lift", Planar, "plate", "face", "block", "face", value: 9)).unwrap();
  final conflict = assembly.checkMates().unwrap();
  Expect.equal(conflict.status, "conflicting");
  Expect.equal(conflict.conflicting.join(","), "lift,seat");
  Expect.equal(cadCode(assembly.solve()), "mates_conflicting");
  Expect.near(assembly.inspectOccurrence(AssemblyOccurrenceRequest("block")).unwrap().worldPose.z, 17, 1e-4);
  Expect.equal(assembly.removeMate(RemoveAssemblyMateRequest("lift")).unwrap().mates.length, 1);
  Expect.equal(cadCode(assembly.removeMate(RemoveAssemblyMateRequest("lift"))), "unknown_mate");

  // Changing one thing of an occurrence keeps the rest.
  final grounded = assembly.setOccurrence(SetAssemblyOccurrenceRequest("block", grounded: true)).unwrap();
  Expect.equal(grounded.component, "block");
  Expect.near(grounded.initialPose.z, 17, 1e-4);
  Expect.that(grounded.grounded);

  final saved = assembly.readDefinition().unwrap();
  final reopened = new AssemblyCommandHandler();
  Expect.equal(cadCode(reopened.openDefinition(AssemblyDefinitionSource("{}"))), "invalid_assembly");
  Expect.equal(reopened.openDefinition(saved).unwrap().occurrences.length, 2);
  Expect.equal(reopened.readDefinition().unwrap().source, saved.source);
}

@:test function assemblyRefusesInvalidEdits():Void {
  final assembly = plateAndBlock();
  final before = assembly.readDefinition().unwrap().source;
  function mate(kind:MateKind, second:String, connector:String, ?value:Float):String
    return cadCode(assembly.setMate(SetAssemblyMateRequest("m", kind, "plate", "face", second, connector,
      value:)));
  Expect.equal(mate(Lock, "nope", "face"), "unknown_occurrence");
  Expect.equal(mate(Lock, "block", "nope"), "invalid_edit");
  Expect.equal(mate(Distance, "block", "face"), "invalid_edit");
  Expect.equal(mate(Distance, "block", "face", 0), "invalid_edit");
  Expect.equal(mate(Angle, "block", "face", 4), "invalid_edit");
  Expect.equal(cadCode(assembly.setConnector(SetAssemblyConnectorRequest("nope", "face", AssemblyPose(0, 0, 0)))),
    "unknown_component");
  Expect.equal(cadCode(assembly.setOccurrence(SetAssemblyOccurrenceRequest("block",
    pose: AssemblyPose(0, 0, 0, qw: 0)))),
    "invalid_edit");
  Expect.equal(cadCode(assembly.inspectOccurrence(AssemblyOccurrenceRequest("nope"))), "unknown_occurrence");
  Expect.equal(assembly.readDefinition().unwrap().source, before);
  Expect.equal(cadCode(assembly.redo()), "nothing_to_redo");
}

@:test function assemblyOverMcp():Void {
  final assembly = new AssemblyCommandHandler();
  final client = new Client(assemblyCommands(assembly));
  client.refuses("no_assembly", "assembly.list_occurrences");
  _ = client.answer("assembly.new_assembly", '{"id":"stack"}');
  _ = client.answer("assembly.set_occurrence", '{"occurrence":"plate","component":"plate","grounded":true}');
  _ = client.answer("assembly.set_occurrence", '{"occurrence":"block","component":"plate","pose":{"x":1,"y":2,"z":3}}');
  _ = client.answer("assembly.set_connector",
    '{"component":"plate","connector":"face","pose":{"x":0,"y":0,"z":0}}');
  final weld = '{"mate":"weld","kind":"Lock","first":"plate","firstConnector":"face","second":"block",'
    + '"secondConnector":"face"}';
  Expect.that(client.answer("assembly.set_mate", weld).contains('"kind":"Lock"'));
  Expect.that(client.answer("assembly.solve").contains('"degreesOfFreedom":0'));
  Expect.equal(client.answer("assembly.inspect_occurrence", '{"occurrence":"block"}'),
    Json.encode(assembly.inspectOccurrence(AssemblyOccurrenceRequest("block")).unwrap()));
  client.refuses("unknown_occurrence", "assembly.inspect_occurrence", '{"occurrence":"nope"}');
  client.refuses("invalid_edit", "assembly.set_mate", weld.replace('"Lock"', '"Distance"'));

  client.invalid("assembly.set_mate", weld.replace('"Lock"', '"Glue"'));
  client.invalid("assembly.set_mate", weld.replace('"weld"', '""'));
  client.invalid("assembly.set_mate", '{"mate":"weld"}');
  client.invalid("assembly.set_occurrence", '{"occurrence":"block","pose":{"x":1}}');
  client.invalid("assembly.inspect_occurrence", '{"occurrence":7}');
}

@:test function simulationTypedCalls():Void {
  final simulation = new SimulationCommandHandler();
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
  final simulation = new SimulationCommandHandler();
  defer simulation.dispose();
  final client = new Client(simulationCommands(simulation));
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
  final cnc = new CncCommandHandler();
  Expect.equal(cncCode(cnc.inspectProgram()), "no_program");
  Expect.equal(cncCode(cnc.readGcode()), "no_program");
  Expect.equal(cnc.inspectMachine().workOffsets.length, 6);

  // A check opens nothing, and says where the problems are.
  final broken = cnc.checkGcode(GcodeSource("G21 G90\nG1 X10\nM30"));
  Expect.that(!broken.valid && broken.summary == null);
  Expect.that(broken.problems.any(problem -> problem.severity == Error && problem.line == 2));
  Expect.equal(cncCode(cnc.openGcode(GcodeSource("G21 G90\nG1 X10\nM30"))), "invalid_program");
  Expect.equal(cncCode(cnc.inspectProgram()), "no_program");

  _ = cnc.setTool(endMill()).unwrap();
  Expect.that(cnc.checkGcode(GcodeSource(slot(6))).valid);
  Expect.equal(cncCode(cnc.inspectProgram()), "no_program");
  final opened = cnc.openGcode(GcodeSource(slot(6))).unwrap();
  Expect.equal(opened.tools.join(","), "1");
  Expect.equal(opened.undefinedTools.length, 0);
  Expect.equal(opened.workOffsets.length, 1);
  Expect.near(opened.feedLength, 60, 1e-6);
  Expect.near(opened.feedSeconds, 6, 1e-6);
  Expect.near(opened.bounds?.minimum?.z ?? Math.NaN, 6, 1e-6);
  Expect.near(opened.bounds?.maximum?.x ?? Math.NaN, 30, 1e-6);
  Expect.near(opened.bounds?.maximum?.z ?? Math.NaN, 20, 1e-6);

  // A work offset moves the open program, and a machine it cannot run on is refused.
  _ = cnc.setWorkOffset(WorkOrigin(G54, CncPoint(100, 0, -6))).unwrap();
  Expect.near(cnc.inspectProgram().unwrap().bounds?.maximum?.x ?? Math.NaN, 130, 1e-6);
  _ = cnc.setHome(CncPoint(0, 0, 50)).unwrap();
  final tight = SetTravelRequest(CncBounds(CncPoint(0, -50, -50), CncPoint(120, 50, 50)));
  Expect.equal(cncCode(cnc.setTravel(tight)), "invalid_program");
  Expect.that(cnc.inspectMachine().travel == null);
  Expect.equal(cncCode(cnc.setTravel(SetTravelRequest(CncBounds(CncPoint(1, 0, 0), CncPoint(0, 1, 1))))),
    "invalid_travel");
  _ = cnc.setTravel(SetTravelRequest(CncBounds(CncPoint(0, -50, -50), CncPoint(200, 50, 50)))).unwrap();
  Expect.equal(cncCode(cnc.setHome(CncPoint(0, 0, 60))), "invalid_program");
  Expect.equal(cncCode(cnc.setTool(CncTool(2, BullNose(BullNoseCutter(10, 20, 8))))), "invalid_tool");
  Expect.equal(cnc.inspectMachine().tools.length, 1);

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
  final cnc = new CncCommandHandler();
  _ = cnc.setTool(endMill()).unwrap();
  final before = cnc.openGcode(GcodeSource(slot(6))).unwrap();
  final written = cnc.readGcode().unwrap();
  final directory = TempDir.create().unwrap();
  defer directory.dispose();
  final path = '${directory.path}/slot.ngc';
  Expect.equal(cnc.saveGcode(SaveGcodeRequest(path)).unwrap().path, path);
  Expect.equal(Files.readText(path).unwrap(), written.source);
  Expect.equal(cncCode(cnc.saveGcode(SaveGcodeRequest(path))), "file_exists");
  Expect.that(cnc.saveGcode(SaveGcodeRequest(path, overwrite: true)).isOk());
  final after = cnc.openGcode(written).unwrap();
  Expect.near(after.feedLength, before.feedLength, 1e-3);
  Expect.near(after.bounds?.minimum?.z ?? Math.NaN, before.bounds?.minimum?.z ?? 0, 1e-3);
}

@:test function cncOverMcp():Void {
  final cnc = new CncCommandHandler();
  final client = new Client(cncCommands(cnc));
  client.refuses("no_program", "cnc.inspect_program");
  final tool = '{"number":1,"shape":${Json.encode(CutterShape.Flat(PlainCutter(10, 20)))}}';
  _ = client.answer("cnc.set_tool", tool);
  Expect.that(client.answer("cnc.set_work_offset", '{"offset":"G55","origin":{"x":1,"y":2,"z":3}}')
    .contains('"offset":"G55","origin":{"x":1'));
  client.refuses("invalid_program", "cnc.open_gcode", '{"source":"G1 X10"}');
  Expect.equal(client.answer("cnc.open_gcode", Json.encode(GcodeSource(slot(6)))),
    Json.encode(cnc.inspectProgram().unwrap()));
  Expect.equal(client.answer("cnc.list_operations", '{"limit":3}'),
    Json.encode(cnc.listOperations(ListOperationsRequest(limit: 3)).unwrap()));

  client.invalid("cnc.open_gcode", '{"source":""}');
  client.invalid("cnc.open_gcode", "{}");
  client.invalid("cnc.set_tool", tool.replace('"number":1', '"number":0'));
  client.invalid("cnc.set_tool", tool.replace("Flat", "Square"));
  client.invalid("cnc.set_tool", tool.replace('"diameter":10', '"diameter":-10'));
  client.invalid("cnc.set_work_offset", '{"offset":"G53","origin":{"x":0,"y":0,"z":0}}');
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
  final cnc = new CncCommandHandler();
  final stock = new StockCommandHandler(new ProgramOnly(cnc));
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
  _ = cnc.setTool(endMill()).unwrap();
  _ = cnc.openGcode(GcodeSource(slot(6))).unwrap();
  final cut = stock.cutProgram().unwrap();
  Expect.near(cut.removedVolume, 1600, 40);
  Expect.equal(cut.contacts, 0);
  Expect.equal(cut.tools.map(tool -> tool.tool).join(","), "1");
  Expect.near(cut.stock.removedVolume, cut.removedVolume, 1e-3);
  Expect.near(cut.stock.bounds?.maximum?.z ?? Math.NaN, 10, 0.01);
  Expect.equal(cut.stock.pieces, 1);
  Expect.near(stock.cutProgram().unwrap().removedVolume, 0, 1);

  // Through to the bottom it leaves two pieces.
  _ = cnc.openGcode(GcodeSource(slot(-1))).unwrap();
  Expect.equal(stock.cutProgram().unwrap().stock.pieces, 2);

  final again = stock.reset().unwrap();
  Expect.near(again.removedVolume, 0, 1e-3);
  Expect.equal(again.moves, 0);

  // The tool's length and G43 cancel out, and a rapid move through material is reported with its line.
  _ = cnc.setTool(endMill(50)).unwrap();
  _ = cnc.openGcode(GcodeSource(slot(6, "G0 X30").replace("S8000", "G43 H1 S8000"))).unwrap();
  final crashed = stock.cutProgram().unwrap();
  Expect.near(crashed.removedVolume, 1600, 40);
  Expect.equal(crashed.firstContacts.map(contact -> '${contact.line}:${contact.tool}').join(","), "6:1");
  Expect.that(crashed.firstContacts[0].kind == Rapid);
}

@:test function stockOverMcp():Void {
  final cnc = new CncCommandHandler();
  final stock = new StockCommandHandler(new ProgramOnly(cnc));
  defer stock.dispose();
  final client = new Client(stockCommands(stock));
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
  final simulation = new SimulationCommandHandler();
  defer simulation.dispose();
  final refused = new Progress();
  Expect.equal(simulationCode(simulation.step(StepSimulationRequest(5), refused.reporter())), "no_simulation");
  Expect.equal(refused.events.length, 0);
  _ = simulation.create(CreateSimulationRequest()).unwrap();
  for (ticks => reports in [1 => 1, 7 => 7, 250 => 84, 1000 => 100]) {
    final progress = new Progress(), before = simulation.inspect().unwrap().ticks;
    Expect.equal(simulation.step(StepSimulationRequest(ticks), progress.reporter()).unwrap().ticks, before + ticks);
    progress.reaches(ticks, reports);
  }
}

@:test function stockReportsItsMovesAndCutsTheSame():Void {
  final cnc = new CncCommandHandler();
  final stock = new StockCommandHandler(new ProgramOnly(cnc));
  defer stock.dispose();
  _ = cnc.setTool(endMill()).unwrap();
  // Passes that overlap, more of them than there are reports, and a rapid move through what is left.
  final passes = [for (pass in 0...150) 'G1 X${pass % 2 == 0 ? 25 : -25} Y${pass * 0.1 - 7} Z${9 - pass * 0.02} F600'];
  _ = cnc.openGcode(GcodeSource(slot(9, passes.join("\n") + "\nG0 X0 Y12"))).unwrap();
  _ = stock.create(block()).unwrap();
  final whole = stock.cutProgram().unwrap();
  Expect.that(whole.contacts > 0 && whole.moves > 150);
  _ = stock.reset().unwrap();
  final progress = new Progress();
  Expect.equal(Json.encode(stock.cutProgram(progress.reporter()).unwrap()), Json.encode(whole));
  progress.reaches(whole.moves, Math.ceil(whole.moves / 2));
  Expect.that((progress.events[0].message ?? "").startsWith("line "));
}
