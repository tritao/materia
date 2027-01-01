import haxeon.mcp.CommandError;
import haxeon.mcp.CommandRegistry;
import haxeon.mcp.McpProtocol;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyMateKind;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.presentation.AssemblyPresentation.PresentationView;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.commands.ProjectCommandHandler;
import materia.project.commands.ProjectCommandService;
import materia.project.commands.ProjectCommandService.projectCommands;
import std.fs.Files;
import std.fs.TempDir;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** The command registry, the MCP protocol over it, and the project commands called with typed values and through MCP. */
class CommandTests {
  static var assertions = 0;

  static function check(condition:Bool, message:String):Void {
    assertions++;
    if (!condition) throw Exception("CommandTests failed: " + message);
  }

  static function same(actual:String, expected:String, message:String):Void
    check(actual == expected, '$message: expected $expected, got $actual');

  static function refused<T>(result:Result<T, CommandError>, code:String):Void switch result {
    case Ok(_): check(false, 'expected $code');
    case Err(error): same(error.code, code, "refusal");
  }

  static function fixtureDefinition():AssemblyDefinition {
    final origin = AssemblyFrame(0, 0, 0, 0, 0, 0, 1);
    return {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "bracket_assembly",
      lengthUnit: "mm",
      definitions: [
        {id: "base_plate", connectors: [{name: "rail_mount", frame: origin}, {name: "aux_mount", frame: origin}]},
        {
          id: "carriage",
          connectors: [{name: "slide_mount", frame: origin}, {name: "arm_pivot", frame: origin}]
        },
        {
          id: "swivel_arm",
          connectors: [{name: "pivot_bore", frame: origin}, {name: "tip_flange", frame: origin}]
        },
        {id: "sensor_bracket", connectors: [{name: "seat", frame: origin}]}
      ],
      occurrences: [
        {id: "base", definition: "base_plate", initialPose: origin, grounded: true},
        {id: "aux_sensor", definition: "sensor_bracket", initialPose: origin},
        {id: "carriage", definition: "carriage", initialPose: origin, groupPath: "motion"},
        {id: "arm", definition: "swivel_arm", initialPose: origin, groupPath: "motion"}
      ],
      joints: [
        {
          id: "slide_x",
          type: AssemblyJointType.Prismatic,
          role: AssemblyJointRole.Tree,
          parent: "base",
          parentConnector: "rail_mount",
          child: "carriage",
          childConnector: "slide_mount",
          axis: AssemblyVector(1, 0, 0),
          limits: {lower: 0.0, upper: 120.0, velocity: null, effort: null},
          defaultValue: 60.0
        },
        {
          id: "arm_pivot",
          type: AssemblyJointType.Revolute,
          role: AssemblyJointRole.Tree,
          parent: "carriage",
          parentConnector: "arm_pivot",
          child: "arm",
          childConnector: "pivot_bore",
          axis: AssemblyVector(0, 0, 1),
          limits: {lower: -1.5, upper: 1.5, velocity: null, effort: null},
          defaultValue: 0.0
        }
      ],
      mates: [
        {
          id: "sensor_seat",
          kind: AssemblyMateKind.Planar,
          first: "base",
          firstConnector: "aux_mount",
          second: "aux_sensor",
          secondConnector: "seat",
          axis: AssemblyVector(0, 0, 1),
          value: 0.0
        }
      ]
    };
  }

  static function opened():ProjectCommandHandler
    return ProjectCommandHandler(ProjectDocument.ofDefinition(fixtureDefinition()).unwrap());

  static function server(handler:ProjectCommandHandler):McpProtocol {
    final registry = CommandRegistry();
    registry.register(projectCommands(handler));
    return McpProtocol(registry, "1.2.3", "materia");
  }

