import MateriaMcpMain.openPart;
import MateriaMcpMain.openPlan;
import MateriaMcpMain.openProject;
import MateriaMcpMain.serve;
import archkit.Plan;
import materia.commands.McpProtocol;
import std.bytes.Bytes;
import std.fs.Files;
import std.fs.TempDir;
import std.io.IoError;
import std.io.Reader;
import std.io.Writer;
import std.json.Json;
import std.json.JsonObject;
import std.json.JsonValue;
import std.test.Expect;

/** Hands out its text a few bytes at a time, as a pipe may. */
private class TextInput implements Reader {
  final bytes:Bytes;
  var at = 0;

  public function new(text:String) bytes = Bytes.ofString(text);

  function readRange(buffer:Bytes, offset:Int, length:Int):Result<Int, IoError> {
    final count = length.min(bytes.length - at).min(7);
    buffer.blit(offset, bytes, at, count);
    at += count;
    return Ok(count);
  }
}

private class TextOutput implements Writer {
  public var text = "";
  final limit:Null<Int>;

  /** An output that is closed once it holds `limit` characters. */
  public function new(?limit:Int) this.limit = limit;

  function writeRange(buffer:Bytes, offset:Int, length:Int):Result<Void, IoError> {
    if (limit != null && text.codePointCount() >= limit) return Err(Closed);
    text += buffer.getString(offset, length);
    return Ok();
  }
}

@:test function servesEveryKitLineByLine():Void {
  final session = new McpSession(null, null,
    Plan.load(Embed.text("../../../../aec/archkit/examples/stack.hxon")).unwrap());
  defer session.dispose();
  final server = session.protocol();
  final output = new TextOutput();
  final input = new TextInput([
    '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}',
    '{"jsonrpc":"2.0","method":"notifications/initialized"}',
    '',
    '{"jsonrpc":"2.0","id":2,"method":"tools/list"}\r',
    '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"project.summarize_scene"}}',
    '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"arch.resize_room","arguments":{"room":"a0","side":"East","target":4500}}}'
  ].join("\n"));
  Expect.that(serve(server, input, output).isOk());
  final lines = output.text.split("\n");
  Expect.equal(lines.length, 5);
  Expect.equal(lines[4], "");
  Expect.that(lines[0].contains('"serverInfo":{"name":"materia"'));
  for (name in [
    "project.compile_assembly_hxon",
    "arch.resize_room",
    "cad.add_box",
    "assembly.set_mate",
    "cnc.open_gcode",
    "stock.cut_program",
    "simulation.step"
  ]) Expect.that(lines[1].contains('"$name"'));
  Expect.that(lines[2].contains('"isError":true')
    && lines[2].contains('"structuredContent":{"error":{"code":"no_document"'));
  Expect.that(lines[3].startsWith('{"jsonrpc":"2.0","id":4,') && lines[3].endsWith('"isError":false}}'));
  Expect.that(lines[3].contains("\\\"areaM2\\\":13.5"));
}

/** Calls a tool and returns its structured answer: the result, or the error when it `refuses`. */
function call(server:McpProtocol, name:String, args:String = "{}", refuses:Bool = false):JsonValue {
  final answer =
    server.handle('{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"$name","arguments":$args}}');
  final result = Json.parse(answer ?? "").unwrap().field("result");
  if (result?.field("isError")?.asBool() != refuses) throw new Exception('$name $args: $answer');
  return Json.parse(result?.field("content")?.at(0)?.field("text")?.asText() ?? "").unwrapOr(Null);
}

function refusal(server:McpProtocol, name:String, args:String = "{}"):String {
  final answer =
    server.handle('{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"$name","arguments":$args}}');
  final error = Json.parse(answer ?? "").unwrap().field("result")?.field("structuredContent")?.field("error");
  return error?.field("code")?.asText() ?? "";
}

/** Why a command refuses. */
function problem(server:McpProtocol, name:String, args:String):String {
  final answer =
    server.handle('{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"$name","arguments":$args}}');
  final result = Json.parse(answer ?? "").unwrap().field("result");
  Expect.that(result?.field("isError")?.asBool() == true);
  return result?.field("content")?.at(0)?.field("text")?.asText() ?? "";
}

function project(server:McpProtocol, field:String):Int
  return call(server, "project.summarize_scene").field(field)?.asInteger()?.toInt() ?? -1;

