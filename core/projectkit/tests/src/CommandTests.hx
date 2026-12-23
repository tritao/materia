import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.commands.CommandError;
import materia.commands.CommandRegistry;
import materia.commands.McpProtocol;
import materia.commands.ProjectCommandHandler;
import materia.commands.ProjectCommandService;
import materia.commands.ProjectCommandService.projectCommands;
import materia.hxd.AssemblyHxd;
import materia.presentation.AssemblyPresentation.PresentationView;
import materia.project.SceneArtifact.SceneArtifactData;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** The command registry, the MCP protocol over it, and the project commands called with typed values and through MCP. */
class CommandTests {
  static var assertions = 0;

  static function check(condition:Bool, message:String):Void {
    assertions++;
    if (!condition) throw new Exception("CommandTests failed: " + message);
  }

  static function same(actual:String, expected:String, message:String):Void
    check(actual == expected, '$message: expected $expected, got $actual');

  static function refused<T>(result:Result<T, CommandError>, code:String):Void switch result {
    case Ok(_): check(false, 'expected $code');
    case Err(error): same(error.code, code, "refusal");
  }

  static function source():String return Embed.text("../../examples/bracket-assembly.assembly.hxd");

  static function opened():ProjectCommandHandler
    return new ProjectCommandHandler(ProjectDocument.ofAssembly(AssemblyHxd.parse(source()).unwrap()).unwrap());

  static function server(handler:ProjectCommandHandler):McpProtocol {
    final registry = new CommandRegistry();
    registry.register(projectCommands(handler));
    return new McpProtocol(registry, "1.2.3");
  }

  static function ask(server:McpProtocol, message:String):JsonValue {
    final response = server.handle(message);
    if (response == null) throw new Exception('No response to $message');
    return Json.parse(response).unwrap();
  }

  static function object(fields:Array<JsonField>):JsonValue return Object(JsonObject.of(fields));

  /** The text a tool answers with, after checking whether it reports an error. */
  static function tool(server:McpProtocol, name:String, args:JsonValue, isError:Bool = false):String {
    final params = object([JsonField("name", Text(name)), JsonField("arguments", args)]);
    final result = ask(server, Json.print(object([
      JsonField("jsonrpc", Text("2.0")),
      JsonField("id", Integer(7)),
      JsonField("method", Text("tools/call")),
      JsonField("params", params)
    ]))).field("result");
    check(result?.field("isError")?.asBool() == isError, '$name isError is $isError');
    final content = result?.field("content")?.at(0);
    same(content?.field("type")?.asText() ?? "", "text", '$name content type');
    return content?.field("text")?.asText() ?? "";
  }

  static function failure(server:McpProtocol, message:String, code:Int, id:String):Void {
    final response = ask(server, message);
    check(response.field("result") == null, 'no result for $message');
    same('${response.field("error")?.field("code")?.asInteger()}', '$code', 'error code of $message');
    same(response.field("id")?.toString() ?? "missing", id, 'id echoed for $message');
  }

  /** Why the protocol refuses the arguments of a call. */
  static function refusedCall(server:McpProtocol, name:String, args:String):String {
    final message = '{"jsonrpc":"2.0","id":8,"method":"tools/call","params":{"name":"$name","arguments":$args}}';
    failure(server, message, -32602, "8");
    return ask(server, message).field("error")?.field("message")?.asText() ?? "";
  }

  static function registry():Void {
    final commands = new CommandRegistry();
    final methods = projectCommands(opened());
    commands.register(methods);
    check(commands.list().length == methods.length, "every method is a command");
    same(commands.list()[0].name, "project.list_occurrences", "registration order");
    check(commands.find("project.undo") != null && commands.find("undo") == null, "commands go by their @:name");
    var duplicate = false;
    try commands.register(methods) catch (_:Exception) duplicate = true;
    check(duplicate && commands.list().length == methods.length, "a taken name is refused");
    same(commands.dispatchJson("nope", object([])).match(Err(InvalidArgs('Unknown command "nope"')))
      ? "refused" : "called",
      "refused", "unknown command");
    check(commands.dispatchJson("project.summarize_scene", object([])).isOk(), "dispatch by name");
  }