  static function ask(server:McpProtocol, message:String):JsonValue {
    final response = server.handle(message);
    if (response == null) throw Exception('No response to $message');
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
    final commands = CommandRegistry();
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
      "project.set_occurrence_visibility project.apply_presentation_edit project.save project.undo project.redo",
      "the tools without readOnlyHint");
    same(byName.get("project.set_occurrence_visibility")?.field("inputSchema")?.toString() ?? "",
      '{"type":"object","properties":{"occurrence":{"type":"string","minLength":1,"description":"An occurrence of the document\'s own '
      + 'assembly, not of one nested in it."},"visible":{"type":"boolean"}},"required":["occurrence","visible"],'
      + '"additionalProperties":false,"title":"SetOccurrenceVisibilityRequest"}', "input schema");
  }

  static function toolCalls():Void {
    final handler = opened();
    final mcp = server(handler);
    final typed = handler.inspectOccurrence(InspectOccurrenceRequest("arm")).unwrap();
    same(tool(mcp, "project.inspect_occurrence", object([JsonField("occurrence", Text("arm"))])), Json.encode(typed),
      "MCP and a typed call answer alike");
    same(typed.joints.map(joint -> joint.id).join(","), "arm_pivot", "the arm's joints");
    same(typed.connectors.map(item -> item.name).join(","), "pivot_bore,tip_flange", "the arm's connectors");
    check(typed.part == null, "an HXON assembly has no geometry");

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

  static function definitionCommands():Void {
    final empty = ProjectCommandHandler();
    refused(empty.summarizeScene(), "no_document");
    refused(empty.undo(), "no_document");

    final handler = opened();
    refused(handler.undo(), "nothing_to_undo");
    check(handler.summarizeScene().unwrap().joints == 2, "compiled");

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
    check(handler.summarizeScene().unwrap().hiddenOccurrences == 1, "one hidden occurrence");
    handler.undo().unwrap();
    check(handler.summarizeScene().unwrap().hiddenOccurrences == 0, "undo restores visibility");
    handler.redo().unwrap();
    check(handler.summarizeScene().unwrap().hiddenOccurrences == 1, "redo repeats visibility");
    refused(handler.redo(), "nothing_to_redo");
    handler.undo().unwrap();
    handler.setOccurrenceVisibility(SetOccurrenceVisibilityRequest("base", false)).unwrap();
    refused(handler.redo(), "nothing_to_redo");
  }

  static function saving():Void {
    final directory = TempDir.create().unwrap();
    defer directory.dispose();
    final handler = opened();
    final json = '${directory.path}/arm.assembly.json';
    refused(ProjectCommandHandler().save(SaveProjectRequest(json)), "no_document");
    _ = handler.setOccurrenceVisibility(SetOccurrenceVisibilityRequest("arm", false)).unwrap();
    check(handler.save(SaveProjectRequest(json)).unwrap().leftOut == null, "everything is saved");
    refused(handler.save(SaveProjectRequest(json)), "file_exists");
    check(handler.save(SaveProjectRequest(json, overwrite: true)).isOk(), "replaces a file when asked to");
    refused(handler.save(SaveProjectRequest('${directory.path}/none/a.assembly.json')), "save_failed");
    refused(handler.save(SaveProjectRequest('${directory.path}/arm.mtrg')), "wrong_format");
    final definition = AssemblyDefinitionCodec.decode(Files.readText(json).unwrap());
    check(definition.occurrences.count(item -> item.visible == false) == 1, "the bare definition has the change");

    final view = PresentationView("tip", "Arm tip", Frame([{occurrence: "arm", subtree: false}], 0, 0.5, 1.2), [],
      [], 0.5);
    _ = handler.applyPresentationEdit(ApplyPresentationEditRequest(SaveView(view))).unwrap();
    check(handler.save(SaveProjectRequest(json, overwrite: true)).unwrap().leftOut != null,
      "says that the view is not in the file");
  }

  static function presentationEdits():Void {
    final handler = opened();
    function apply(edit:PresentationEdit):Result<PresentationList, CommandError>
      return handler.applyPresentationEdit(ApplyPresentationEditRequest(edit));
    final view = PresentationView("tip", "Arm tip", Frame([{occurrence: "arm", subtree: false}], 0, 0.5, 1.2), [],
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
      select: select, direction: AssemblyVector(0, 0, 1), distance: 40, stage: 1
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
    final definition = fixtureDefinition();
    final placed = scene with {
      assemblyDefinition: definition,
      parts: [scene.parts[0] with {id: "swivel_arm", materialId: "steel-c45"}]
    };
    final handler = ProjectCommandHandler(ProjectDocument.ofScene(placed).unwrap());
    final part = handler.inspectOccurrence(InspectOccurrenceRequest("arm")).unwrap().part;
    check(part != null && part.triangles == 4 && part.massKg == 2.4 && part.material == "steel-c45", "the arm's part");
    handler.setOccurrenceVisibility(SetOccurrenceVisibilityRequest("arm", false)).unwrap();
    final hidden = switch handler.document?.origin {
      case Scene(next): (next.assemblyDefinition?.occurrences ?? []).count(item -> item.visible == false);
      case _: null;
    };
    check(hidden == 1, "the scene's assembly has the change");
    check(definition.occurrences.count(item -> item.visible == false) == 0, "the scene given is left alone");
    refused(handler.document?.withDefinition(definition with {
      definitions: definition.definitions.concat([{id: "new", connectors: []}])
    }) ?? throw Exception("No scene is open"), "no_geometry");

    // A scene that is whole is written and read back with its change, its saved state included.
    final frame = AssemblyFrame(0, 0, 0, 0, 0, 0, 1);
    final whole = ProjectDocument.ofScene(scene with {
      presentation: null,
      assemblyDefinition: {
        schemaVersion: AssemblyDefinitionCodec.VERSION, id: "whole", lengthUnit: scene.lengthUnit,
        definitions: [{id: scene.parts[0].id, connectors: []}],
        occurrences: [{id: "one", definition: scene.parts[0].id, initialPose: frame}], joints: []
      },
      assemblyState: {
        schemaVersion: AssemblyDefinitionCodec.VERSION, definition: "whole", jointCoordinates: [],
        rootPoses: [{occurrence: "one", pose: frame}]
      }
    }).unwrap();
    final up = AssemblyFrame(0, 0, 7, 0, 0, 0, 1);
    final moved = whole.withDefinition(whole.definition with {
      occurrences: [whole.definition.occurrences[0] with {initialPose: up}]
    }).unwrap();
    final read = SceneArtifact.tryDecode(moved.encode("whole.mtrg").unwrap()).unwrap();
    check((read.assemblyDefinition?.occurrences ?? [])[0]?.initialPose == up
      && (read.assemblyState?.rootPoses ?? [])[0]?.pose == up, "the scene file has the move");
    refused(moved.encode("whole.assembly.json"), "wrong_format");
  }

  public static function run(scene:SceneArtifactData):Int {
    assertions = 0;
    registry();
    protocol();
    toolList();
    toolCalls();
    definitionCommands();
    saving();
    presentationEdits();
    sceneCommands(scene);
    return assertions;
  }
}