/** Where the project says an occurrence is. */
function height(server:McpProtocol, occurrence:String):Float
  return call(server, "project.inspect_occurrence", '{"occurrence":"$occurrence"}').field("occurrence")
    ?.field("initialPose")?.field("z")?.asNumber() ?? Math.NaN;

@:test function anAssemblyMadeByCommandsIsTheProject():Void {
  final directory = TempDir.create().unwrap();
  defer directory.dispose();
  final session = new McpSession();
  defer session.dispose();
  final server = session.protocol();
  Expect.equal(refusal(server, "assembly.list_occurrences"), "no_assembly");
  _ = call(server, "assembly.new_assembly", '{"id":"stack"}');
  Expect.equal(project(server, "occurrences"), 0);
  final path = '${directory.path}/stack.assembly.hxon';
  Expect.equal(refusal(server, "project.save", '{"path":"$path"}'), "empty_assembly");

  _ = call(server, "assembly.set_occurrence", '{"occurrence":"plate","component":"plate","grounded":true}');
  _ = call(server, "assembly.set_occurrence",
    '{"occurrence":"block","component":"block","pose":{"x":40,"y":-1.25,"z":70}}');
  Expect.equal(project(server, "occurrences"), 2);
  Expect.equal(height(server, "block"), 70.0);
  for (component => z in ["plate" => 10, "block" => -5]) _ = call(server, "assembly.set_connector",
    '{"component":"$component","connector":"face","pose":{"x":0,"y":0,"z":$z}}');
  _ = call(server, "assembly.set_mate",
    '{"mate":"seat","kind":"Planar","first":"plate","firstConnector":"face","second":"block","secondConnector":"face","value":2}');
  _ = call(server, "assembly.solve");
  Expect.near(height(server, "block"), 17, 1e-4);

  // Either service takes back and repeats what the other changed.
  _ = call(server, "project.undo");
  Expect.equal(height(server, "block"), 70.0);
  _ = call(server, "assembly.redo");
  Expect.near(height(server, "block"), 17, 1e-4);
  _ = call(server, "project.set_occurrence_visibility", '{"occurrence":"plate","visible":false}');
  _ = call(server, "assembly.undo");
  Expect.equal(project(server, "hiddenOccurrences"), 0);
  _ = call(server, "assembly.redo");

  _ = call(server, "project.save", '{"path":"$path"}');
  Expect.equal(refusal(server, "project.save", '{"path":"$path"}'), "file_exists");
  final again = new McpSession(openProject(path).unwrap()?.document);
  defer again.dispose();
  final reopened = again.protocol();
  Expect.equal(project(reopened, "mates"), 1);
  Expect.equal(project(reopened, "hiddenOccurrences"), 1);
  Expect.near(height(reopened, "block"), 17, 1e-4);
  Expect.that(call(reopened, "assembly.check_mates").field("converged")?.asBool() == true);

  // The bare definition is saved and opened too.
  final json = '${directory.path}/stack.assembly.json';
  _ = call(server, "project.save", '{"path":"$json"}');
  final bare = new McpSession(openProject(json).unwrap()?.document);
  defer bare.dispose();
  Expect.equal(project(bare.protocol(), "mates"), 1);
}

@:test function assemblyCommandsEditTheOpenProjectFile():Void {
  final directory = TempDir.create().unwrap();
  defer directory.dispose();
  final path = '${directory.path}/bracket.assembly.hxon';
  Files.writeText(path, Embed.text("../../../../core/projectkit/examples/bracket-assembly.assembly.hxon")).unwrap();
  final session = new McpSession(openProject(path).unwrap()?.document);
  defer session.dispose();
  final server = session.protocol();
  _ = call(server, "assembly.set_occurrence", '{"occurrence":"arm","pose":{"x":0,"y":0,"z":50}}');
  _ = call(server, "assembly.set_occurrence", '{"occurrence":"spare","component":"sensor_bracket"}');
  _ = call(server, "assembly.remove_mate", '{"mate":"sensor_seat"}');
  Expect.equal(project(server, "occurrences"), 5);
  Expect.equal(project(server, "mates"), 0);
  final source = call(server, "project.read_assembly_hxon").field("source")?.asText() ?? "";
  Expect.that(source.contains("// primary carriage travel") && source.contains("z = 50mm"));

  // A source compiled through the project is what the assembly commands then edit.
  _ = call(server, "project.compile_assembly_hxon", '{"source":${Json.print(Text(source))}}');
  Expect.equal(call(server, "assembly.list_occurrences").field("occurrences")?.asList()?.length ?? 0, 5);
  _ = call(server, "project.save", '{"path":"$path","overwrite":true}');
  final again = new McpSession(openProject(path).unwrap()?.document);
  defer again.dispose();
  Expect.equal(height(again.protocol(), "arm"), 50.0);
  Expect.equal(project(again.protocol(), "occurrences"), 5);
}