  static function protocol():Void {
    final mcp = server(opened());
    final started = ask(mcp,
      '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{}}}');
    same(started.toString(), '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2025-06-18","capabilities":'
      + '{"tools":{}},"serverInfo":{"name":"materia","version":"1.2.3"}}}', "initialize");
    final other = ask(mcp, '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"1999-01-01"}}');
    same(other.field("result")?.field("protocolVersion")?.asText() ?? "", "2025-11-25",
      "an unknown protocol version gets the newest");
    check(mcp.handle('{"jsonrpc":"2.0","method":"notifications/initialized"}') == null, "notifications get no answer");
    check(mcp.handle('{"jsonrpc":"2.0","method":"nope"}') == null, "an unknown notification gets no answer");
    same(ask(mcp, '{"jsonrpc":"2.0","id":"a","method":"ping"}').toString(), '{"jsonrpc":"2.0","id":"a","result":{}}',
      "ping, with a string id");

    failure(mcp, '{"jsonrpc":', -32700, "null");
    failure(mcp, '[]', -32600, "null");
    failure(mcp, '{"id":3,"method":"ping"}', -32600, "3");
    failure(mcp, '{"jsonrpc":"2.0","id":3}', -32600, "3");
    failure(mcp, '{"jsonrpc":"2.0","id":null,"method":"ping"}', -32600, "null");
    failure(mcp, '{"jsonrpc":"2.0","id":4,"method":"resources/list"}', -32601, "4");
    failure(mcp, '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":[1]}', -32602, "5");
    failure(mcp, '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{}}', -32602, "5");
    failure(mcp, '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"nope"}}', -32602, "5");
    failure(mcp,
      '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"project.undo","arguments":"now"}}', -32602, "5");
  }

  static function toolList():Void {
    final tools = ask(server(opened()), '{"jsonrpc":"2.0","id":1,"method":"tools/list"}').field("result")
      ?.field("tools")?.asList() ?? [];
    check(tools.length == projectCommands(opened()).length, "every command is a tool");
    final byName = [for (item in tools) item.field("name")?.asText() ?? "" => item];
    for (name => item in byName) {
      check((item.field("description")?.asText() ?? "") != "", '$name is described');
      same(item.field("inputSchema")?.field("type")?.asText() ?? "", "object", '$name takes an object');
    }
    same([for (name => item in byName)
      if (item.field("annotations")?.field("readOnlyHint")?.asBool() == false) name].join(" "),
      "project.compile_assembly_hxd project.set_occurrence_visibility project.apply_presentation_edit project.undo "
      + "project.redo", "the tools without readOnlyHint");
    same(byName.get("project.set_occurrence_visibility")?.field("inputSchema")?.toString() ?? "",
      '{"type":"object","properties":{"occurrence":{"type":"string","minLength":1,"description":"An occurrence of the document\'s own '
      + 'assembly, not of one nested in it."},"visible":{"type":"boolean"}},"required":["occurrence","visible"],'
      + '"additionalProperties":false}', "input schema");
  }

  static function toolCalls():Void {
    final handler = opened();
    final mcp = server(handler);
    final typed = handler.inspectOccurrence(InspectOccurrenceRequest("arm")).unwrap();
    same(tool(mcp, "project.inspect_occurrence", object([JsonField("occurrence", Text("arm"))])), Json.encode(typed),
      "MCP and a typed call answer alike");
    same(typed.joints.map(joint -> joint.id).join(","), "arm_pivot", "the arm's joints");
    same(typed.connectors.map(item -> item.name).join(","), "pivot_bore,tip_flange", "the arm's connectors");
    check(typed.part == null, "an HXD assembly has no geometry");

    same(tool(mcp, "project.inspect_occurrence", object([JsonField("occurrence", Text("leg"))]), true),
      'unknown_occurrence: No occurrence "leg"', "a refusal");
    // Arguments that do not fit the schema are the caller's mistake, not an answer of the tool.
    same(refusedCall(mcp, "project.inspect_occurrence", "{}"), 'Missing required argument "occurrence"',
      "a missing argument");
    for (args in ['{"occurrence":"arm","visible":"no"}', '{"occurrence":"","visible":true}'])
      check(refusedCall(mcp, "project.set_occurrence_visibility", args) != "", 'explains why it refuses $args');
    for (args in ['{"offset":-1}', '{"limit":1001}'])
      check(refusedCall(mcp, "project.list_occurrences", args) != "", 'explains why it refuses $args');
    check(handler.summarizeScene().unwrap().hiddenOccurrences == 0, "a refused call changes nothing");

    // One handler serves both: a change made over MCP is there for the program, and the other way round.
    tool(mcp, "project.set_occurrence_visibility",
      object([JsonField("occurrence", Text("arm")), JsonField("visible", Bool(false))]));
    check(handler.summarizeScene().unwrap().hiddenOccurrences == 1, "a change over MCP reaches typed callers");
    handler.undo().unwrap();
    same(tool(mcp, "project.summarize_scene", object([])), Json.encode(handler.summarizeScene().unwrap()),
      "a typed undo reaches MCP");
  }