@:test function thePartAndThePlanAreInTheSameSession():Void {
  final directory = TempDir.create().unwrap();
  defer directory.dispose();
  final session = new McpSession(null, null,
    Plan.load(Embed.text("../../../../aec/archkit/examples/stack.hxon")).unwrap());
  defer session.dispose();
  final server = session.protocol();
  function part(of:McpProtocol):Null<JsonValue> return call(of, "project.inspect_session").field("part");
  function width(of:McpProtocol):Float return part(of)?.field("size")?.field("x")?.asNumber() ?? Math.NaN;
  final empty = call(server, "project.inspect_session");
  Expect.that(empty.field("project")?.asText() == null && (empty.field("plan")?.field("rooms")?.asNumber() ?? 0) > 0);

  _ = call(server, "cad.new_document");
  Expect.equal(part(server)?.field("features")?.asNumber() ?? -1, 0.0);
  final box = call(server, "cad.add_box", '{"x":20,"y":30,"z":10}');
  Expect.near(width(server), 20, 1e-4);
  final wide = box.field("parameters")?.asList()?.find(item -> item.field("value")?.asNumber() == 20);
  _ = call(server, "cad.set_parameter",
    '{"name":${wide?.field("name")?.toString()},"value":50,"feature":${box.field("id")?.toString()}}');
  Expect.near(width(server), 50, 1e-4);

  final path = '${directory.path}/box.json', building = '${directory.path}/stack.hxon';
  _ = call(server, "cad.save_document", '{"path":"$path"}');
  Expect.equal(refusal(server, "cad.save_document", '{"path":"$path"}'), "file_exists");
  _ = call(server, "arch.resize_room", '{"room":"a0","side":"East","target":4500}');
  _ = call(server, "arch.save_plan", '{"path":"$building"}');
  final again = new McpSession(null, openPart(path).unwrap()?.document, openPlan(building).unwrap()?.plan);
  defer again.dispose();
  Expect.near(width(again.protocol()), 50, 1e-4);
  Expect.that((call(again.protocol(), "arch.read_hxon").field("source")?.asText() ?? "")
    == (call(server, "arch.read_hxon").field("source")?.asText() ?? "-"));
}

@:test function aVariantIsSavedIntoItsOwnFile():Void {
  final directory = TempDir.create().unwrap();
  defer directory.dispose();
  final base = '${directory.path}/stack.hxon',
    wide = '${directory.path}/wide.hxon',
    copy = '${directory.path}/copy.hxon';
  final house = Embed.text("../../../../aec/archkit/examples/stack.hxon");
  Files.writeText(base, house).unwrap();
  Files.writeText(wide,
    'variant "Wide" {\n  base = "stack.hxon"\n  // Room for a table.\n  set "a0" { width = 4300mm }\n  set "b0" { x = 4300mm }\n}\n')
    .unwrap();
  final opened = openPlan(wide).unwrap();
  final session = new McpSession(null, null, opened?.plan, opened?.variant);
  defer session.dispose();
  final server = session.protocol();
  _ = call(server, "arch.resize_room", '{"room":"a0","side":"East","target":4500}');
  // A lower layer is never written, even when the client asks to overwrite.
  Expect.that(problem(server, "arch.save_plan",
    '{"path":"$base","overwrite":true}').contains("would lose that document"));
  _ = call(server, "arch.save_plan", '{"path":"$wide","overwrite":true}');
  Expect.equal(Files.readText(base).unwrap(), house);
  final saved = Files.readText(wide).unwrap();
  Expect.that(saved.contains("4500mm") && saved.contains("// Room for a table.") && !saved.contains("Building"));
  // Another name gives a second variant of the same building.
  _ = call(server, "arch.save_plan", '{"path":"$copy"}');
  Expect.equal(Files.readText(copy).unwrap(), saved);
  Expect.equal(openPlan(copy).unwrap()?.plan?.binding?.document?.source ?? "",
    openPlan(wide).unwrap()?.plan?.binding?.document?.source ?? "-");
  _ = call(server, "arch.apply_hxon", '{"source":${JsonValue.Text(house).toString()}}');
  Expect.that(problem(server, "arch.save_plan", '{"path":"$wide","overwrite":true}').contains("stack.hxon"));
}