  static function hxdCommands():Void {
    final handler = new ProjectCommandHandler();
    refused(handler.summarizeScene(), "no_document");
    refused(handler.undo(), "no_document");
    check(handler.validateAssemblyHxd(AssemblySourceRequest(source())).summary?.occurrences == 4, "a valid source");
    final broken = source().replace('component = "swivel_arm"', 'component = "missing"');
    final invalid = handler.validateAssemblyHxd(AssemblySourceRequest(broken));
    check(!invalid.valid && invalid.summary == null && (invalid.problem ?? "").contains("missing"),
      "an invalid source");
    check(handler.document == null, "checking opens nothing");
    refused(handler.compileAssemblyHxd(AssemblySourceRequest(broken)), "invalid_source");
    check(handler.compileAssemblyHxd(AssemblySourceRequest(source())).unwrap().joints == 2, "compiled");
    refused(handler.undo(), "nothing_to_undo");

    final page = handler.listOccurrences(ListOccurrencesRequest(offset: 1, limit: 2)).unwrap();
    same(page.total + ":" + page.occurrences.map(item -> item.id).join(","), "4:aux_sensor,carriage", "a page");
    check(handler.listOccurrences(ListOccurrencesRequest(offset: 9)).unwrap().occurrences.length == 0,
      "a page past the end");
    refused(handler.listOccurrences(ListOccurrencesRequest(limit: -1)), "invalid_range");
    refused(handler.listOccurrences(ListOccurrencesRequest("nope")), "unknown_occurrence");

    final before = handler.document;
    handler.setOccurrenceVisibility(SetOccurrenceVisibilityRequest("arm", true)).unwrap();
    check(handler.document == before, "showing what is shown changes nothing");
    check(!handler.setOccurrenceVisibility(SetOccurrenceVisibilityRequest("arm", false)).unwrap().visible, "hidden");
    final edited = handler.readAssemblyHxd().unwrap().source;
    check(edited.contains("visible = false") && edited.contains("// primary carriage travel"),
      "the change is written to the source, which keeps its comments");
    check(AssemblyHxd.parse(edited).unwrap().definition.occurrences[3].visible == false, "the source compiles hidden");
    handler.undo().unwrap();
    same(handler.readAssemblyHxd().unwrap().source, source(), "undo restores the source");
    handler.redo().unwrap();
    same(handler.readAssemblyHxd().unwrap().source, edited, "redo repeats the change");
    refused(handler.redo(), "nothing_to_redo");
    handler.undo().unwrap();
    handler.setOccurrenceVisibility(SetOccurrenceVisibilityRequest("base", false)).unwrap();
    refused(handler.redo(), "nothing_to_redo");
  }

  static function presentationEdits():Void {
    final handler = opened();
    function apply(edit:PresentationEdit):Result<PresentationList, CommandError>
      return handler.applyPresentationEdit(ApplyPresentationEditRequest(edit));
    final view = new PresentationView("tip", "Arm tip", Frame([{occurrence: "arm", subtree: false}], 0, 0.5, 1.2), [],
      [], 0.5);
    final listed = apply(SaveView(view)).unwrap();
    same(listed.views.map(item -> '${item.id}:${item.authored}').join(","), "assembled:false,tip:true",
      "a saved view is authored");
    view.label = "Changed by its owner";
    same(handler.listPresentations().unwrap().views[1].label, "Arm tip", "the document keeps its own view");
    check(apply(SaveView(view)).unwrap().views.length == 2, "saving again replaces the view");
    refused(apply(RemoveView("assembled")), "generated_view");
    refused(apply(RemoveView("nope")), "unknown_view");
    view.explode = 2;
    refused(apply(SaveView(view)), "invalid_presentation");
    final select = {occurrence: "arm", subtree: false};
    apply(SetExplode({
      select: select, direction: new AssemblyVector(0, 0, 1), distance: 40, stage: 1
    })).unwrap();
    check(handler.document?.presentation?.explode?.length == 1, "an offset is added");
    apply(ClearExplode(select)).unwrap();
    refused(apply(ClearExplode(select)), "unknown_explode");
    check(apply(RemoveView("tip")).unwrap().views.length == 1, "an authored view is removed");
    handler.undo().unwrap();
    check(handler.summarizeScene().unwrap().views == 2, "undo brings the view back");
  }

  static function sceneCommands(scene:SceneArtifactData):Void {
    refused(ProjectDocument.ofScene(scene), "no_assembly");
    final definition = AssemblyHxd.parse(source()).unwrap().definition;
    final placed = scene with {
      assemblyDefinition: definition,
      parts: [scene.parts[0] with {id: "swivel_arm", materialId: "steel-c45"}]
    };
    final handler = new ProjectCommandHandler(ProjectDocument.ofScene(placed).unwrap());
    final part = handler.inspectOccurrence(InspectOccurrenceRequest("arm")).unwrap().part;
    check(part != null && part.triangles == 4 && part.massKg == 2.4 && part.material == "steel-c45", "the arm's part");
    refused(handler.readAssemblyHxd(), "not_hxd");
    handler.setOccurrenceVisibility(SetOccurrenceVisibilityRequest("arm", false)).unwrap();
    final hidden = switch handler.document?.origin {
      case Scene(next): (next.assemblyDefinition?.occurrences ?? []).count(item -> item.visible == false);
      case _: null;
    };
    check(hidden == 1, "the scene's assembly has the change");
    check(definition.occurrences.count(item -> item.visible == false) == 0, "the scene given is left alone");
  }

  public static function run(scene:SceneArtifactData):Int {
    assertions = 0;
    registry();
    protocol();
    toolList();
    toolCalls();
    hxdCommands();
    presentationEdits();
    sceneCommands(scene);
    return assertions;
  }
}