/** Three files beside each other: an assembly, a variant that lifts its arm, and one on top that shifts its arm. */
function assemblyVariants(directory:String):{base:String, high:String, both:String, text:Map<String, String>} {
  final base = '$directory/bracket.assembly.hxon',
    high = '$directory/high.hxon',
    both = '$directory/both.assembly.hxon';
  final text = [
    base => Embed.text("../../../../core/projectkit/examples/bracket-assembly.assembly.hxon"),
    high => 'variant "High" { base = "bracket.assembly.hxon" set "0503" { z = 40mm } }\n',
    both
      => 'variant "Both" {\n  base = "bracket.assembly.hxon"\n  overlays = ["high.hxon"]\n  // Clear of the cable.\n  set "0503" { y = 5mm }\n}\n'
  ];
  for (path => source in text) Files.writeText(path, source).unwrap();
  return {base: base, high: high, both: both, text: text};
}

@:test function anAssemblyVariantIsSavedIntoItsOwnFile():Void {
  final directory = TempDir.create().unwrap();
  defer directory.dispose();
  final files = assemblyVariants(directory.path.toString());
  final opened = openProject(files.both).unwrap();
  final session = new McpSession(opened?.document, null, null, null, opened?.variant);
  defer session.dispose();
  final server = session.protocol();
  Expect.equal(height(server, "arm"), 40.0);
  final occurrences = project(server, "occurrences");

  // An edit of the assembly, one of the project, and a new occurrence.
  _ = call(server, "assembly.set_occurrence", '{"occurrence":"arm","pose":{"x":0,"y":5,"z":50}}');
  _ = call(server, "project.set_occurrence_visibility", '{"occurrence":"arm","visible":false}');
  _ = call(server, "assembly.set_occurrence", '{"occurrence":"spare","component":"sensor_bracket"}');
  // The files below are never written, even when the client asks to overwrite.
  for (path in [files.base, files.high]) {
    Expect.that(problem(server, "project.save",
      '{"path":"$path","overwrite":true}').contains("would lose that document"));
    Expect.equal(refusal(server, "project.save", '{"path":"$path","overwrite":true}'), "save_refused");
  }
  Expect.equal(refusal(server, "project.save", '{"path":"${files.both}"}'), "file_exists");
  _ = call(server, "project.save", '{"path":"${files.both}","overwrite":true}');
  for (path in [files.base, files.high]) Expect.equal(Files.readText(path).unwrap(), files.text[path] ?? "");
  final saved = Files.readText(files.both).unwrap();
  Expect.that(saved.startsWith('variant "Both"') && saved.contains("// Clear of the cable.") && saved.contains("50mm")
    && saved.contains("spare") && !saved.contains("Rail Span"));

  final again = new McpSession(openProject(files.both).unwrap()?.document);
  defer again.dispose();
  Expect.equal(height(again.protocol(), "arm"), 50.0);
  Expect.equal(project(again.protocol(), "hiddenOccurrences"), 1);
  Expect.equal(project(again.protocol(), "occurrences"), occurrences + 1);

  // Undone edits leave the file again, and another name gives a second variant.
  for (_ in 0...3) _ = call(server, "project.undo");
  final copy = '${directory.path}/copy.assembly.hxon';
  _ = call(server, "project.save", '{"path":"$copy"}');
  Expect.that(!Files.readText(copy).unwrap().contains("spare"));
  final second = new McpSession(openProject(copy).unwrap()?.document);
  defer second.dispose();
  Expect.equal(height(second.protocol(), "arm"), 40.0);
  // A variant can have a plain name. A complete assembly cannot.
  final plain = '${directory.path}/plain.hxon';
  _ = call(server, "project.save", '{"path":"$plain"}');
  Expect.equal(Files.readText(plain).unwrap(), Files.readText(copy).unwrap());
  Expect.equal(refusal(second.protocol(), "project.save", '{"path":"$plain","overwrite":true}'), "wrong_format");
  // The whole assembly can still be exported.
  final json = '${directory.path}/both.assembly.json';
  _ = call(server, "project.save", '{"path":"$json"}');
  final bare = new McpSession(openProject(json).unwrap()?.document);
  defer bare.dispose();
  Expect.equal(project(bare.protocol(), "occurrences"), occurrences);
  // Another assembly has no place in the variant.
  _ = call(server, "project.compile_assembly_hxon",
    '{"source":${JsonValue.Text(files.text[files.base] ?? "").toString()}}');
  Expect.that(problem(server, "project.save",
    '{"path":"${files.both}","overwrite":true}').contains("bracket.assembly.hxon"));
}

@:test function aProblemInAnAssemblyVariantNamesItsFile():Void {
  final directory = TempDir.create().unwrap();
  defer directory.dispose();
  final files = assemblyVariants(directory.path.toString());
  function fails(reason:String):Void switch openProject(files.both) {
    case Ok(_): Expect.that(false);
    case Err(error): Expect.that(error.contains(reason));
  }
  Files.writeText(files.high, 'variant "High" { base = "bracket.assembly.hxon" set "0503" { z = "up" } }').unwrap();
  fails("high.hxon");
  Files.writeText(files.high, 'variant "High" { base = "bracket.assembly.hxon" set "9999" { z = 1mm } }').unwrap();
  fails("#9999");
  Files.remove(files.high).unwrap();
  fails("high.hxon");
}

@:test function theOpenProgramCutsTheOpenPartOutOfTheStock():Void {
  final session = new McpSession();
  defer session.dispose();
  final server = session.protocol();
  function number(value:JsonValue, field:String):Float return value.field(field)?.asNumber() ?? Math.NaN;
  Expect.equal(refusal(server, "stock.create", '{"shape":{"AroundPart":[{"top":2}]}}'), "no_part");

  // 40 by 30 by 10, centred on X and Y with its bottom at zero.
  _ = call(server, "cad.new_document");
  _ = call(server, "cad.add_box", '{"x":40,"y":30,"z":10}');
  final stock = call(server, "stock.create", '{"shape":{"AroundPart":[{"top":2}]},"resolution":0.5}');
  Expect.near(number(stock, "volume"), 14400, 1);

  // The program's zero is the top of the part, so its slot takes 40 by 10 of the 2 on top.
  _ = call(server, "cnc.set_tool", '{"number":1,"shape":{"Flat":[{"diameter":10,"fluteLength":20}]}}');
  _ = call(server, "cnc.set_work_offset", '{"offset":"G54","origin":{"x":0,"y":0,"z":10}}');
  final source = "G21 G90 G17 G54\\nT1 M6\\nS8000 M3\\nG0 X-30 Y0 Z20\\nG0 Z0\\nG1 X30 F600\\nG0 Z20\\nM30";
  _ = call(server, "cnc.open_gcode", '{"source":"$source"}');
  final program = call(server, "project.inspect_session").field("program");
  Expect.equal(program?.field("tools")?.at(0)?.asNumber() ?? -1, 1.0);

  final cut = call(server, "stock.cut_program");
  Expect.near(number(cut, "removedVolume"), 800, 20);
  Expect.equal(number(cut, "contacts"), 0.0);
  final sound = call(server, "stock.compare_part");
  Expect.near(number(sound, "leftoverVolume"), 1600, 20);
  Expect.near(number(sound, "gougeVolume"), 0, 1);
  Expect.equal(sound.field("gougingLines")?.asList()?.length ?? -1, 0);

  // Set 1 too low, the same program cuts into the part, and the comparison names the line that does.
  _ = call(server, "cnc.set_work_offset", '{"offset":"G54","origin":{"x":0,"y":0,"z":9}}');
  _ = call(server, "stock.reset");
  _ = call(server, "stock.cut_program");
  final gouged = call(server, "stock.compare_part");
  Expect.near(number(gouged, "gougeVolume"), 400, 20);
  Expect.equal(gouged.field("gougingLines")?.toString() ?? "", "[6]");

  _ = call(server, "cad.add_box", '{"x":60,"y":30,"z":10}');
  Expect.equal(refusal(server, "stock.compare_part"), "part_outside_stock");
}

/** The messages the server writes in answer to `lines`. */
function served(session:McpSession, lines:Array<String>):Array<JsonValue> {
  final output = new TextOutput();
  Expect.that(serve(session.protocol(), new TextInput(lines.join("\n")), output).isOk());
  return [for (line in output.text.split("\n")) if (line != "") Json.parse(line).unwrap()];
}

function toolCall(id:Int, name:String, args:String, meta:String = ""):String
  return '{"jsonrpc":"2.0","id":$id,"method":"tools/call","params":{"name":"$name","arguments":$args$meta}}';

/** Checks that `messages` are progress up to `total` for `token`, each further than the last, and then the answer to `id`. */
function progressThenAnswer(messages:Array<JsonValue>, token:String, total:Float, id:Int):Void {
  Expect.that(messages.length > 1);
  var last = 0.0;
  for (message in messages.slice(0, messages.length - 1)) {
    Expect.equal(message.field("method")?.asText() ?? "", "notifications/progress");
    Expect.that(message.field("id") == null);
    final params = message.field("params"), progress = params?.field("progress")?.asNumber() ?? Math.NaN;
    Expect.equal(params?.field("progressToken")?.toString() ?? "", token);
    Expect.equal(params?.field("total")?.asNumber() ?? Math.NaN, total);
    Expect.that(progress > last);
    last = progress;
  }
  Expect.equal(last, total);
  final answer = messages[messages.length - 1];
  Expect.equal(answer.field("id")?.asInteger()?.toInt() ?? -1, id);
  Expect.that(answer.field("result")?.field("isError")?.asBool() == false);
}

@:test function aCallWithATokenGetsItsProgressBeforeItsAnswer():Void {
  final session = new McpSession();
  defer session.dispose();
  _ = served(session, [toolCall(1, "simulation.create", "{}")]);
  final stepped = served(session,
    [toolCall(2, "simulation.step", '{"ticks":500}', ',"_meta":{"progressToken":"run"}')]);
  Expect.equal(stepped.length, 101);
  progressThenAnswer(stepped, '"run"', 500, 2);

  _ = served(session, [
    toolCall(3, "cnc.set_tool", '{"number":1,"shape":{"Flat":[{"diameter":10,"fluteLength":20}]}}'),
    toolCall(4, "cnc.open_gcode",
      '{"source":"G21 G90 G17 G54\\nT1 M6\\nS8000 M3\\nG0 X-30 Y0 Z20\\nG0 Z8\\nG1 X30 F600\\nG0 Z20\\nM30"}'),
    toolCall(5, "stock.create",
      '{"shape":{"Block":[{"minimum":{"x":-20,"y":-15,"z":0},"maximum":{"x":20,"y":15,"z":10}}]}}')
  ]);
  final cut = served(session, [toolCall(6, "stock.cut_program", "{}", ',"_meta":{"progressToken":7}')]);
  progressThenAnswer(cut, "7", cut.length - 1, 6);
  Expect.that(cut[0].field("params")?.field("message")?.asText()?.startsWith("line ") == true);
}

@:test function aCallWithoutATokenGetsOnlyItsAnswer():Void {
  final session = new McpSession();
  defer session.dispose();
  final answers = served(session, [
    toolCall(1, "simulation.create", "{}"),
    toolCall(2, "simulation.step", '{"ticks":50}'),
    toolCall(3, "simulation.step", '{"ticks":50}', ',"_meta":{}'),
    toolCall(4, "simulation.step", '{"ticks":50}', ',"_meta":{"progressToken":null}'),
    // Commands that report nothing, and calls that never reach one.
    toolCall(5, "simulation.inspect", "{}", ',"_meta":{"progressToken":1}'),
    toolCall(6, "simulation.step", '{"ticks":0}', ',"_meta":{"progressToken":1}'),
    toolCall(7, "simulation.step", '{"ticks":1,"progress":1}', ',"_meta":{"progressToken":1}')
  ]);
  Expect.equal(answers.map(answer -> answer.field("id")?.toString() ?? "none").join(","), "1,2,3,4,5,6,7");
  Expect.equal(answers[5].field("error")?.field("code")?.toString() ?? "", "-32602");
  Expect.that((answers[6].field("error")?.field("message")?.asText() ?? "").contains('Unknown argument "progress"'));
  // The reporter is not among the arguments a client is told of.
  final tools = served(session, ['{"jsonrpc":"2.0","id":8,"method":"tools/list"}'])[0].field("result")?.field("tools");
  final step = tools?.asList()?.find(tool -> tool.field("name")?.asText() == "simulation.step");
  Expect.equal([for (field in step?.field("inputSchema")?.field("properties")?.asObject() ?? JsonObject.of([]))
    field.name].join(","), "ticks");
}

@:test function cadHxonTopologyManifoldStlSheetAndSvgOverMcp():Void {
  final directory = TempDir.create().unwrap();
  defer directory.dispose();
  final session = new McpSession();
  defer session.dispose();
  final server = session.protocol();

  // 1. Open a `.part.hxon` parametric part with exported params, datum plane, and hole.
  final plateSource = 'part "Adapter Plate" #ap1 {\n'
    + '  length_unit = "mm"\n'
    + '  // Keep mounting hole centered.\n'
    + '  param "width" #p1 { export = true value = 60mm }\n'
    + '  datumPlane "Top Offset" #dp1 { mode = "offset" base = "XY" offset = 10mm }\n'
    + '  block "Plate" #b1 { x = param.width.value y = 40mm z = 10mm }\n'
    + '  hole "Center Bore" #h1 { target = #b1 style = "plain" mode = "through-all" x = 0mm y = 0mm diameter = 12mm }\n'
    + '}\n';
  final opened = call(server, "cad.open_hxon", '{"source":${Json.print(Text(plateSource))}}');
  Expect.equal(opened.field("partLabel")?.asText() ?? "", "Adapter Plate");
  Expect.equal(opened.field("timeline")?.asList()?.length ?? 0, 2);
  Expect.equal(opened.field("params")?.asList()?.length ?? 0, 1);
  Expect.equal(opened.field("datumPlanes")?.asList()?.length ?? 0, 1);

  // 2. Edit `#p1.value` preserving comments/formulas, verify bounds + undo/redo + atomic rollback on invalid edit.
  _ = call(server, "cad.edit_hxon_field", '{"blockId":"p1","field":"value","expression":"80mm"}');
  Expect.near(call(server, "cad.measure_bounds").field("size")?.field("x")?.asNumber() ?? 0.0, 80.0, 1e-4);
  final updatedSrc = call(server, "cad.read_hxon").field("source")?.asText() ?? "";
  Expect.that(updatedSrc.contains("// Keep mounting hole centered.") && updatedSrc.contains("80mm"));
  // Invalid edit rolls back cleanly without changing the open part.
  Expect.equal(refusal(server, "cad.edit_hxon_field", '{"blockId":"p1","field":"value","expression":"-5mm"}'),
    "recompute_failed");
  Expect.near(call(server, "cad.measure_bounds").field("size")?.field("x")?.asNumber() ?? 0.0, 80.0, 1e-4);
  // Undo / redo step cleanly across `.part.hxon` edits.
  _ = call(server, "cad.undo");
  Expect.near(call(server, "cad.measure_bounds").field("size")?.field("x")?.asNumber() ?? 0.0, 60.0, 1e-4);
  _ = call(server, "cad.redo");
  Expect.near(call(server, "cad.measure_bounds").field("size")?.field("x")?.asNumber() ?? 0.0, 80.0, 1e-4);

  // 3. Topology inspection reports persistent face/edge names, cylindrical bore face, and areas/lengths.
  final topo = call(server, "cad.inspect_topology", '{"maxFaces":32,"maxEdges":64}');
  Expect.equal(topo.field("solidCount")?.asInteger()?.toInt() ?? 0, 1);
  Expect.that((topo.field("faceCount")?.asInteger()?.toInt() ?? 0) >= 7);
  final faces = topo.field("faces")?.asList() ?? [];
  Expect.that(faces.exists(f -> f.field("surface")?.asText() == "cylinder"));

  // 4. Manifold fast-preview parity check passes with < 1% relative volume error.
  final fast = call(server, "cad.check_fast_preview", '{"circularSegments":64}');
  Expect.that(fast.field("lowered")?.asBool() == true);
  Expect.that(fast.field("watertight")?.asBool() == true);
  Expect.that((fast.field("triangleCount")?.asInteger()?.toInt() ?? 0) > 0);
  Expect.that((fast.field("relativeVolumeError")?.asNumber() ?? 1.0) < 0.01);

  // 5. Binary STL export + headless 4-view orthographic SVG preview + `.part.hxon` save/reopen via `openPart`.
  final stlPath = '${directory.path}/plate.stl';
  _ = call(server, "cad.export_stl", '{"path":"$stlPath"}');
  final stlBytes = Files.read(stlPath).unwrap();
  Expect.that(stlBytes.length > 84 && ((stlBytes.length - 84) % 50) == 0);
  final svgOut = call(server, "cad.render_views_svg", '{"width":640,"height":480}');
  final svgText = svgOut.field("svg")?.asText() ?? "";
  Expect.that(svgText.startsWith("<svg") && svgText.contains("Isometric") && svgText.contains("</svg>"));
  Expect.that((svgOut.field("edgeCount")?.asInteger()?.toInt() ?? 0) > 0);

  // Full HLR/section/BOM 2D engineering drawing export via `cad.export_drawing` (.svg and .dxf).
  final drwSvgPath = '${directory.path}/plate-drawing.svg';
  final drwDxfPath = '${directory.path}/plate-drawing.dxf';
  final drwSvgRes = call(server, "cad.export_drawing",
    '{"path":"$drwSvgPath","format":"A3","includeSection":true}');
  Expect.equal(drwSvgRes.field("viewCount")?.asInteger()?.toInt() ?? 0, 6);
  Expect.that(Files.readText(drwSvgPath).unwrap().contains("PARTS LIST"));
  _ = call(server, "cad.export_drawing", '{"path":"$drwDxfPath","format":"A3","includeSection":true}');
  final drwDxfText = Files.readText(drwDxfPath).unwrap();
  Expect.that(drwDxfText.contains("AC1009") && drwDxfText.contains("DASHED") && drwDxfText.contains("PARTS LIST"));

  final hxonPath = '${directory.path}/plate.part.hxon';
  _ = call(server, "cad.save_document", '{"path":"$hxonPath"}');
  final reopenedPart = openPart(hxonPath).unwrap();
  final reopenedSession = new McpSession(null, reopenedPart?.document, null, null, null, reopenedPart?.hxon);
  defer reopenedSession.dispose();
  Expect.near(call(reopenedSession.protocol(), "cad.measure_bounds").field("size")?.field("x")?.asNumber() ?? 0.0,
    80.0, 1e-4);

  // 6. Sheet-metal `.part.hxon` inspection & flat DXF/SVG export.
  final sheetSource = 'part "Bracket" #sh0 {\n'
    + '  length_unit = "mm"\n'
    + '  constrained "Base" #s1 {\n'
    + '    plane = "XY"\n'
    + '    point #p1 { x = -40mm y = -25mm }\n'
    + '    point #p2 { x = 40mm y = -25mm }\n'
    + '    point #p3 { x = 40mm y = 25mm }\n'
    + '    point #p4 { x = -40mm y = 25mm }\n'
    + '    line #l1 { start = "p1" end = "p2" }\n'
    + '    line #l2 { start = "p2" end = "p3" }\n'
    + '    line #l3 { start = "p3" end = "p4" }\n'
    + '    line #l4 { start = "p4" end = "p1" }\n'
    + '  }\n'
    + '  sheetBase "Wall" #sb1 { source = #s1 material = "steel.mild" thickness = 2mm k_factor = 0.4 }\n'
    + '}\n';
  final sheetInfo = call(server, "cad.open_hxon", '{"source":${Json.print(Text(sheetSource))}}');
  Expect.that(sheetInfo.field("isSheetMetal")?.asBool() == true);
  final dxfPath = '${directory.path}/bracket.dxf';
  final flatSvgPath = '${directory.path}/bracket.svg';
  _ = call(server, "cad.export_sheet_flat", '{"path":"$dxfPath"}');
  _ = call(server, "cad.export_sheet_flat", '{"path":"$flatSvgPath"}');
  Expect.that(Files.readText(dxfPath).unwrap().contains("SECTION"));
  Expect.that(Files.readText(flatSvgPath).unwrap().contains("<svg"));
}

@:test function servingEndsWhenProgressCannotBeWritten():Void {
  final session = new McpSession();
  defer session.dispose();
  _ = served(session, [toolCall(1, "simulation.create", "{}")]);
  final output = new TextOutput(1);
  Expect.that(!serve(session.protocol(), new TextInput([
    toolCall(2, "simulation.step", '{"ticks":50}', ',"_meta":{"progressToken":1}'),
    toolCall(3, "simulation.step", '{"ticks":50}')
  ].join("\n")), output).isOk());
  // The step under way ran to its end; the next message was not read.
  Expect.equal(session.simulation.inspect().unwrap().ticks, 50);
}
