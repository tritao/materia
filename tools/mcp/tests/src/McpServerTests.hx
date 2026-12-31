import MateriaMcpMain.openPart;
import MateriaMcpMain.openPlan;
import MateriaMcpMain.openProject;
import haxeon.mcp.McpProtocol;
import materia.arch.Plan;
import materia.cad.parametric.BlueprintCompiler;
import materia.component.Blueprint;
import materia.mcp.server.McpStdioServer.serve;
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
  final session = McpSession(null, null,
    Plan.load(Embed.text("../../../../aec/arch/examples/stack.hxon")).unwrap());
  defer session.dispose();
  final server = session.protocol();
  final output = TextOutput();
  final input = TextInput([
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
    "project.summarize_scene",
    "arch.resize_room",
    "aec.check_house",
    "aec.budget",
    "aec.export_sheets",
    "aec.export_ifc",
    "aec.inspect_ifc",
    "aec.export_package",
    "aec.site_check",
    "aec.verify",
    "aec.render",
    "blueprint.check",
    "blueprint.inspect",
    "blueprint.edit",
    "blueprint.export",
    "blueprint.populate_fasteners",
    "blueprint.simulate_cycle",
    "cad.open_hxon",
    "cad.export",
    "cad.validate_hxon",
    "cad.validate_drawing",
    "cnc.open_gcode",
    "stock.cut_program",
    "simulation.step"
  ]) {
    Expect.that(lines[1].contains('"$name"'));
  }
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
  if (result?.field("isError")?.asBool() != refuses) throw Exception('$name $args: $answer');
  return Json.parse(result?.field("content")?.at(0)?.field("text")?.asText() ?? "").unwrapOr(Null);
}

function refusal(server:McpProtocol, name:String, args:String = "{}"):String {
  final answer =
    server.handle('{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"$name","arguments":$args}}');
  final error = Json.parse(answer ?? "").unwrap().field("result")?.field("structuredContent")?.field("error");
  return error?.field("code")?.asText() ?? "";
}

/** One section of `cad.inspect` of the open part. */
function inspected(server:McpProtocol, name:String, key:String):JsonValue
  return call(server, "cad.inspect", '{"include":["$name"]}').field(key) ?? Null;

function sizeX(server:McpProtocol):Float
  return inspected(server, "bounds", "boundsMm").field("size")?.field("x")?.asNumber() ?? 0.0;

/** Why a command refuses. */
function problem(server:McpProtocol, name:String, args:String):String {
  final answer =
    server.handle('{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"$name","arguments":$args}}');
  final result = Json.parse(answer ?? "").unwrap().field("result");
  Expect.that(result?.field("isError")?.asBool() == true);
  return result?.field("content")?.at(0)?.field("text")?.asText() ?? "";
}

@:test function thePartAndThePlanAreInTheSameSession():Void {
  final directory = TempDir.create().unwrap();
  defer directory.dispose();
  final session = McpSession(null, null,
    Plan.load(Embed.text("../../../../aec/arch/examples/stack.hxon")).unwrap());
  defer session.dispose();
  final server = session.protocol();
  function part(of:McpProtocol):Null<JsonValue> return call(of, "project.inspect_session").field("part");
  function width(of:McpProtocol):Float return part(of)?.field("size")?.field("x")?.asNumber() ?? Math.NaN;
  final empty = call(server, "project.inspect_session");
  Expect.that(empty.field("project")?.asText() == null && (empty.field("plan")?.field("rooms")?.asNumber() ?? 0) > 0);

  final boxHxon = 'part "Box" #p0 {\n'
    + '  length_unit = "mm"\n'
    + '  param "width" #w { export = true value = 20mm }\n'
    + '  block "Box" #b1 { x = param.width.value y = 30mm z = 10mm }\n'
    + '}\n';
  _ = call(server, "cad.open_hxon", '{"source":${jsonText(boxHxon)}}');
  Expect.near(width(server), 20, 1e-4);
  _ = call(server, "cad.edit_hxon_field", '{"blockId":"w","field":"value","expression":"50mm"}');
  Expect.near(width(server), 50, 1e-4);

  final path = '${directory.path}/box.part.hxon';
  final building = '${directory.path}/stack.hxon';
  _ = call(server, "cad.save_document", '{"path":"$path"}');
  Expect.equal(refusal(server, "cad.save_document", '{"path":"$path"}'), "file_exists");
  _ = call(server, "arch.resize_room", '{"room":"a0","side":"East","target":4500}');
  _ = call(server, "arch.save_plan", '{"path":"$building"}');
  final reopenedPart = openPart(path).unwrap();
  final again = McpSession(null, null, openPlan(building).unwrap()?.plan, null, reopenedPart);
  defer again.dispose();
  Expect.near(width(again.protocol()), 50, 1e-4);
  Expect.that((call(again.protocol(), "arch.read_hxon").field("source")?.asText() ?? "")
    == (call(server, "arch.read_hxon").field("source")?.asText() ?? "-"));

  // Legacy non-HXON part files (e.g. `.json`) are rejected cleanly.
  final legacyJson = '${directory.path}/legacy.part.json';
  Files.writeText(legacyJson, "{}").unwrap();
  switch openPart(legacyJson) {
    case Err(msg): Expect.that(msg.contains(".part.hxon"));
    case Ok(_): Expect.that(false, "expected openPart to reject non-.hxon files");
  }
}

@:test function aVariantIsSavedIntoItsOwnFile():Void {
  final directory = TempDir.create().unwrap();
  defer directory.dispose();
  final base = '${directory.path}/stack.hxon';
  final wide = '${directory.path}/wide.hxon';
  final copy = '${directory.path}/copy.hxon';
  final house = Embed.text("../../../../aec/arch/examples/stack.hxon");
  Files.writeText(base, house).unwrap();
  Files.writeText(wide,
    'variant "Wide" {\n  base = "stack.hxon"\n  // Room for a table.\n  set "a0" { width = 4300mm }\n  set "b0" { x = 4300mm }\n}\n')
    .unwrap();
  final opened = openPlan(wide).unwrap();
  final session = McpSession(null, null, opened?.plan, opened?.variant);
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

@:test function theOpenProgramCutsTheOpenPartOutOfTheStock():Void {
  final session = McpSession();
  defer session.dispose();
  final server = session.protocol();
  function number(value:JsonValue, field:String):Float return value.field(field)?.asNumber() ?? Math.NaN;
  Expect.equal(refusal(server, "stock.create", '{"shape":{"AroundPart":[{"top":2}]}}'), "no_part");

  // 40 by 30 by 10, centred on X and Y with its bottom at zero.
  final part40 = 'part "StockTest" #p0 { block "Block" #b1 { x = 40mm y = 30mm z = 10mm } }\n';
  _ = call(server, "cad.open_hxon", '{"source":${jsonText(part40)}}');
  final stock = call(server, "stock.create", '{"shape":{"AroundPart":[{"top":2}]},"resolution":0.5}');
  Expect.near(number(stock, "volume"), 14400, 1);

  // The program's zero is the top of the part, so its slot takes 40 by 10 of the 2 on top.
  _ = call(server, "cnc.configure_machine",
    '{"tools":[{"number":1,"shape":{"Flat":[{"diameter":10,"fluteLength":20}]}}]}');
  _ = call(server, "cnc.configure_machine", '{"workOffsets":[{"offset":"G54","origin":{"x":0,"y":0,"z":10}}]}');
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
  _ = call(server, "cnc.configure_machine", '{"workOffsets":[{"offset":"G54","origin":{"x":0,"y":0,"z":9}}]}');
  _ = call(server, "stock.reset");
  _ = call(server, "stock.cut_program");
  final gouged = call(server, "stock.compare_part");
  Expect.near(number(gouged, "gougeVolume"), 400, 20);
  Expect.equal(gouged.field("gougingLines")?.toString() ?? "", "[6]");

  _ = call(server, "cad.edit_hxon_field", '{"blockId":"b1","field":"x","expression":"60mm"}');
  Expect.equal(refusal(server, "stock.compare_part"), "part_outside_stock");
}

/** The messages the server writes in answer to `lines`. */
function served(session:McpSession, lines:Array<String>):Array<JsonValue> {
  final output = TextOutput();
  Expect.that(serve(session.protocol(), TextInput(lines.join("\n")), output).isOk());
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
    final params = message.field("params");
    final progress = params?.field("progress")?.asNumber() ?? Math.NaN;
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
  final session = McpSession();
  defer session.dispose();
  _ = served(session, [toolCall(1, "simulation.create", "{}")]);
  final stepped = served(session,
    [toolCall(2, "simulation.step", '{"ticks":500}', ',"_meta":{"progressToken":"run"}')]);
  Expect.equal(stepped.length, 101);
  progressThenAnswer(stepped, '"run"', 500, 2);

  _ = served(session, [
    toolCall(3, "cnc.configure_machine",
      '{"tools":[{"number":1,"shape":{"Flat":[{"diameter":10,"fluteLength":20}]}}]}'),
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
  final session = McpSession();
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
  final session = McpSession();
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
  Expect.near(sizeX(server), 80.0, 1e-4);
  final updatedSrc = call(server, "cad.read_hxon").field("source")?.asText() ?? "";
  Expect.that(updatedSrc.contains("// Keep mounting hole centered.") && updatedSrc.contains("80mm"));
  // Invalid edit rolls back cleanly without changing the open part.
  Expect.equal(refusal(server, "cad.edit_hxon_field", '{"blockId":"p1","field":"value","expression":"-5mm"}'),
    "recompute_failed");
  Expect.near(sizeX(server), 80.0, 1e-4);
  // Undo / redo step cleanly across `.part.hxon` edits.
  _ = call(server, "cad.undo");
  Expect.near(sizeX(server), 60.0, 1e-4);
  _ = call(server, "cad.redo");
  Expect.near(sizeX(server), 80.0, 1e-4);

  // 3. Topology inspection reports persistent face/edge names, cylindrical bore face, and areas/lengths.
  final topo = inspected(server, "topology", "topology");
  Expect.equal(topo.field("solidCount")?.asInteger()?.toInt() ?? 0, 1);
  Expect.that((topo.field("faceCount")?.asInteger()?.toInt() ?? 0) >= 7);
  final faces = topo.field("faces")?.asList() ?? [];
  Expect.that(faces.exists(f -> f.field("surface")?.asText() == "cylinder"));

  // 4. Manifold fast-preview parity check passes with < 1% relative volume error.
  final fast = inspected(server, "fast_preview", "fastPreview");
  Expect.that(fast.field("lowered")?.asBool() == true);
  Expect.that(fast.field("watertight")?.asBool() == true);
  Expect.that((fast.field("triangleCount")?.asInteger()?.toInt() ?? 0) > 0);
  Expect.that((fast.field("relativeVolumeError")?.asNumber() ?? 1.0) < 0.01);

  // 5. Binary STL export + headless 4-view orthographic SVG preview + `.part.hxon` save/reopen via `openPart`.
  final stlPath = '${directory.path}/plate.stl';
  _ = call(server, "cad.export", '{"format":"stl","outputPath":"$stlPath"}');
  final stlBytes = Files.read(stlPath).unwrap();
  Expect.that(stlBytes.length > 84 && ((stlBytes.length - 84) % 50) == 0);
  final svgPath = '${directory.path}/plate.svg';
  _ = call(server, "cad.export", '{"format":"svg_views","outputPath":"$svgPath","width":640,"height":480}');
  final svgText = Files.readText(svgPath).unwrap();
  Expect.that(svgText.startsWith("<svg") && svgText.contains("Isometric") && svgText.contains("</svg>"));

  // Full HLR/section/BOM 2D engineering drawing export via generic `cad.export_drawing` (.svg and .dxf).
  final drwSvgPath = '${directory.path}/plate-drawing.svg';
  final drwDxfPath = '${directory.path}/plate-drawing.dxf';
  final drwSvgRes = call(server, "cad.export_drawing",
    '{"path":"$drwSvgPath","format":"A3","includeSection":true}');
  Expect.equal(drwSvgRes.field("viewCount")?.asInteger()?.toInt() ?? 0, 6);
  Expect.equal(drwSvgRes.field("sourceKind")?.asText() ?? "", "part");
  Expect.that(Files.readText(drwSvgPath).unwrap().contains("PARTS LIST"));
  _ = call(server, "cad.export_drawing", '{"path":"$drwDxfPath","format":"A3","includeSection":true}');
  final drwDxfText = Files.readText(drwDxfPath).unwrap();
  Expect.that(drwDxfText.contains("AC1009") && drwDxfText.contains("DASHED") && drwDxfText.contains("PARTS LIST"));

  // File-first `.part.hxon` workflow: stateless `cad.validate_hxon` + path-based `cad.open_hxon` directly off disk!
  final validPath = '${directory.path}/disk-plate.part.hxon';
  final invalidPath = '${directory.path}/broken.part.hxon';
  final diskSource = 'part "Disk Plate" #dp1 {\n'
    + '  length_unit = "mm"\n'
    + '  block "Body" #b1 { x = 95mm y = 45mm z = 14mm }\n'
    + '  hole "Bore" #h1 { target = #b1 style = "plain" mode = "through-all" x = 0mm y = 0mm diameter = 14mm }\n'
    + '}\n';
  Files.writeText(validPath, diskSource).unwrap();
  Files.writeText(invalidPath, 'part "Broken" #brk {\n  block "B" #b1 { x = -5mm y = 10mm z = 10mm }\n}\n').unwrap();

  final valOk = call(server, "cad.validate_hxon", '{"path":"$validPath"}');
  Expect.that(valOk.field("valid")?.asBool() == true);
  Expect.equal(valOk.field("summary")?.field("partLabel")?.asText() ?? "", "Disk Plate");
  final valBad = call(server, "cad.validate_hxon", '{"path":"$invalidPath"}');
  Expect.that(valBad.field("valid")?.asBool() == false && (valBad.field("error")?.asText() ?? "") != "");
  // Stateless validation must not have altered the currently open 80mm part.
  Expect.near(sizeX(server), 80.0, 1e-4);

  // Path-based `cad.open_hxon` loads edited file directly off disk.
  final fromDisk = call(server, "cad.open_hxon", '{"path":"$validPath"}');
  Expect.equal(fromDisk.field("partLabel")?.asText() ?? "", "Disk Plate");
  Expect.near(sizeX(server), 95.0, 1e-4);
  // Restore original 80mm part for subsequent assertions.
  _ = call(server, "cad.open_hxon", '{"source":${Json.print(Text(plateSource))}}');
  _ = call(server, "cad.edit_hxon_field", '{"blockId":"p1","field":"value","expression":"80mm"}');

  // Domain filtering: `session.protocol(["cad"])` exposes only `cad.*` commands, cutting tool bloat.
  final cadOnlyServer = session.protocol(["cad"]);
  final cadOnlyReply = cadOnlyServer.handle('{"jsonrpc":"2.0","id":77,"method":"tools/list","params":{}}') ?? "";
  final cadOnlyTools = Json.parse(cadOnlyReply).unwrap().field("result")?.field("tools")?.asList() ?? [];
  // One CAD service and the drawing commands.
  final names = [for (tool in cadOnlyTools) tool.field("name")?.asText() ?? ""];
  names.sort((a, b) -> a < b ? -1 : 1);
  Expect.equal(names.join(" "), "cad.edit_face cad.edit_hxon_field cad.export cad.export_drawing "
    + "cad.inspect cad.open_hxon cad.read_hxon cad.redo "
    + "cad.save_document cad.set_material cad.undo cad.validate_drawing cad.validate_hxon");
  for (tool in cadOnlyTools) {
    final name = tool.field("name")?.asText() ?? "";
    Expect.that(name.startsWith("cad."));
  }
  Expect.that(!cadOnlyTools.exists(t -> (t.field("name")?.asText() ?? "") == "cad.add_hxon_hole"));
  Expect.that(cadOnlyTools.exists(t -> (t.field("name")?.asText() ?? "") == "cad.validate_hxon"));
  Expect.that(cadOnlyTools.exists(t -> (t.field("name")?.asText() ?? "") == "cad.export_drawing"));

  final hxonPath = '${directory.path}/plate.part.hxon';
  _ = call(server, "cad.save_document", '{"path":"$hxonPath"}');
  final reopenedPart = openPart(hxonPath).unwrap();
  final reopenedSession = McpSession(null, null, null, null, reopenedPart);
  defer reopenedSession.dispose();
  Expect.near(sizeX(reopenedSession.protocol()),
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
  Expect.that(sheetInfo.field("extensions")?.at(0)?.asText() == "cadkit.sheetmetal");
  final flatInfo = call(server, "cad.inspect", '{"include":["sheet_flat"]}').field("sheetFlat");
  Expect.that(flatInfo?.field("isSheetMetal")?.asBool() == true);
  Expect.equal(flatInfo?.field("materialId")?.asText() ?? "", "steel.mild");
  final dxfPath = '${directory.path}/bracket.dxf';
  final flatSvgPath = '${directory.path}/bracket.svg';
  _ = call(server, "cad.export", '{"format":"flat_dxf","outputPath":"$dxfPath"}');
  _ = call(server, "cad.export", '{"format":"flat_svg","outputPath":"$flatSvgPath"}');
  Expect.that(Files.readText(dxfPath).unwrap().contains("SECTION"));
  Expect.that(Files.readText(flatSvgPath).unwrap().contains("<svg"));
  Expect.equal(refusal(server, "cad.export", '{"format":"flat_svg","body":"Wall","outputPath":"$flatSvgPath"}'),
    "invalid_input");

  // The same without opening the part: a session with nothing open reads it from `source` or `path`.
  final sheetPath = '${directory.path}/bracket.part.hxon';
  Files.writeText(sheetPath, sheetSource).unwrap();
  final statelessSession = McpSession();
  defer statelessSession.dispose();
  final stateless = statelessSession.protocol(["cad"]);
  for (input in ['"source":${Json.print(Text(sheetSource))}', '"path":${Json.print(Text(sheetPath))}']) {
    final inspected = call(stateless, "cad.inspect", '{$input,"include":["sheet_flat"]}').field("sheetFlat");
    Expect.that(inspected?.field("isSheetMetal")?.asBool() == true);
    for (format in ["flat_dxf", "flat_svg"]) {
      final written = call(stateless, "cad.export",
        '{$input,"format":"$format","overwrite":true,"outputPath":"$flatSvgPath"}');
      Expect.equal(written.field("format")?.asText() ?? "", format);
      Expect.that(Files.readText(flatSvgPath).unwrap().contains(format == "flat_svg" ? "<svg" : "SECTION"));
    }
  }
  final solid = call(stateless, "cad.inspect", '{"source":${Json.print(Text(plateSource))},"include":["sheet_flat"]}');
  Expect.that(solid.field("sheetFlat")?.field("isSheetMetal")?.asBool() == false);
}

@:test function servingEndsWhenProgressCannotBeWritten():Void {
  final session = McpSession();
  defer session.dispose();
  _ = served(session, [toolCall(1, "simulation.create", "{}")]);
  final output = TextOutput(1);
  Expect.that(!serve(session.protocol(), TextInput([
    toolCall(2, "simulation.step", '{"ticks":50}', ',"_meta":{"progressToken":1}'),
    toolCall(3, "simulation.step", '{"ticks":50}')
  ].join("\n")), output).isOk());
  // The step under way ran to its end; the next message was not read.
  Expect.equal(session.simulation.inspect().unwrap().ticks, 50);
}

function repoFile(relative:String):String {
  for (prefix in ["", "../", "../../", "../../../"]) {
    final candidate = prefix + relative;
    if (Files.metadata(candidate).isOk()) return candidate;
  }
  throw Exception('Cannot locate repo fixture "$relative" from ${Files.workingDirectory()}');
}

function jsonText(text:String):String return Json.print(Text(text));

@:test function aecCheckHouseEvaluatesSingleAndTwoStoreyBuildings():Void {
  final session = McpSession();
  defer session.dispose();
  final server = session.protocol();

  // Refuses cleanly when neither path nor source is given.
  Expect.equal(refusal(server, "aec.check_house", "{}"), "missing_input");

  // 1. Canonical T2 house (`housing-t2.hxon`): 0 clashes, 0 steel errors, 0 PT failures.
  final t2Path = repoFile("aec/framing/examples/housing-t2.hxon");
  final t2 = call(server, "aec.check_house", '{"path":${jsonText(t2Path)}}');
  Expect.that(t2.field("ok")?.asBool() == true);
  Expect.equal(t2.field("problems")?.asList()?.length ?? -1, 0);
  Expect.equal(t2.field("building")?.field("storeys")?.asInteger()?.toInt() ?? 0, 1);
  Expect.that((t2.field("building")?.field("spaces")?.asInteger()?.toInt() ?? 0) > 0);
  Expect.that((t2.field("building")?.field("total_floor_area_m2")?.asNumber() ?? 0.0) > 50.0);
  Expect.that((t2.field("building")?.field("walls")?.asInteger()?.toInt() ?? 0) > 0);
  Expect.that((t2.field("building")?.field("openings")?.asInteger()?.toInt() ?? 0) > 0);
  Expect.that((t2.field("building")?.field("roofs")?.asInteger()?.toInt() ?? 0) >= 1);
  Expect.that((t2.field("framing")?.field("member_count")?.asInteger()?.toInt() ?? 0) > 0);
  Expect.that((t2.field("framing")?.field("total_steel_kg")?.asNumber() ?? 0.0) > 0.0);
  Expect.that((t2.field("framing")?.field("hosts")?.field("total")?.asInteger()?.toInt() ?? 0) > 0);
  Expect.equal(t2.field("clashes")?.field("count")?.asInteger()?.toInt() ?? -1, 0);
  Expect.equal(t2.field("steel_audit")?.field("errors")?.asInteger()?.toInt() ?? -1, 0);
  Expect.equal(t2.field("codes_pt")?.field("failed")?.asInteger()?.toInt() ?? -1, 0);
  Expect.that((t2.field("codes_pt")?.field("total")?.asInteger()?.toInt() ?? 0) > 0);

  // 2. Two-storey hip house (`housing-two-storey-hip.hxon`): 2 storeys, 12 spaces, 0 clashes, 0 PT failures.
  final hipPath = repoFile("aec/framing/examples/housing-two-storey-hip.hxon");
  final hip = call(server, "aec.check_house", '{"path":${jsonText(hipPath)}}');
  Expect.that(hip.field("ok")?.asBool() == true);
  Expect.equal(hip.field("building")?.field("storeys")?.asInteger()?.toInt() ?? 0, 2);
  Expect.equal(hip.field("building")?.field("spaces")?.asInteger()?.toInt() ?? 0, 12);
  Expect.equal(hip.field("clashes")?.field("count")?.asInteger()?.toInt() ?? -1, 0);
  Expect.equal(hip.field("steel_audit")?.field("errors")?.asInteger()?.toInt() ?? -1, 0);
  Expect.equal(hip.field("codes_pt")?.field("failed")?.asInteger()?.toInt() ?? -1, 0);
  Expect.that((hip.field("framing")?.field("member_count")?.asInteger()?.toInt() ?? 0) > 0);
  Expect.that((hip.field("framing")?.field("total_steel_kg")?.asNumber() ?? 0.0) > 0.0);

  // 3. Inline `source` + `source_path` produces the same verified building summary.
  final hipSource = Files.readText(hipPath).unwrap();
  final hipInline = call(server, "aec.check_house",
    '{"source":${jsonText(hipSource)},"source_path":${jsonText(hipPath)}}');
  Expect.that(hipInline.field("ok")?.asBool() == true);
  Expect.equal(hipInline.field("building")?.field("storeys")?.asInteger()?.toInt() ?? 0, 2);
  Expect.equal(hipInline.field("building")?.field("spaces")?.asInteger()?.toInt() ?? 0, 12);
}

@:test function aecBudgetComputesResidentialWarehouseAndCatalogBudgets():Void {
  final session = McpSession();
  defer session.dispose();
  final server = session.protocol();

  // 1. Residential T2 house (`housing-t2.hxon`): reconciled, positive totals, residential team & hired totals.
  final t2Path = repoFile("aec/framing/examples/housing-t2.hxon");
  final t2 = call(server, "aec.budget", '{"path":${jsonText(t2Path)}}');
  Expect.that(t2.field("is_residential")?.asBool() == true);
  Expect.that(t2.field("reconciled")?.asBool() == true);
  Expect.equal(t2.field("unresolved_count")?.asInteger()?.toInt() ?? -1, 0);
  Expect.that((t2.field("accounted_count")?.asInteger()?.toInt() ?? 0) > 0);
  final t2Ex = t2.field("grand_total_ex_vat")?.asNumber() ?? 0.0;
  final t2Inc = t2.field("grand_total_inc_vat")?.asNumber() ?? 0.0;
  final t2Team = t2.field("team_total_inc_vat")?.asNumber() ?? 0.0;
  final t2Hired = t2.field("hired_total_inc_vat")?.asNumber() ?? 0.0;
  Expect.that(t2Ex > 0.0 && t2Inc > t2Ex);
  Expect.that(t2Team > 0.0 && t2Hired >= t2Team);
  Expect.that((t2.field("chapters")?.asList()?.length ?? 0) >= 3);

  // 2. Industrial warehouse (`warehouse-500.hxon`): reconciled, non-residential, positive totals.
  final whPath = repoFile("aec/building/examples/warehouse-500.hxon");
  final wh = call(server, "aec.budget", '{"path":${jsonText(whPath)}}');
  Expect.that(wh.field("is_residential")?.asBool() == false);
  Expect.that(wh.field("reconciled")?.asBool() == true);
  Expect.equal(wh.field("unresolved_count")?.asInteger()?.toInt() ?? -1, 0);
  Expect.that((wh.field("accounted_count")?.asInteger()?.toInt() ?? 0) > 0);
  final whEx = wh.field("grand_total_ex_vat")?.asNumber() ?? 0.0;
  final whInc = wh.field("grand_total_inc_vat")?.asNumber() ?? 0.0;
  Expect.that(whEx > 0.0 && whInc > whEx);
  Expect.that((wh.field("chapters")?.asList()?.length ?? 0) >= 3);

  // 3. Optional `catalog_path` integrates `SupplyCatalog` & `SupplyPlan`.
  final catalogPath = repoFile("core/supply/examples/supplies.hxon");
  final withCatalog = call(server, "aec.budget",
    '{"path":${jsonText(t2Path)},"catalog_path":${jsonText(catalogPath)}}');
  Expect.that(withCatalog.field("catalog_applied")?.asBool() == true);
  Expect.that(withCatalog.field("reconciled")?.asBool() == true);
  Expect.that((withCatalog.field("grand_total_inc_vat")?.asNumber() ?? 0.0) > 0.0);
  Expect.that((withCatalog.field("supply_plan")?.field("parts")?.asInteger()?.toInt() ?? 0) > 0);
}

@:test function aecExportSheetsWritesPdfSvgAndDxfDeliverySets():Void {
  final directory = TempDir.create().unwrap();
  defer directory.dispose();
  final session = McpSession();
  defer session.dispose();
  final server = session.protocol();

  final hipPath = repoFile("aec/framing/examples/housing-two-storey-hip.hxon");

  // 1. Multi-page PDF export to `output_path`.
  final pdfPath = '${directory.path}/hip-drawings.pdf';
  final pdfRes = call(server, "aec.export_sheets",
    '{"path":${jsonText(hipPath)},"output_path":${jsonText(pdfPath)},"format":"pdf"}');
  Expect.equal(pdfRes.field("format")?.asText() ?? "", "pdf");
  final sheetCount = pdfRes.field("sheet_count")?.asInteger()?.toInt() ?? 0;
  Expect.that(sheetCount >= 4);
  Expect.equal(pdfRes.field("files")?.asList()?.length ?? 0, 1);
  final pdfBytes = Files.read(pdfPath).unwrap();
  Expect.that(pdfBytes.length > 1024 && pdfBytes.getString(0, 7) == "%PDF-1.");

  // 2. Full delivery set SVG export to `output_dir`.
  final svgDir = '${directory.path}/svg';
  final svgRes = call(server, "aec.export_sheets",
    '{"path":${jsonText(hipPath)},"output_dir":${jsonText(svgDir)},"format":"svg"}');
  Expect.equal(svgRes.field("format")?.asText() ?? "", "svg");
  Expect.equal(svgRes.field("sheet_count")?.asInteger()?.toInt() ?? 0, sheetCount);
  final svgFiles = svgRes.field("files")?.asList() ?? [];
  Expect.equal(svgFiles.length, sheetCount);
  for (entry in svgFiles) {
    final text = Files.readText(entry.asText() ?? "").unwrap();
    Expect.that(text.startsWith("<svg") && text.contains("</svg>"));
  }

  // 3. Full delivery set DXF R12 export to `output_dir`, plus single `sheet_id` -> `output_path`.
  final dxfDir = '${directory.path}/dxf';
  final dxfRes = call(server, "aec.export_sheets",
    '{"path":${jsonText(hipPath)},"output_dir":${jsonText(dxfDir)},"format":"dxf"}');
  Expect.equal(dxfRes.field("format")?.asText() ?? "", "dxf");
  Expect.equal(dxfRes.field("sheet_count")?.asInteger()?.toInt() ?? 0, sheetCount);
  final dxfFiles = dxfRes.field("files")?.asList() ?? [];
  Expect.equal(dxfFiles.length, sheetCount);
  for (entry in dxfFiles) {
    final text = Files.readText(entry.asText() ?? "").unwrap();
    Expect.that(text.contains("AC1009") && text.contains("ENTITIES") && text.contains("EOF"));
  }

  final firstSheetId = dxfRes.field("sheet_ids")?.at(0)?.asText() ?? "";
  Expect.that(firstSheetId != "");
  final singleDxfPath = '${directory.path}/single.dxf';
  final singleRes = call(server, "aec.export_sheets",
    '{"path":${jsonText(hipPath)},"output_path":${jsonText(singleDxfPath)},"format":"dxf","sheet_id":${jsonText(firstSheetId)}}');
  Expect.equal(singleRes.field("sheet_count")?.asInteger()?.toInt() ?? 0, 1);
  final singleText = Files.readText(singleDxfPath).unwrap();
  Expect.that(singleText.contains("ENTITIES") && singleText.contains("EOF"));

  // Multi-sheet DXF to a single `output_path` without `sheet_id` refuses cleanly.
  Expect.equal(refusal(server, "aec.export_sheets",
    '{"path":${jsonText(hipPath)},"output_path":${jsonText('${directory.path}/bad.dxf')},"format":"dxf"}'),
    "multiple_sheets");
}

@:test function aecSiteCheckVerifiesMultiBuildingEstatePlot():Void {
  final session = McpSession();
  defer session.dispose();
  final server = session.protocol();

  final sitePath = repoFile("aec/building/examples/plot-two-houses-warehouse.hxon");
  final res = call(server, "aec.site_check", '{"path":${jsonText(sitePath)}}');
  Expect.that(res.field("ok")?.asBool() == true);
  Expect.equal(res.field("problems")?.asList()?.length ?? -1, 0);

  final buildings = res.field("buildings")?.asList() ?? [];
  Expect.equal(buildings.length, 3);
  final ids = [for (b in buildings) b.field("id")?.asText() ?? ""];
  Expect.that(ids.contains("house-1") && ids.contains("house-2") && ids.contains("warehouse-1"));
  for (b in buildings) {
    Expect.that((b.field("label")?.asText() ?? "") != "");
    Expect.that(b.field("x")?.asNumber() != null);
    Expect.that(b.field("y")?.asNumber() != null);
    Expect.that(b.field("z")?.asNumber() != null);
    Expect.that(b.field("yaw")?.asNumber() != null);
  }

  final coverage = res.field("coverage_ratio")?.asNumber() ?? 0.0;
  Expect.that(coverage > 0.0 && coverage < 1.0);
  Expect.that((res.field("budget_inc_vat")?.asNumber() ?? 0.0) > 0.0);
  Expect.that(res.field("earthworks")?.field("present")?.asBool() == true);
  Expect.that((res.field("earthworks")?.field("total_excavation_m3")?.asNumber() ?? 0.0) > 0.0);

  // Inline `source` + `source_path` resolves relative building references cleanly.
  final siteSource = Files.readText(sitePath).unwrap();
  final inlineRes = call(server, "aec.site_check",
    '{"source":${jsonText(siteSource)},"source_path":${jsonText(sitePath)}}');
  Expect.that(inlineRes.field("ok")?.asBool() == true);
  Expect.equal(inlineRes.field("buildings")?.asList()?.length ?? 0, 3);
}

/** A kitchen with an electrical board trapped behind its pantry tower. */
function kitchenConflictSource():String
  return 'Building "Kitchen MEP Conflict" #km1 {\n'
    + '  exterior = #ext\n'
    + '  partition = #part\n'
    + '  assembly "Exterior" #ext {\n'
    + '    layer "Core" #ext_core { thickness = 140mm }\n'
    + '  }\n'
    + '  assembly "Partition" #part {\n'
    + '    layer "Core" #part_core { thickness = 100mm }\n'
    + '  }\n'
    + '  level "Ground" #l0 {\n'
    + '    elevation = 0mm\n'
    + '    height = 2800mm\n'
    + '    space "Kitchen" #kit {\n'
    + '      use = "kitchen"\n'
    + '      width = 3600mm\n'
    + '      depth = 3000mm\n'
    + '      defaults furniture { width = 600mm depth = 600mm }\n'
    + '      furniture "Pantry Tower" #k_pantry { face = "north" along = 0mm role = "pantry" }\n'
    + '      furniture "Drawer Base" #k_drawers { after = #k_pantry role = "storage" }\n'
    + '      furniture "Sink Base" #k_sink { after = #k_drawers role = "sink" }\n'
    + '      serviceBox "Trapped Board" #sb_clash {\n'
    + '        face = "north"\n'
    + '        along = 100mm\n'
    + '        z = 1200mm\n'
    + '        width = 360mm\n'
    + '        depth = 100mm\n'
    + '        height = 500mm\n'
    + '        spaces = 24\n'
    + '      }\n'
    + '      servicePoint "DB" #db {\n'
    + '        device = "board"\n'
    + '        face = "north"\n'
    + '        along = 280mm\n'
    + '        offset = -50mm\n'
    + '        height = 1450mm\n'
    + '      }\n'
    + '      servicePoint "Kitchen Socket" #s1 {\n'
    + '        device = "socket"\n'
    + '        circuit = "01"\n'
    + '        face = "east"\n'
    + '        along = 1000mm\n'
    + '        height = 450mm\n'
    + '      }\n'
    + '    }\n'
    + '  }\n'
    + '  circuit "Kitchen sockets" #cir1 { code = "01" type = "sockets" group = "A" }\n'
    + '  serviceRun "Kitchen power" #sr1 {\n'
    + '    system = "electrical"\n'
    + '    diameter = 20mm\n'
    + '    path = [#db, #s1]\n'
    + '  }\n'
    + '}\n';

function verifyCheckStatus(result:JsonValue, name:String):String {
  for (check in (result.field("checks")?.asList() ?? [])) {
    if (check.field("name")?.asText() == name) return check.field("status")?.asText() ?? "";
  }
  return "";
}

@:test function aecVerifyGatesBuildingsAndSitesEndToEnd():Void {
  final session = McpSession();
  defer session.dispose();
  final server = session.protocol(["aec"]);
  Expect.equal(refusal(server, "aec.verify", "{}"), "missing_input");

  // 1. A building by path, with the same measures as `aec.check_house`.
  final t2Path = repoFile("aec/framing/examples/housing-t2.hxon");
  final t2 = call(server, "aec.verify", '{"path":${jsonText(t2Path)}}');
  Expect.that(t2.field("passed")?.asBool() == true);
  Expect.equal(t2.field("kind")?.asText() ?? "", "building");
  final names = [for (check in (t2.field("checks")?.asList() ?? [])) check.field("name")?.asText() ?? ""];
  Expect.equal(names.join(" "), "architecture codes_pt framing millwork_mep budget");
  final house = call(server, "aec.check_house", '{"path":${jsonText(t2Path)}}');
  final metrics = t2.field("metrics");
  Expect.near(metrics?.field("steel_kg")?.asNumber() ?? 0.0,
    house.field("framing")?.field("total_steel_kg")?.asNumber() ?? -1.0, 1e-3);
  Expect.equal(metrics?.field("rules_passed")?.asInteger()?.toInt() ?? -1,
    house.field("codes_pt")?.field("passed")?.asInteger()?.toInt() ?? -2);

  // 2. A site by inline source, priced as `aec.site_check` does.
  final sitePath = repoFile("aec/building/examples/plot-two-houses-warehouse.hxon");
  final siteSource = Files.readText(sitePath).unwrap();
  final siteArgs = '{"source":${jsonText(siteSource)},"source_path":${jsonText(sitePath)}}';
  final site = call(server, "aec.verify", siteArgs);
  Expect.that(site.field("passed")?.asBool() == true);
  Expect.equal(site.field("kind")?.asText() ?? "", "site");
  Expect.equal(site.field("target_id")?.asText() ?? "", "estate-1");
  Expect.equal(site.field("metrics")?.field("building_count")?.asInteger()?.toInt() ?? -1, 3);
  final siteCheck = call(server, "aec.site_check", siteArgs);
  Expect.near(site.field("metrics")?.field("estimated_cost_eur")?.asNumber() ?? 0.0,
    siteCheck.field("budget_inc_vat")?.asNumber() ?? -1.0, 0.01);

  // 3. Two houses in one place fail the site's own check only.
  Expect.that(siteSource.contains("x = 22m"));
  final crowded = call(server, "aec.verify",
    '{"source":${jsonText(siteSource.replace("x = 22m", "x = 8m"))},"source_path":${jsonText(sitePath)}}');
  Expect.that(crowded.field("passed")?.asBool() == false);
  Expect.equal(verifyCheckStatus(crowded, "site_urbanism"), "fail");
  Expect.that(verifyCheckStatus(crowded, "buildings") != "fail");

  // 4. A failed check is an answer, and agrees with `aec.check_house` on what is wrong.
  final kitchenArgs = '{"source":${jsonText(kitchenConflictSource())}}';
  final kitchen = call(server, "aec.verify", kitchenArgs);
  Expect.that(kitchen.field("passed")?.asBool() == false);
  Expect.equal(verifyCheckStatus(kitchen, "millwork_mep"), "fail");
  Expect.that((kitchen.field("metrics")?.field("millwork_mep_issues")?.asInteger()?.toInt() ?? 0) > 0);
  var errors = 0;
  var trapped = false;
  for (check in (kitchen.field("checks")?.asList() ?? [])) {
    for (issue in (check.field("issues")?.asList() ?? [])) {
      final text = issue.asText() ?? "";
      if (text.startsWith("error: ")) errors++;
      if (check.field("name")?.asText() == "millwork_mep" && text.contains("sb_clash")) trapped = true;
    }
  }
  Expect.that(trapped);
  Expect.equal(errors, call(server, "aec.check_house", kitchenArgs).field("problems")?.asList()?.length ?? -1);

  // 5. A document that does not load, and a limit that is not one, are refused.
  Expect.equal(refusal(server, "aec.verify",
    '{"source":${jsonText('Building "Broken" #b1 { nonsense = 3 }')}}'), "load_failed");
  Expect.equal(refusal(server, "aec.verify", '{"path":${jsonText(t2Path)},"max_cost":-1}'), "invalid_budget");
}

@:test function aecExportPackageAndCliSitePackageParityWorkEndToEnd():Void {
  final directory = TempDir.create().unwrap();
  defer directory.dispose();
  final session = McpSession();
  defer session.dispose();
  final server = session.protocol();

  final t2Path = repoFile("aec/framing/examples/housing-t2.hxon");
  final catalogPath = repoFile("core/supply/examples/supplies.hxon");
  final sitePath = repoFile("aec/building/examples/plot-two-houses-warehouse.hxon");

  // 1. `aec.export_package` over MCP JSON-RPC writes full package (PDF, SVG, DXF, BOQ, cut lists, manual, compliance).
  final mcpPkgDir = '${directory.path}/mcp-pkg';
  final pkgRes = call(server, "aec.export_package",
    '{"path":${jsonText(t2Path)},"output_dir":${jsonText(mcpPkgDir)},"catalog_path":${jsonText(catalogPath)}}');
  Expect.that(pkgRes.field("ok")?.asBool() == true);
  Expect.equal(pkgRes.field("problems")?.asList()?.length ?? -1, 0);
  final sheetCount = pkgRes.field("sheet_count")?.asInteger()?.toInt() ?? 0;
  Expect.that(sheetCount >= 7);
  Expect.that((pkgRes.field("total_cost_inc_vat")?.asNumber() ?? 0.0) > 0.0);
  Expect.that((pkgRes.field("team_total_inc_vat")?.asNumber() ?? 0.0) > 0.0);
  Expect.that((pkgRes.field("summary")?.asText() ?? "").contains("sheets"));
  final written = [for (f in pkgRes.field("files")?.asList() ?? []) f.asText() ?? ""];
  Expect.that(written.length > sheetCount * 2 + 10);
  Expect.that(Files.read('$mcpPkgDir/drawings.pdf').unwrap().getString(0, 7) == "%PDF-1.");
  Expect.that(Files.readText('$mcpPkgDir/assembly-manual.html').unwrap().contains("<html"));
  Expect.that(Files.readText('$mcpPkgDir/budget.md').unwrap().contains("0 unresolved"));
  Expect.that(Files.readText('$mcpPkgDir/costs.csv').unwrap() != "");
  Expect.that(Files.readText('$mcpPkgDir/cut-list.csv').unwrap() != "");
  Expect.that(Files.readText('$mcpPkgDir/rules-pt.csv').unwrap() != "");
  Expect.that(Files.readText('$mcpPkgDir/index.md').unwrap().contains("drawings.pdf"));
  final pdfWritten = written.filter(p -> p.endsWith(".pdf"));
  final svgWritten = written.filter(p -> p.endsWith(".svg"));
  final sheetDxfWritten = written.filter(p -> p.contains("/sheets/") && p.endsWith(".dxf"));
  final millworkDxfWritten = written.filter(p -> p.contains("/millwork/") && p.endsWith(".dxf"));
  final ifcWritten = written.filter(p -> p.endsWith(".ifc"));
  Expect.equal(pdfWritten.length, sheetCount + 1);
  Expect.equal(svgWritten.length, sheetCount);
  Expect.equal(sheetDxfWritten.length, sheetCount);
  Expect.that(millworkDxfWritten.length >= 1);
  Expect.equal(ifcWritten.length, 1);
  Expect.that(Files.readText(svgWritten[0]).unwrap().startsWith("<svg"));
  Expect.that(Files.readText(sheetDxfWritten[0]).unwrap().contains("AC1009"));
  Expect.that(Files.readText(millworkDxfWritten[0]).unwrap().contains("AC1009"));
  final pkgIfcText = Files.readText('$mcpPkgDir/model.ifc').unwrap();
  Expect.that(pkgIfcText.contains("ISO-10303-21;") && pkgIfcText.contains("FILE_SCHEMA(('IFC4'))")
    && pkgIfcText.contains("IFCBUILDINGSTOREY") && pkgIfcText.contains("IFCWALL") && pkgIfcText.contains("IFCROOF"));

  // Selective `formats` subset (`["svg"]`) omits PDF, DXF, and IFC cleanly while keeping registers.
  final svgOnlyDir = '${directory.path}/svg-only-pkg';
  final svgOnlyRes = call(server, "aec.export_package",
    '{"path":${jsonText(t2Path)},"output_dir":${jsonText(svgOnlyDir)},"formats":["svg"]}');
  final svgOnlyWritten = [for (f in svgOnlyRes.field("files")?.asList() ?? []) f.asText() ?? ""];
  Expect.that(!svgOnlyWritten.exists(p -> p.endsWith(".pdf")));
  Expect.that(!svgOnlyWritten.exists(p -> p.endsWith(".dxf")));
  Expect.that(!svgOnlyWritten.exists(p -> p.endsWith(".ifc")));
  Expect.equal(svgOnlyWritten.count(p -> p.endsWith(".svg")), sheetCount);

  // Selective `formats` subset (`["ifc"]`) writes model.ifc without drawing sheets.
  final ifcOnlyDir = '${directory.path}/ifc-only-pkg';
  final ifcOnlyRes = call(server, "aec.export_package",
    '{"path":${jsonText(t2Path)},"output_dir":${jsonText(ifcOnlyDir)},"formats":["ifc"]}');
  final ifcOnlyWritten = [for (f in ifcOnlyRes.field("files")?.asList() ?? []) f.asText() ?? ""];
  Expect.that(!ifcOnlyWritten.exists(p -> p.endsWith(".pdf")));
  Expect.that(!ifcOnlyWritten.exists(p -> p.endsWith(".svg")));
  Expect.that(!ifcOnlyWritten.exists(p -> p.endsWith(".dxf")));
  Expect.equal(ifcOnlyWritten.count(p -> p.endsWith(".ifc")), 1);

  // Invalid format refuses cleanly.
  Expect.equal(refusal(server, "aec.export_package",
    '{"path":${jsonText(t2Path)},"output_dir":${jsonText('${directory.path}/bad-pkg')},"formats":["bmp"]}'),
    "invalid_format");

  // 2. `MateriaCli` detects multi-building Site files (both `Site` root block in `.hxon` and `.site.hxon`).
  final checkSite = Json.parse(MateriaCli.execute(["check", sitePath]).unwrap()).unwrap();
  Expect.equal(checkSite.field("kind")?.asText() ?? "", "site");
  Expect.that(checkSite.field("valid")?.asBool() == true);
  Expect.equal(checkSite.field("building_count")?.asInteger()?.toInt() ?? 0, 3);
  Expect.that((checkSite.field("plot_area_m2")?.asNumber() ?? 0.0) > 1000.0);
  Expect.that((checkSite.field("budget_inc_vat")?.asNumber() ?? 0.0) > 0.0);

  final checkSiteHuman = MateriaCli.execute(["check", sitePath, "--human"]).unwrap();
  Expect.that(checkSiteHuman.contains("PASS") && checkSiteHuman.contains("3 building(s)"));

  final inspSite = Json.parse(MateriaCli.execute(["inspect", sitePath]).unwrap()).unwrap();
  Expect.equal(inspSite.field("kind")?.asText() ?? "", "site");
  Expect.equal(inspSite.field("buildings")?.asList()?.length ?? 0, 3);
  Expect.that((inspSite.field("coverage_ratio")?.asNumber() ?? 0.0) > 0.0);
  Expect.that((inspSite.field("budget_inc_vat")?.asNumber() ?? 0.0) > 0.0);
  Expect.that(inspSite.field("earthworks")?.field("present")?.asBool() == true);

  // `.site.hxon` extension is also dispatched to siteCheck cleanly.
  final dotSitePath = '${directory.path}/estate.site.hxon';
  final t1Abs = materia.project.HxonInput.absolutePath(repoFile("aec/framing/examples/housing-t1.hxon"));
  final t2Abs = materia.project.HxonInput.absolutePath(repoFile("aec/framing/examples/housing-t2.hxon"));
  final whAbs = materia.project.HxonInput.absolutePath(repoFile("aec/building/examples/warehouse-500.hxon"));
  final rawSite = Files.readText(sitePath).unwrap()
    .replace("../../framing/examples/housing-t1.hxon", t1Abs)
    .replace("../../framing/examples/housing-t2.hxon", t2Abs)
    .replace("warehouse-500.hxon", whAbs);
  Files.writeText(dotSitePath, rawSite).unwrap();
  final dotSiteCheck = Json.parse(MateriaCli.execute(["check", dotSitePath]).unwrap()).unwrap();
  Expect.equal(dotSiteCheck.field("kind")?.asText() ?? "", "site");
  Expect.that(dotSiteCheck.field("valid")?.asBool() == true);
  Expect.equal(dotSiteCheck.field("building_count")?.asInteger()?.toInt() ?? 0, 3);

  // 3. `MateriaCli` `export <house.hxon> --package <output-dir>` dispatches to `aec.export_package`.
  final cliPkgDir = '${directory.path}/cli-pkg';
  final cliPkgRes = Json.parse(MateriaCli.execute(["export", t2Path, "--package", cliPkgDir]).unwrap()).unwrap();
  Expect.that(cliPkgRes.field("ok")?.asBool() == true);
  Expect.equal(cliPkgRes.field("sheet_count")?.asInteger()?.toInt() ?? 0, sheetCount);
  Expect.that(Files.read('$cliPkgDir/drawings.pdf').unwrap().getString(0, 7) == "%PDF-1.");
  Expect.that(Files.readText('$cliPkgDir/model.ifc').unwrap().contains("FILE_SCHEMA(('IFC4'))"));
  Expect.that(Files.readText('$cliPkgDir/assembly-manual.html').unwrap().contains("<html"));
  Expect.that(Files.readText('$cliPkgDir/rules-pt.csv').unwrap() != "");
  Expect.that(Files.readText('$cliPkgDir/budget.md').unwrap().contains("0 unresolved"));

  // 4. `aec.export_ifc` RPC (inline & file output) and `MateriaCli export --format ifc`.
  final hipPath = repoFile("aec/framing/examples/housing-two-storey-hip.hxon");
  Expect.equal(refusal(server, "aec.export_ifc", "{}"), "missing_input");

  final inlineIfcRes = call(server, "aec.export_ifc", '{"path":${jsonText(hipPath)}}');
  Expect.that(inlineIfcRes.field("output_path") == null || inlineIfcRes.field("output_path")?.asText() == null);
  Expect.equal(inlineIfcRes.field("storey_count")?.asInteger()?.toInt() ?? 0, 2);
  Expect.that((inlineIfcRes.field("wall_count")?.asInteger()?.toInt() ?? 0) > 0);
  Expect.that((inlineIfcRes.field("opening_count")?.asInteger()?.toInt() ?? 0) > 0);
  final inlineIfc = inlineIfcRes.field("ifc")?.asText() ?? "";
  Expect.equal(inlineIfcRes.field("byte_length")?.asInteger()?.toInt() ?? 0, inlineIfc.byteLength());
  Expect.that(inlineIfc.contains("ISO-10303-21;") && inlineIfc.contains("FILE_SCHEMA(('IFC4'))")
    && inlineIfc.contains("IFCBUILDINGSTOREY") && inlineIfc.contains("IFCWALL") && inlineIfc.contains("IFCROOF"));

  final rpcIfcPath = '${directory.path}/rpc-serra.ifc';
  final fileIfcRes = call(server, "aec.export_ifc",
    '{"path":${jsonText(hipPath)},"output_path":${jsonText(rpcIfcPath)}}');
  Expect.that((fileIfcRes.field("output_path")?.asText() ?? "").endsWith("rpc-serra.ifc"));
  Expect.that(fileIfcRes.field("ifc") == null || fileIfcRes.field("ifc")?.asText() == null);
  Expect.equal(Files.readText(rpcIfcPath).unwrap(), inlineIfc);

  // `MateriaCli` `export <house.hxon> --format ifc --out <out.ifc>` works end-to-end.
  final cliIfcPath = '${directory.path}/cli-t2.ifc';
  final cliIfcRes =
    Json.parse(MateriaCli.execute(["export", t2Path, "--format", "ifc", "--out", cliIfcPath]).unwrap()).unwrap();
  Expect.equal(cliIfcRes.field("format")?.asText() ?? "", "ifc");
  Expect.equal(cliIfcRes.field("storey_count")?.asInteger()?.toInt() ?? 0, 1);
  Expect.that((cliIfcRes.field("byte_length")?.asInteger()?.toInt() ?? 0) > 1000);
  final cliIfcText = Files.readText(cliIfcPath).unwrap();
  Expect.that(cliIfcText.contains("ISO-10303-21;") && cliIfcText.contains("FILE_SCHEMA(('IFC4'))")
    && cliIfcText.contains("IFCBUILDINGSTOREY") && cliIfcText.contains("IFCWALL") && cliIfcText.contains("IFCROOF"));

  // Implicit `.ifc` extension via `--out` also dispatches to IFC4 export.
  final implicitIfcPath = '${directory.path}/implicit-t2.ifc';
  final implicitIfcRes = Json.parse(MateriaCli.execute(["export", t2Path, "--out", implicitIfcPath]).unwrap()).unwrap();
  Expect.equal(implicitIfcRes.field("format")?.asText() ?? "", "ifc");
  Expect.equal(Files.readText(implicitIfcPath).unwrap(), cliIfcText);

  // 4b. `aec.inspect_ifc` RPC (inline, file, malformed) and `MateriaCli inspect/check/verify <.ifc>`.
  Expect.equal(refusal(server, "aec.inspect_ifc", "{}"), "missing_input");

  final inspectInlineRes = call(server, "aec.inspect_ifc", '{"source":${jsonText(inlineIfc)}}');
  Expect.that(inspectInlineRes.field("ok")?.asBool() == true);
  Expect.equal(inspectInlineRes.field("schema")?.asText() ?? "", "IFC4");
  Expect.equal(inspectInlineRes.field("storey_count")?.asInteger()?.toInt() ?? 0, 2);
  Expect.equal((inspectInlineRes.field("storey_names")?.asList() ?? []).length, 2);
  Expect.that((inspectInlineRes.field("entity_count")?.asInteger()?.toInt() ?? 0) > 20);
  Expect.that((inspectInlineRes.field("element_count")?.asInteger()?.toInt() ?? 0) > 10);
  Expect.equal(inspectInlineRes.field("error_count")?.asInteger()?.toInt() ?? -1, 0);
  Expect.that((inspectInlineRes.field("project_name")?.asText() ?? "") != "");
  final inlineCounts = inspectInlineRes.field("element_counts")?.asList() ?? [];
  Expect.that(inlineCounts.any(entry -> (entry.field("entity_type")?.asText() ?? "") == "IFCWALL"
    && (entry.field("count")?.asInteger()?.toInt() ?? 0) > 0));

  final inspectFileRes = call(server, "aec.inspect_ifc", '{"path":${jsonText(rpcIfcPath)}}');
  Expect.that(inspectFileRes.field("ok")?.asBool() == true);
  Expect.equal(inspectFileRes.field("entity_count")?.asInteger()?.toInt() ?? 0,
    inspectInlineRes.field("entity_count")?.asInteger()?.toInt() ?? -1);
  Expect.equal(inspectFileRes.field("element_count")?.asInteger()?.toInt() ?? 0,
    inspectInlineRes.field("element_count")?.asInteger()?.toInt() ?? -1);

  final invalidIfcText = "NOT A STEP FILE";
  final badInspectRes = call(server, "aec.inspect_ifc", '{"source":${jsonText(invalidIfcText)}}');
  Expect.that(badInspectRes.field("ok")?.asBool() == false);
  Expect.that((badInspectRes.field("error_count")?.asInteger()?.toInt() ?? 0) >= 1);
  Expect.that((badInspectRes.field("diagnostics")?.asList() ?? []).length >= 1);

  final cliInspectIfc = Json.parse(MateriaCli.execute(["inspect", cliIfcPath]).unwrap()).unwrap();
  Expect.equal(cliInspectIfc.field("kind")?.asText() ?? "", "ifc");
  Expect.that(cliInspectIfc.field("ok")?.asBool() == true);
  Expect.equal(cliInspectIfc.field("schema")?.asText() ?? "", "IFC4");
  Expect.equal(cliInspectIfc.field("storey_count")?.asInteger()?.toInt() ?? 0, 1);
  Expect.equal(cliInspectIfc.field("error_count")?.asInteger()?.toInt() ?? -1, 0);

  final cliInspectHuman = MateriaCli.execute(["inspect", cliIfcPath, "--human"]).unwrap();
  Expect.that(cliInspectHuman.contains("PASS") && cliInspectHuman.contains("IFC4"));

  final cliCheckIfc = Json.parse(MateriaCli.execute(["check", cliIfcPath]).unwrap()).unwrap();
  Expect.that(cliCheckIfc.field("ok")?.asBool() == true);

  final cliVerifyIfc = Json.parse(MateriaCli.execute(["verify", cliIfcPath]).unwrap()).unwrap();
  Expect.equal(cliVerifyIfc.field("kind")?.asText() ?? "", "ifc");
  Expect.that(cliVerifyIfc.field("ok")?.asBool() == true);
  Expect.equal(cliVerifyIfc.field("schema")?.asText() ?? "", "IFC4");
  final cliVerifyHuman = MateriaCli.execute(["verify", cliIfcPath, "--human"]).unwrap();
  Expect.that(cliVerifyHuman.contains("PASS") && cliVerifyHuman.contains("IFC4"));

  // Negative CLI test: malformed IFC fails `check` and `verify` with non-zero error result.
  final brokenIfcPath = '${directory.path}/broken.ifc';
  _ = Files.writeText(brokenIfcPath,
    "ISO-10303-21;\nHEADER;\nENDSEC;\nDATA;\n#1=IFCWALL('dup',$,'W1',$,$,$,$,$,$);\n#2=IFCWALL('dup',$,'W2',$,$,$,$,$,#999);\nENDSEC;\nEND-ISO-10303-21;\n")
    .unwrap();
  switch MateriaCli.execute(["check", brokenIfcPath]) {
    case Ok(out): Expect.that(false, 'Expected check on broken.ifc to fail, got: $out');
    case Err(out):
      final parsed = Json.parse(out).unwrap();
      Expect.that(parsed.field("ok")?.asBool() == false);
      Expect.that((parsed.field("error_count")?.asInteger()?.toInt() ?? 0) >= 1);
  }
  switch MateriaCli.execute(["verify", brokenIfcPath]) {
    case Ok(out): Expect.that(false, 'Expected verify on broken.ifc to fail, got: $out');
    case Err(out):
      final parsed = Json.parse(out).unwrap();
      Expect.that(parsed.field("ok")?.asBool() == false);
      Expect.that((parsed.field("error_count")?.asInteger()?.toInt() ?? 0) >= 1);
  }
  Expect.that(MateriaCli.execute(["verify", cliIfcPath, "--max-cost", "1000"]).isErr());
  Expect.that(MateriaCli.execute(["verify", cliIfcPath, "--param", "x=1"]).isErr());

  // 5. `aec.export_millwork` RPC and `MateriaCli export --millwork <dir>` / `--format millwork`.
  final mwRpcDir = '${directory.path}/rpc-millwork';
  final mwRpcRes = call(server, "aec.export_millwork",
    '{"path":${jsonText(t2Path)},"output_dir":${jsonText(mwRpcDir)}}');
  Expect.that(mwRpcRes.field("has_millwork")?.asBool() == true);
  Expect.that((mwRpcRes.field("unit_count")?.asInteger()?.toInt() ?? 0) >= 4);
  Expect.that((mwRpcRes.field("sheet_count")?.asInteger()?.toInt() ?? 0) >= 3);
  Expect.that(Files.readText('$mwRpcDir/cut-list.csv').unwrap().contains("panel_id,unit_id,role"));
  Expect.that(Files.readText('$mwRpcDir/hardware-bom.csv').unwrap().contains("hinge_soft_close_110"));
  Expect.that(Files.readText('$mwRpcDir/mep-audit.csv').unwrap().startsWith("severity,code,unit_id"));

  final mwCliDir = '${directory.path}/cli-millwork';
  final mwCliRes =
    Json.parse(MateriaCli.execute(["export", t2Path, "--format", "millwork", "--out", mwCliDir]).unwrap()).unwrap();
  Expect.that(mwCliRes.field("has_millwork")?.asBool() == true);
  Expect.that(Files.readText('$mwCliDir/cut-list.csv').unwrap().contains("sink_base"));
}

@:test function pathConsistencyAndDirectCliWorkEndToEnd():Void {
  final directory = TempDir.create().unwrap();
  defer directory.dispose();

  // Write a valid .part.hxon, an invalid .part.hxon, and a valid .assembly.hxon
  final partPath = '${directory.path}/block.part.hxon';
  final partSrc = 'part "Block" #b0 {\n'
    + '  length_unit = "mm"\n'
    + '  block "Body" #b1 { x = 50mm y = 30mm z = 20mm }\n'
    + '  hole "Bore" #h1 { target = #b1 style = "plain" mode = "through-all" x = 0mm y = 0mm diameter = 10mm }\n'
    + '}\n';
  _ = Files.writeText(partPath, partSrc).unwrap();

  final brokenPartPath = '${directory.path}/broken.part.hxon';
  _ = Files.writeText(brokenPartPath, 'part "Bad" #x { extrude "Oops" #e1 { source = #missing height = 10mm } }\n')
    .unwrap();

  final asmPath = repoFile("machines/xyz-stage/xyz-stage.assembly.hxon");
  final buildingPath = repoFile("aec/arch/examples/stack.hxon");
  final housePath = repoFile("aec/framing/examples/housing-t2.hxon");

  // 1. Path-based arch.* MCP commands
  final session = McpSession();
  defer session.dispose();
  final server = session.protocol();
  final planValid = call(server, "arch.validate_plan", '{"path":${jsonText(buildingPath)}}');
  Expect.that(planValid.field("valid")?.asBool() == true);
  final planApplied = call(server, "arch.apply_hxon", '{"path":${jsonText(buildingPath)}}');
  Expect.that((planApplied.field("levels")?.asList()?.length ?? 0) >= 1);

  // 2. Direct CLI `check`
  final checkPart = Json.parse(MateriaCli.execute(["check", partPath]).unwrap()).unwrap();
  Expect.that(checkPart.field("valid")?.asBool() == true);
  Expect.equal(checkPart.field("kind")?.asText() ?? "", "part");
  Expect.that(MateriaCli.execute(["check", brokenPartPath]).isErr());

  final checkAsm = Json.parse(MateriaCli.execute(["check", asmPath]).unwrap()).unwrap();
  Expect.that(checkAsm.field("valid")?.asBool() == true);

  final checkBldg = Json.parse(MateriaCli.execute(["check", buildingPath]).unwrap()).unwrap();
  Expect.that(checkBldg.field("valid")?.asBool() == true);

  // 3. Direct CLI `inspect`
  final inspPart =
    Json.parse(MateriaCli.execute(["inspect", partPath, "--topology", "--mass", "--fast-preview"]).unwrap()).unwrap();
  Expect.near(inspPart.field("size")?.field("x")?.asNumber() ?? 0.0, 50.0, 1e-3);
  Expect.equal(inspPart.field("topology")?.field("solids")?.asInteger()?.toInt() ?? 0, 1);
  Expect.that((inspPart.field("mass")?.field("massKg")?.asNumber() ?? 0.0) > 0.0);
  Expect.that(inspPart.field("fastPreview")?.field("lowered")?.asBool() == true);

  final inspAsm = Json.parse(MateriaCli.execute(["inspect", asmPath]).unwrap()).unwrap();
  Expect.that((inspAsm.field("poses")?.asList()?.length ?? 0) >= 1);

  final inspBldg = Json.parse(MateriaCli.execute(["inspect", buildingPath]).unwrap()).unwrap();
  Expect.that((inspBldg.field("rooms")?.asInteger()?.toInt() ?? 0) > 0);

  // 4. Direct CLI `render`
  final previewSvg = '${directory.path}/preview.svg';
  final renderRes = Json.parse(MateriaCli.execute(["render", partPath, "--out", previewSvg]).unwrap()).unwrap();
  Expect.equal(renderRes.field("kind")?.asText() ?? "", "part");
  Expect.equal(renderRes.field("path")?.asText() ?? "", previewSvg);
  Expect.equal(renderRes.field("format")?.asText() ?? "", "svg");
  Expect.equal(renderRes.field("width")?.asInteger()?.toInt() ?? 0, 800);
  Expect.equal(renderRes.field("height")?.asInteger()?.toInt() ?? 0, 600);
  Expect.that((renderRes.field("views")?.asList() ?? []).length > 0);
  Expect.that((renderRes.field("edgeCount")?.asInteger()?.toInt() ?? 0) > 0);
  final svgText = Files.readText(previewSvg).unwrap();
  Expect.that(svgText.contains("<svg"));
  Expect.equal(renderRes.field("byteSize")?.asInteger()?.toInt() ?? 0, svgText.byteLength());

  // 5. Direct CLI `export` (STL, 2D drawing DXF with section, and AEC house PDF)
  final outStl = '${directory.path}/block.stl';
  _ = MateriaCli.execute(["export", partPath, "--out", outStl]).unwrap();
  Expect.that(Files.read(outStl).unwrap().length > 84);

  final outDrwDxf = '${directory.path}/block-drawing.dxf';
  final drwRes =
    Json.parse(MateriaCli.execute(["export", partPath, "--out", outDrwDxf, "--section"]).unwrap()).unwrap();
  Expect.that((drwRes.field("viewCount")?.asInteger()?.toInt() ?? 0) >= 4);
  final drwDxfText = Files.readText(outDrwDxf).unwrap();
  Expect.that(drwDxfText.contains("ENTITIES"));
  Expect.that(drwDxfText.contains("\nCIRCLE\n"));

  final outHousePdf = '${directory.path}/house.pdf';
  final houseRes = Json.parse(MateriaCli.execute(["export", housePath, "--out", outHousePdf]).unwrap()).unwrap();
  Expect.that((houseRes.field("sheets")?.asInteger()?.toInt() ?? 0) >= 1);
  Expect.that(Files.read(outHousePdf).unwrap().getString(0, 7) == "%PDF-1.");

  // 6. Declarative `.drawing.hxon` via MCP (`cad.validate_drawing`, `cad.export_drawing`) and direct CLI
  final drawingPath = '${directory.path}/block.drawing.hxon';
  final drawingSrc = 'drawing "M301" {\n'
    + '  source = "block.part.hxon"\n'
    + '  format = "A3"\n'
    + '  section = true\n'
    + '  drawn_by = "Materia CLI"\n'
    + '  revision = "C"\n'
    + '  balloon "1" #b1 { x = 140mm y = 50mm target_x = 110mm target_y = 70mm }\n'
    + '  gdt #g1 { symbol = "⌖" tolerance = "∅0.1" datum_a = "A" x = 160mm y = 60mm target_x = 115mm target_y = 75mm }\n'
    + '  detail "B" #d1 { parent = "Top" cx = 0mm cy = 0mm r = 10mm mag = 2.0 }\n'
    + '}\n';
  _ = Files.writeText(drawingPath, drawingSrc).unwrap();

  final drwVal = call(server, "cad.validate_drawing", '{"path":${jsonText(drawingPath)}}');
  Expect.that(drwVal.field("valid")?.asBool() == true);
  Expect.equal(drwVal.field("sheetNumber")?.asText() ?? "", "M301");
  Expect.equal(drwVal.field("annotationCount")?.asInteger()?.toInt() ?? 0, 3);

  // Missing relative `source` is reported consistently by both MCP `cad.validate_drawing` and CLI `check`.
  final missingSrcDrwPath = '${directory.path}/missing-src.drawing.hxon';
  _ = Files.writeText(missingSrcDrwPath, 'drawing "M302" {\n  source = "does-not-exist.part.hxon"\n}\n').unwrap();
  final missingVal = call(server, "cad.validate_drawing", '{"path":${jsonText(missingSrcDrwPath)}}');
  Expect.that(missingVal.field("valid")?.asBool() == false);
  Expect.that((missingVal.field("error")?.asText() ?? "").contains("does-not-exist.part.hxon"));
  Expect.that(MateriaCli.execute(["check", missingSrcDrwPath]).isErr());

  final cliCheckDrw = Json.parse(MateriaCli.execute(["check", drawingPath]).unwrap()).unwrap();
  Expect.that(cliCheckDrw.field("valid")?.asBool() == true);
  Expect.equal(cliCheckDrw.field("kind")?.asText() ?? "", "drawing");
  Expect.equal(cliCheckDrw.field("sheetNumber")?.asText() ?? "", "M301");

  final cliInspDrw = Json.parse(MateriaCli.execute(["inspect", drawingPath]).unwrap()).unwrap();
  Expect.equal(cliInspDrw.field("source")?.asText() ?? "", "block.part.hxon");
  Expect.equal(cliInspDrw.field("annotations")?.field("detailViews")?.asInteger()?.toInt() ?? 0, 1);

  final outDrwPdf = '${directory.path}/m301.pdf';
  final cliExpDrw = Json.parse(MateriaCli.execute(["export", drawingPath, "--out", outDrwPdf]).unwrap()).unwrap();
  Expect.equal(cliExpDrw.field("format")?.asText() ?? "", "A3");
  Expect.that((cliExpDrw.field("viewCount")?.asInteger()?.toInt() ?? 0) >= 6);
  Expect.that(Files.read(outDrwPdf).unwrap().getString(0, 7) == "%PDF-1.");

  final outDrwSvg = '${directory.path}/m301.svg';
  _ = MateriaCli.execute(["export", drawingPath, "--out", outDrwSvg]).unwrap();
  final drwSvgText = Files.readText(outDrwSvg).unwrap();
  Expect.that(drwSvgText.contains("M301") && drwSvgText.contains("REV C") && drwSvgText.contains("Detail B")
    && drwSvgText.contains("<circle "));
}

@:test function fastPreviewParityCoversConstrainedSketchAndModernFeatures():Void {
  final session = McpSession();
  defer session.dispose();
  final server = session.protocol();

  // 1. Exact Manifold fast-preview parity (`skippedBrepOps == 0`, < 1% volume error vs OCCT)
  final exactCases:Array<{name:String, source:String, maxRelErr:Float}> = [
    {
      name: "constrained-sketch-with-circle-bore",
      source: 'part "SketchPlate" #sp0 {\n'
        + '  length_unit = "mm"\n'
        + '  constrained "Base" #s1 {\n'
        + '    plane = "XY"\n'
        + '    point #p1 { x = -25mm y = -15mm }\n'
        + '    point #p2 { x = 25mm y = -15mm }\n'
        + '    point #p3 { x = 25mm y = 15mm }\n'
        + '    point #p4 { x = -25mm y = 15mm }\n'
        + '    point #c0 { x = 0mm y = 0mm }\n'
        + '    line #l1 { start = "p1" end = "p2" }\n'
        + '    line #l2 { start = "p2" end = "p3" }\n'
        + '    line #l3 { start = "p3" end = "p4" }\n'
        + '    line #l4 { start = "p4" end = "p1" }\n'
        + '    circle #b0 { center = "c0" radius = 5mm }\n'
        + '  }\n'
        + '  extrude "Body" #e1 { source = #s1 amount = 12mm }\n'
        + '}\n',
      maxRelErr: 0.01
    },
    {
      name: "mirror-both",
      source: 'part "Twin" #tw0 {\n'
        + '  length_unit = "mm"\n'
        + '  block "Half" #b1 { x = 20mm y = 20mm z = 10mm align = ["min", "centre", "min"] }\n'
        + '  mirror "Mirrored" #m1 { source = #b1 normal = [1, 0, 0] offset = 0mm mode = "both" }\n'
        + '}\n',
      maxRelErr: 0.01
    },
    {
      name: "tapered-extrude",
      source: 'part "Drafted" #dr0 {\n'
        + '  length_unit = "mm"\n'
        + '  sketch "Base" #s1 { plane = "XY" profile = "rectangle" width = 40mm height = 30mm }\n'
        + '  extrude "Taper" #e1 { source = #s1 amount = 20mm draft = 5deg }\n'
        + '}\n',
      maxRelErr: 0.01
    },
    {
      name: "linear-pattern",
      source: 'part "Array" #ar0 {\n'
        + '  length_unit = "mm"\n'
        + '  block "Rib" #b1 { x = 8mm y = 20mm z = 10mm }\n'
        + '  linearPattern "Row" #lp1 { source = #b1 direction = [1, 0, 0] count = 3 spacing = 15mm }\n'
        + '}\n',
      maxRelErr: 0.01
    },
    {
      name: "helix-coil-spring",
      source: 'part "CoilSpring" #cs0 {\n'
        + '  length_unit = "mm"\n'
        + '  helix "Spring" #h1 {\n'
        + '    radius = 14mm\n'
        + '    turns = 2.5\n'
        + '    pitch = 8mm\n'
        + '    wire_radius = 1.8mm\n'
        + '    segments_per_turn = 24\n'
        + '  }\n'
        + '}\n',
      maxRelErr: 0.01
    },
    {
      name: "helix-tapered-profile",
      source: 'part "TaperHelix" #th0 {\n'
        + '  length_unit = "mm"\n'
        + '  sketch "Wire" #sk1 { profile = "rectangle" width = 3mm height = 2.5mm }\n'
        + '  helix "Cone" #h1 {\n'
        + '    profile = #sk1\n'
        + '    radius = 16mm\n'
        + '    end_radius = 9mm\n'
        + '    height = 22mm\n'
        + '    turns = 2\n'
        + '    left_handed = true\n'
        + '    segments_per_turn = 24\n'
        + '  }\n'
        + '}\n',
      maxRelErr: 0.01
    },
    {
      name: "rib-closed-gusset",
      source: 'part "GussetBracket" #gb0 {\n'
        + '  length_unit = "mm"\n'
        + '  block "Base" #b1 { x = 40mm y = 30mm z = 5mm align = ["min", "centre", "max"] }\n'
        + '  block "Wall" #w1 { x = 5mm y = 30mm z = 40mm align = ["max", "centre", "min"] }\n'
        + '  boolean "Bracket" #br1 { operation = "fuse" first = #b1 second = #w1 }\n'
        + '  profile "Tri" #pr1 {\n'
        + '    plane = "XZ"\n'
        + '    vertex "v0" { u = 0mm v = 0mm }\n'
        + '    vertex "v1" { u = 26mm v = 0mm }\n'
        + '    vertex "v2" { u = 0mm v = 26mm }\n'
        + '  }\n'
        + '  rib "Gusset" #r1 { target = #br1 profile = #pr1 thickness = 6mm side = "midplane" }\n'
        + '}\n',
      maxRelErr: 0.01
    },
    {
      name: "rib-open-web-drafted",
      source: 'part "RibbedPlate" #rp0 {\n'
        + '  length_unit = "mm"\n'
        + '  block "Floor" #f1 { x = 80mm y = 60mm z = 5mm align = ["centre", "centre", "max"] }\n'
        + '  constrained "WebSpine" #ws1 {\n'
        + '    open_path = true\n'
        + '    plane = "XY"\n'
        + '    point #p0 { x = -25mm y = 0mm }\n'
        + '    point #p1 { x = 15mm y = 0mm }\n'
        + '    point #p2 { x = 15mm y = 20mm }\n'
        + '    line #l0 { start = "p0" end = "p1" }\n'
        + '    line #l1 { start = "p1" end = "p2" }\n'
        + '  }\n'
        + '  rib "Stiffener" #r1 { target = #f1 path = #ws1 thickness = 4mm depth = 12mm draft = 2deg }\n'
        + '}\n',
      maxRelErr: 0.01
    }
  ];

  for (c in exactCases) {
    _ = call(server, "cad.open_hxon", '{"source":${jsonText(c.source)}}');
    final fp = inspected(server, "fast_preview", "fastPreview");
    Expect.that(fp.field("lowered")?.asBool() == true);
    Expect.that(fp.field("watertight")?.asBool() == true);
    Expect.equal(fp.field("skippedBrepOps")?.asInteger()?.toInt() ?? -1, 0);
    Expect.that((fp.field("triangleCount")?.asInteger()?.toInt() ?? 0) > 0);
    Expect.that((fp.field("relativeVolumeError")?.asNumber() ?? 1.0) <= c.maxRelErr);
  }

  // 2. B-Rep `shell` (`open_faces = ["top"]` and signed `face_axis` thickness): exact OCCT shell volume + lowered fast preview
  final shellCases:Array<{source:String, expectedOcctVol:Float}> = [
    {
      source: 'part "Tray" #tr0 {\n'
        + '  length_unit = "mm"\n'
        + '  block "Outer" #b1 { x = 40mm y = 30mm z = 15mm }\n'
        + '  shell "Hollow" #sh1 { source = #b1 thickness = 2mm open_faces = ["top"] }\n'
        + '}\n',
      expectedOcctVol: 40.0 * 30.0 * 15.0 - 36.0 * 26.0 * 13.0
    },
    {
      source: 'part "Enclosure" #en0 {\n'
        + '  length_unit = "mm"\n'
        + '  block "Outer" #b1 { x = 60mm y = 40mm z = 30mm }\n'
        + '  shell "Tray" #sh1 { source = #b1 face_axis = [0, 0, 1] thickness = -3mm }\n'
        + '}\n',
      expectedOcctVol: 60.0 * 40.0 * 30.0 - 54.0 * 34.0 * 27.0
    }
  ];
  for (sc in shellCases) {
    _ = call(server, "cad.open_hxon", '{"source":${jsonText(sc.source)}}');
    final fp = inspected(server, "fast_preview", "fastPreview");
    Expect.that(fp.field("lowered")?.asBool() == true);
    Expect.that(fp.field("watertight")?.asBool() == true);
    Expect.equal(fp.field("skippedBrepOps")?.asInteger()?.toInt() ?? -1, 0);
    Expect.near(fp.field("manifoldVolume")?.asNumber() ?? 0.0, sc.expectedOcctVol, 1.0);
    Expect.near(fp.field("occtVolume")?.asNumber() ?? 0.0, sc.expectedOcctVol, 1.0);
  }

  // 3. `BlueprintCompiler.compileFastPreviewMesh` lowers constrained-sketch `HxonPart` blueprints
  //    via solved sketch profiles with exact volume parity and zero OCCT handle leaks.
  final bpCountsBefore = CadKit.resourceCountsGetChecked();
  final sketchBp = Blueprint("parts/sketch-plate", "1.0.0",
    Blueprint.hxonBody("parts/sketch-plate", exactCases[0].source, Map()), [], [], []);
  final bpFp = BlueprintCompiler.compileFastPreviewMesh(sketchBp, 64).unwrap();
  Expect.that(bpFp.watertight);
  Expect.equal(bpFp.skippedBrepOps, 0);
  Expect.that(bpFp.triangleCount > 0);
  final expectedSketchVol = (50.0 * 30.0 - Math.PI * 5.0 * 5.0) * 12.0;
  Expect.that(Math.abs(bpFp.volume - expectedSketchVol) / expectedSketchVol <= 0.01);
  final bpCountsAfter = CadKit.resourceCountsGetChecked();
  Expect.equal(bpCountsAfter.get_shapeCount(), bpCountsBefore.get_shapeCount());
  Expect.equal(bpCountsAfter.get_meshCount(), bpCountsBefore.get_meshCount());
  Expect.equal(bpCountsAfter.get_operationCount(), bpCountsBefore.get_operationCount());
}

@:test function adr006CliCheckInspectAndLockfileWorkEndToEnd():Void {
  final beforeCounts = CadKit.resourceCountsGetChecked();
  final directory = TempDir.create().unwrap();
  defer directory.dispose();

  final xyzPath = repoFile("machines/xyz-stage/xyz-stage.assembly.hxon");
  final pickingPath = repoFile("machines/picking-station/picking-station.assembly.hxon");

  // 1. Direct CLI `check` on XYZ Stage: pinned lockfile + OCCT integrity + 2-axis kinematic sweep.
  final xyzCheck = Json.parse(MateriaCli.execute(["check", xyzPath]).unwrap()).unwrap();
  Expect.equal(xyzCheck.field("kind")?.asText() ?? "", "component_assembly");
  Expect.that(xyzCheck.field("valid")?.asBool() == true);
  Expect.equal(xyzCheck.field("occurrences")?.asInteger()?.toInt() ?? 0, 4);
  Expect.equal(xyzCheck.field("compiled")?.asInteger()?.toInt() ?? 0, 4);
  Expect.equal(xyzCheck.field("lockfile")?.field("status")?.asText() ?? "", "pinned");
  Expect.that(xyzCheck.field("lockfile")?.field("ok")?.asBool() == true);
  Expect.that(xyzCheck.field("integrity")?.field("ok")?.asBool() == true);
  Expect.equal(xyzCheck.field("integrity")?.field("overlap_count")?.asInteger()?.toInt() ?? -1, 0);
  Expect.equal(xyzCheck.field("integrity")?.field("mate_contact_count")?.asInteger()?.toInt() ?? 0, 1);
  Expect.that(xyzCheck.field("sweep")?.field("ran")?.asBool() == true);
  Expect.that(xyzCheck.field("sweep")?.field("ok")?.asBool() == true);
  Expect.equal(xyzCheck.field("sweep")?.field("joints_swept")?.asInteger()?.toInt() ?? 0, 2);
  Expect.equal(xyzCheck.field("sweep")?.field("collision_count")?.asInteger()?.toInt() ?? -1, 0);

  // Human summary output via `--human`.
  final xyzHuman = MateriaCli.execute(["check", xyzPath, "--human"]).unwrap();
  Expect.that(xyzHuman.contains("PASS XYZ Stage") && xyzHuman.contains("lockfile: pinned")
    && xyzHuman.contains("sweep: ok"));

  // 2. Direct CLI `check` on Picking Station (with local `.part.hxon` component auto-discovery).
  final pickCheck = Json.parse(MateriaCli.execute(["check", pickingPath]).unwrap()).unwrap();
  Expect.that(pickCheck.field("valid")?.asBool() == true);
  Expect.equal(pickCheck.field("occurrences")?.asInteger()?.toInt() ?? 0, 6);
  Expect.equal(pickCheck.field("lockfile")?.field("status")?.asText() ?? "", "pinned");
  Expect.that(pickCheck.field("integrity")?.field("ok")?.asBool() == true);
  Expect.that(pickCheck.field("sweep")?.field("ran")?.asBool() == true);
  Expect.that(pickCheck.field("sweep")?.field("ok")?.asBool() == true);
  Expect.equal(pickCheck.field("sweep")?.field("joints_swept")?.asInteger()?.toInt() ?? 0, 1);

  // 3. Lockfile states in isolated temp folder: missing -> ok, corrupted -> Err, tampered/drifted -> Err.
  final copyAsm = '${directory.path}/xyz-stage.assembly.hxon';
  final copyLock = '${directory.path}/materia.lock.hxon';
  Files.writeText(copyAsm, Files.readText(xyzPath).unwrap()).unwrap();

  final missingLockCheck = Json.parse(MateriaCli.execute(["check", copyAsm]).unwrap()).unwrap();
  Expect.that(missingLockCheck.field("valid")?.asBool() == true);
  Expect.equal(missingLockCheck.field("lockfile")?.field("status")?.asText() ?? "", "missing");

  Files.writeText(copyLock, "lockfile { version = 999 }\n").unwrap();
  final corruptedRes = MateriaCli.execute(["check", copyAsm]);
  Expect.that(corruptedRes.isErr());
  final corruptedJson = Json.parse(switch corruptedRes {
    case Err(e): e;
    case Ok(v): v;
  }).unwrap();
  Expect.that(corruptedJson.field("valid")?.asBool() == false);
  Expect.equal(corruptedJson.field("lockfile")?.field("status")?.asText() ?? "", "corrupted");

  final origLock = Files.readText(repoFile("machines/xyz-stage/materia.lock.hxon")).unwrap();
  final tamperedLock = origLock.replace("be90c77da8b361ce3b480190a416fa395f221686cd7b01041c47502d7f56fd54",
    "0000000000000000000000000000000000000000000000000000000000000000");
  Files.writeText(copyLock, tamperedLock).unwrap();
  final driftedRes = MateriaCli.execute(["check", copyAsm]);
  Expect.that(driftedRes.isErr());
  final driftedJson = Json.parse(switch driftedRes {
    case Err(e): e;
    case Ok(v): v;
  }).unwrap();
  Expect.that(driftedJson.field("valid")?.asBool() == false);
  Expect.equal(driftedJson.field("lockfile")?.field("status")?.asText() ?? "", "drifted");
  Expect.that((driftedJson.field("lockfile")?.field("findings")?.asList()?.length ?? 0) > 0);

  // 4. Direct CLI `inspect` on Picking Station: params, occurrences, joints, bounds, BOM.
  final pickInsp = Json.parse(MateriaCli.execute(["inspect", pickingPath]).unwrap()).unwrap();
  Expect.equal(pickInsp.field("kind")?.asText() ?? "", "component_assembly");
  Expect.equal(pickInsp.field("summary")?.field("id")?.asText() ?? "", "ps_cell");
  Expect.equal(pickInsp.field("summary")?.field("name")?.asText() ?? "", "Robotic Bin-Picking Station");
  final params = pickInsp.field("summary")?.field("parameters")?.asList() ?? [];
  Expect.equal(params.length, 2);
  final travelParam = params.find(p -> p.field("name")?.asText() == "shuttle_travel");
  Expect.near(travelParam?.field("numericValue")?.asNumber() ?? 0.0, 250.0, 1e-3);
  Expect.equal(travelParam?.field("unit")?.asText() ?? "", "mm");
  final occs = pickInsp.field("poses")?.asList() ?? [];
  Expect.equal(occs.length, 6);
  final shuttleBefore = occs.find(o -> o.field("id")?.asText() == "shuttle_stage");
  final shuttleSizeXBefore = shuttleBefore?.field("bounds")?.field("size")?.field("x")?.asNumber() ?? 0.0;
  Expect.that(shuttleSizeXBefore > 200.0);
  final joints = pickInsp.field("joints")?.asList() ?? [];
  Expect.equal(joints.length, 1);
  Expect.equal(joints[0].field("id")?.asText() ?? "", "j_tote_shuttle");
  Expect.equal(joints[0].field("type")?.asText() ?? "", "prismatic");
  Expect.equal(joints[0].field("parent")?.asText() ?? "", "shuttle_stage");
  Expect.equal(joints[0].field("child")?.asText() ?? "", "tote_shuttle");
  Expect.near(joints[0].field("max")?.asNumber() ?? 0.0, 250.0, 1e-3);
  Expect.that((pickInsp.field("summary")?.field("bounds")?.field("size")?.field("x")?.asNumber() ?? 0.0) > 1000.0);
  final bom = pickInsp.field("bom")?.field("purchasing")?.asList() ?? [];
  Expect.that(bom.length >= 4);

  // 5. Parameter overrides update inspected parameters and compiled OCCT bounds.
  final pickOverride = Json.parse(MateriaCli.execute([
    "inspect",
    pickingPath,
    "--param",
    "rack_shelves=5",
    "--param",
    "shuttle_travel=400mm"
  ]).unwrap()).unwrap();
  final travelAfter =
    pickOverride.field("summary")?.field("parameters")?.asList()?.find(p -> p.field("name")?.asText()
    == "shuttle_travel");
  Expect.near(travelAfter?.field("numericValue")?.asNumber() ?? 0.0, 400.0, 1e-3);
  final shuttleAfter =
    pickOverride.field("poses")?.asList()?.find(o -> o.field("id")?.asText() == "shuttle_stage");
  final shuttleSizeXAfter = shuttleAfter?.field("bounds")?.field("size")?.field("x")?.asNumber() ?? 0.0;
  Expect.that(shuttleSizeXAfter > shuttleSizeXBefore + 100.0);

  // Component-level parameter override (`frame.width=800mm`) updates overall XYZ Stage X bounds.
  final xyzBase = Json.parse(MateriaCli.execute(["inspect", xyzPath]).unwrap()).unwrap();
  final xyzWide =
    Json.parse(MateriaCli.execute(["inspect", xyzPath, "--param", "frame.width=800mm"]).unwrap()).unwrap();
  final baseW = xyzBase.field("summary")?.field("bounds")?.field("size")?.field("x")?.asNumber() ?? 0.0;
  final wideW = xyzWide.field("summary")?.field("bounds")?.field("size")?.field("x")?.asNumber() ?? 0.0;
  Expect.that(wideW > baseW + 150.0);

  final afterCounts = CadKit.resourceCountsGetChecked();
  Expect.equal(afterCounts.get_shapeCount(), beforeCounts.get_shapeCount());
  Expect.equal(afterCounts.get_meshCount(), beforeCounts.get_meshCount());
  Expect.equal(afterCounts.get_operationCount(), beforeCounts.get_operationCount());
}

@:test function adr006CliExportAllEightFormatsAndBundle():Void {
  final beforeCounts = CadKit.resourceCountsGetChecked();
  final directory = TempDir.create().unwrap();
  defer directory.dispose();

  final xyzPath = repoFile("machines/xyz-stage/xyz-stage.assembly.hxon");
  final dir = directory.path.toString();

  // 1. Individual exports for all 8 formats.
  final stepOut = '$dir/xyz.step';
  final stepRes = Json.parse(MateriaCli.execute(["export", xyzPath, "--format", "step", "--out", stepOut]).unwrap())
    .unwrap();
  Expect.equal(stepRes.field("format")?.asText() ?? "", "step");
  final stepText = Files.readText(stepOut).unwrap();
  Expect.that(stepText.contains("ISO-10303-21") && stepText.contains("END-ISO-10303-21"));

  final stlOut = '$dir/xyz.stl';
  final stlRes = Json.parse(MateriaCli.execute(["export", xyzPath, "--format", "stl", "--out", stlOut]).unwrap())
    .unwrap();
  final stlBytes = Files.read(stlOut).unwrap();
  final expectedTris = stlRes.field("triangleCount")?.asInteger()?.toInt() ?? 0;
  Expect.that(expectedTris > 100);
  Expect.equal(stlBytes.length, 84 + expectedTris * 50);
  Expect.that(!stlBytes.getString(0, 5).toLowerCase().startsWith("solid"));
  Expect.equal(stlBytes.getInt32(80), expectedTris);

  final bomJsonOut = '$dir/xyz.bom.json';
  final bomJsonRes =
    Json.parse(MateriaCli.execute(["export", xyzPath, "--format", "bom-json", "--out", bomJsonOut]).unwrap()).unwrap();
  Expect.that((bomJsonRes.field("bomLineCount")?.asInteger()?.toInt() ?? 0) >= 3);
  final bomDoc = Json.parse(Files.readText(bomJsonOut).unwrap()).unwrap();
  Expect.equal(bomDoc.field("schema")?.asText() ?? "", "machinekit.bom");
  Expect.equal(bomDoc.field("version")?.asInteger()?.toInt() ?? 0, 1);
  Expect.that((bomDoc.field("procurement")?.asList()?.length ?? 0) >= 3);

  final bomCsvOut = '$dir/xyz.bom.csv';
  _ = MateriaCli.execute(["export", xyzPath, "--format", "bom-csv", "--out", bomCsvOut]).unwrap();
  final csvText = Files.readText(bomCsvOut).unwrap();
  Expect.that(csvText.startsWith("sku,description,quantity,unit,component,version,occurrences,category,manufacturer\n"));
  Expect.that(csvText.contains("MK-LIM-IND-NPN"));

  final mjcfOut = '$dir/xyz.mjcf.xml';
  final mjcfRes = Json.parse(MateriaCli.execute(["export", xyzPath, "--format", "mjcf", "--out", mjcfOut]).unwrap())
    .unwrap();
  Expect.that((mjcfRes.field("bodyCount")?.asInteger()?.toInt() ?? 0) >= 4);
  Expect.that((mjcfRes.field("jointCount")?.asInteger()?.toInt() ?? 0) >= 2);
  final mjcfText = Files.readText(mjcfOut).unwrap();
  Expect.that(mjcfText.contains("<mujoco ") && mjcfText.contains("<worldbody>") && mjcfText.contains("<joint ")
    && mjcfText.contains("</mujoco>"));

  final pdfOut = '$dir/xyz.pdf';
  _ = MateriaCli.execute(["export", xyzPath, "--format", "pdf", "--out", pdfOut]).unwrap();
  final pdfBytes = Files.read(pdfOut).unwrap();
  Expect.that(pdfBytes.length > 1024 && pdfBytes.getString(0, 5) == "%PDF-");

  final svgOut = '$dir/xyz.svg';
  _ = MateriaCli.execute(["export", xyzPath, "--format", "svg", "--out", svgOut]).unwrap();
  final svgText = Files.readText(svgOut).unwrap();
  final xyzSvgCircles = svgText.split("<circle ").length - 1;
  final xyzSvgArcPaths = svgText.split('<path d="M ').length - 1;
  Expect.that(svgText.startsWith("<svg") && svgText.contains("PARTS LIST") && svgText.contains("</svg>"));
  Expect.that(xyzSvgCircles > 0 || xyzSvgArcPaths > 0,
    'xyz-stage CLI SVG emits native analytical B-Rep circles/arcs (circles=$xyzSvgCircles, arcs=$xyzSvgArcPaths)');

  final dxfOut = '$dir/xyz.dxf';
  _ = MateriaCli.execute(["export", xyzPath, "--format", "dxf", "--out", dxfOut]).unwrap();
  final dxfText = Files.readText(dxfOut).unwrap();
  final xyzDxfCircles = dxfText.split("\nCIRCLE\n").length - 1;
  final xyzDxfArcs = dxfText.split("\nARC\n").length - 1;
  Expect.that(dxfText.contains("SECTION") && dxfText.contains("ENTITIES") && dxfText.contains("EOF"));
  Expect.that(xyzDxfCircles > 0 || xyzDxfArcs > 0,
    'xyz-stage CLI DXF emits native analytical CIRCLE/ARC entities (CIRCLE=$xyzDxfCircles, ARC=$xyzDxfArcs)');
  println('CLI xyz-stage analytical B-Rep curves: SVG(circle=$xyzSvgCircles, arc=$xyzSvgArcPaths), '
    + 'DXF(CIRCLE=$xyzDxfCircles, ARC=$xyzDxfArcs)');

  // 2. Full 8-artifact bundle export into an output directory.
  final bundleDir = '$dir/bundle';
  final bundleRes =
    Json.parse(MateriaCli.execute(["export", xyzPath, "--format", "bundle", "--out", bundleDir]).unwrap()).unwrap();
  Expect.equal(bundleRes.field("format")?.asText() ?? "", "bundle");
  Expect.equal(bundleRes.field("slug")?.asText() ?? "", "xyz-stage");
  final bundleFiles = bundleRes.field("files")?.asList() ?? [];
  Expect.equal(bundleFiles.length, 8);
  for (suffix in [".step", ".stl", ".bom.json", ".bom.csv", ".mjcf.xml", ".drawing.pdf", ".drawing.svg",
    ".drawing.dxf"]) {
    final p = '$bundleDir/xyz-stage$suffix';
    Expect.that(Files.metadata(p).unwrap().size.toInt() > 0);
  }

  // 3. Export with parameter override (`frame.width=800mm`) produces updated geometry cleanly.
  final wideStlOut = '$dir/xyz-wide.stl';
  final wideRes = Json.parse(MateriaCli.execute([
    "export",
    xyzPath,
    "--format",
    "stl",
    "--out",
    wideStlOut,
    "--param",
    "frame.width=800mm"
  ]).unwrap()).unwrap();
  Expect.that((wideRes.field("triangleCount")?.asInteger()?.toInt() ?? 0) > 100);
  Expect.that(Files.read(wideStlOut).unwrap().length > 84);

  final afterCounts = CadKit.resourceCountsGetChecked();
  Expect.equal(afterCounts.get_shapeCount(), beforeCounts.get_shapeCount());
  Expect.equal(afterCounts.get_meshCount(), beforeCounts.get_meshCount());
  Expect.equal(afterCounts.get_operationCount(), beforeCounts.get_operationCount());
}

@:test function adr006McpToolsRoundTripAndDomainFilter():Void {
  final beforeCounts = CadKit.resourceCountsGetChecked();
  final directory = TempDir.create().unwrap();
  defer directory.dispose();

  final session = McpSession();
  defer session.dispose();
  final server = session.protocol();
  final pickingPath = repoFile("machines/picking-station/picking-station.assembly.hxon");
  final legacyAsmPath = '${directory.path}/legacy-structural.assembly.hxon';
  Files.writeText(legacyAsmPath, 'assembly "Legacy" #a1 { version = 13 occurrence "Base" #o1 { component = "b" } }\n')
    .unwrap();

  // 1. Domain filter `["blueprint"]` exposes only `blueprint.*` tools.
  final bpOnly = session.protocol(["blueprint"]);
  final bpListReply = bpOnly.handle('{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}') ?? "";
  final bpTools = Json.parse(bpListReply).unwrap().field("result")?.field("tools")?.asList() ?? [];
  Expect.equal(bpTools.length, 7);
  for (tool in bpTools) {
    Expect.that((tool.field("name")?.asText() ?? "").startsWith("blueprint."));
  }

  // 2. `blueprint.check` over MCP JSON-RPC.
  final checked = call(server, "blueprint.check", '{"path":${jsonText(pickingPath)}}');
  Expect.that(checked.field("valid")?.asBool() == true);
  Expect.equal(checked.field("lockfile")?.field("status")?.asText() ?? "", "pinned");
  Expect.that(checked.field("integrity")?.field("ok")?.asBool() == true);
  Expect.that(checked.field("sweep")?.field("ok")?.asBool() == true);

  // 3. `blueprint.inspect` with inline `source` + `source_path` + `params` override.
  final pickingSource = Files.readText(pickingPath).unwrap();
  final inspected = call(server, "blueprint.inspect",
    '{"source":${jsonText(pickingSource)},"sourcePath":${jsonText(pickingPath)},"params":[{"name":"shuttle_travel","value":"350mm"}]}');
  Expect.equal(inspected.field("summary")?.field("id")?.asText() ?? "", "ps_cell");
  Expect.equal(inspected.field("poses")?.asList()?.length ?? 0, 6);
  final pTravel =
    inspected.field("summary")?.field("parameters")?.asList()?.find(p -> p.field("name")?.asText() == "shuttle_travel");
  Expect.near(pTravel?.field("numericValue")?.asNumber() ?? 0.0, 350.0, 1e-3);

  // 4. `blueprint.export` over MCP JSON-RPC (MJCF + BOM JSON).
  final mjcfPath = '${directory.path}/picking.mjcf.xml';
  final expMjcf = call(server, "blueprint.export",
    '{"path":${jsonText(pickingPath)},"format":"mjcf","outputPath":${jsonText(mjcfPath)}}');
  Expect.equal(expMjcf.field("format")?.asText() ?? "", "mjcf");
  Expect.that((expMjcf.field("bodyCount")?.asInteger()?.toInt() ?? 0) >= 6);
  Expect.that(Files.readText(mjcfPath).unwrap().contains("<mujoco "));

  final bomPath = '${directory.path}/picking.bom.json';
  final expBom = call(server, "blueprint.export",
    '{"path":${jsonText(pickingPath)},"format":"bom_json","outputPath":${jsonText(bomPath)}}');
  Expect.that((expBom.field("bomLineCount")?.asInteger()?.toInt() ?? 0) >= 4);
  final bomRoot = Json.parse(Files.readText(bomPath).unwrap()).unwrap();
  Expect.equal(bomRoot.field("schema")?.asText() ?? "", "machinekit.bom");
  final firstProcItem = bomRoot.field("procurement")?.at(0)?.field("item");
  final firstProc = firstProcItem?.field("procurement");
  Expect.equal(firstProc?.field("kind")?.asText() ?? "", "Buy");
  Expect.that(firstProc?.field("manufacturer") != null
    && firstProc?.field("mpn") != null
    && firstProc?.field("standard") != null
    && firstProc?.field("process") != null
    && firstProc?.field("supplier") == null);
  Expect.equal((firstProcItem?.field("fingerprint")?.asText() ?? "").codePointCount(), 64);

  // 4b. `blueprint.export` over MCP JSON-RPC (SVG + DXF with analytical B-Rep circles/arcs).
  final pickingSvgPath = '${directory.path}/picking.drawing.svg';
  _ = call(server, "blueprint.export",
    '{"path":${jsonText(pickingPath)},"format":"drawing_svg","outputPath":${jsonText(pickingSvgPath)}}');
  final pickingSvg = Files.readText(pickingSvgPath).unwrap();
  final pickSvgCircles = pickingSvg.split("<circle ").length - 1;
  final pickSvgArcs = pickingSvg.split('<path d="M ').length - 1;
  Expect.that(pickSvgCircles > 0 || pickSvgArcs > 0,
    'picking-station MCP SVG emits native analytical B-Rep circles/arcs (circles=$pickSvgCircles, arcs=$pickSvgArcs)');

  final pickingDxfPath = '${directory.path}/picking.drawing.dxf';
  _ = call(server, "blueprint.export",
    '{"path":${jsonText(pickingPath)},"format":"drawing_dxf","outputPath":${jsonText(pickingDxfPath)}}');
  final pickingDxf = Files.readText(pickingDxfPath).unwrap();
  final pickDxfCircles = pickingDxf.split("\nCIRCLE\n").length - 1;
  final pickDxfArcs = pickingDxf.split("\nARC\n").length - 1;
  Expect.that(pickDxfCircles > 0 || pickDxfArcs > 0,
    'picking-station MCP DXF emits native analytical CIRCLE/ARC entities (CIRCLE=$pickDxfCircles, ARC=$pickDxfArcs)');
  println('MCP picking-station analytical B-Rep curves: SVG(circle=$pickSvgCircles, arc=$pickSvgArcs), '
    + 'DXF(CIRCLE=$pickDxfCircles, ARC=$pickDxfArcs)');

  // 5. Legacy structural `.assembly.hxon` cleanly refuses on `blueprint.check` and direct CLI `check`.
  Expect.equal(refusal(server, "blueprint.check", '{"path":${jsonText(legacyAsmPath)}}'), "not_blueprint_assembly");
  Expect.that(MateriaCli.execute(["check", legacyAsmPath]).isErr());

  final afterCounts = CadKit.resourceCountsGetChecked();
  Expect.equal(afterCounts.get_shapeCount(), beforeCounts.get_shapeCount());
  Expect.equal(afterCounts.get_meshCount(), beforeCounts.get_meshCount());
  Expect.equal(afterCounts.get_operationCount(), beforeCounts.get_operationCount());
}

private class TestExtensionCapability implements materia.component.extensions.ExtensionCapability {
  public final tag:String;
  public function new(tag:String) this.tag = tag;
}

@:wire struct DemoPingResponse {
  public final pong:String;
}

interface DemoExtensionService {
  @:readOnly @:name("demo.ping")
  function ping():Result<DemoPingResponse, haxeon.mcp.CommandError>;
}

private class DemoExtensionHandler implements DemoExtensionService {
  public function new() {}
  public function ping():Result<DemoPingResponse, haxeon.mcp.CommandError> return Ok(DemoPingResponse("ok"));
}

private class DemoMateriaExtension implements materia.cad.blueprint.commands.ExtensionCatalog.MateriaExtension {
  public function new() {}
  public function id():String return "test.demo";
  public function capabilities():Array<materia.component.extensions.ExtensionCapability>
    return [
      TestExtensionCapability("demo-cap"),
      CliDocumentHandler.CliHandlerCapability([DemoCliHandler()])
    ];
  public function commandDomains():Array<materia.cad.blueprint.commands.ExtensionCatalog.ExtensionCommandDomain> return [
    {
      name: "demo",
      build: () -> std.rpc.ServiceDispatch.of<DemoExtensionService>(DemoExtensionHandler())
    }
  ];
}

private class DemoCliHandler implements CliDocumentHandler {
  public function new() {}
  public function id():String return "demo";
  public function matches(path:String):Bool return path.endsWith(".demo.hxon");
  public function check(args:materia.mcp.server.CliDocumentHandler.CliDocumentArgs,
      _session:McpSession):Result<String, String>
    return Ok('{"kind":"demo","path":"${args.path}"}');
}

@:test function customMateriaExtensionPlugsIntoCatalogMcpAndCli():Void {
  final builtin = materia.extensions.MateriaExtensions.createBuiltin();
  final catalog = builtin.withExtension(DemoMateriaExtension());
  Expect.that(catalog.has("test.demo") && !builtin.has("test.demo"));
  Expect.that(catalog.withExtension(DemoMateriaExtension()) == catalog);
  Expect.equal(catalog.capabilitiesMatching(cap -> cap as? TestExtensionCapability).length, 1);

  final session = McpSession(catalog:);
  defer session.dispose();
  final server = session.protocol(["demo"]);
  final ping = call(server, "demo.ping", "{}");
  Expect.equal(ping.field("pong")?.asText() ?? "", "ok");

  // CLI discovers DemoCliHandler directly from the ExtensionCatalog capability without registerHandler().
  final cliOut = Json.parse(MateriaCli.execute(["check", "sample.demo.hxon"], catalog).unwrap()).unwrap();
  Expect.equal(cliOut.field("kind")?.asText() ?? "", "demo");
  Expect.equal(cliOut.field("path")?.asText() ?? "", "sample.demo.hxon");
}

private class PolicyDocumentKind implements materia.component.extensions.DocumentKindContribution {
  public function new() {}
  public function kind():String return "policy";
  public function matchesPath(path:String):Bool return path.toLowerCase().endsWith(".policy.hxon");
  public function matchesRoot(rootKind:String):Bool return rootKind == "policy";

  public function check(path:Null<String>,
      source:String):Result<materia.component.extensions.DocumentKindContribution.DocumentKindCheckResult, String> {
    final ok = source.contains("policy ");
    final summary = JsonValue.Object(JsonObject.of([
      std.json.JsonField("kind", Text("policy")),
      std.json.JsonField("path", path == null ? Null : Text(path))
    ]));
    return Ok(materia.component.extensions.DocumentKindContribution.DocumentKindCheckResult("policy", ok, summary,
      ok ? [] : ["Missing policy root"]));
  }

  public function inspect(path:Null<String>, _source:String):Result<JsonValue, String> {
    return Ok(JsonValue.Object(JsonObject.of([
      std.json.JsonField("kind", Text("policy")),
      std.json.JsonField("path", path == null ? Null : Text(path))
    ])));
  }

  public function validateAttachment(path:Null<String>, source:String,
      assembly:materia.project
    .authoring.ComponentAssembly.EvaluatedAssembly):Result<materia.component.extensions.DocumentKindContribution.DocumentKindCheckResult, String> {
    final base = try check(path, source);
    final summary = JsonValue.Object(JsonObject.of([
      std.json.JsonField("kind", Text("policy")),
      std.json.JsonField("assembly", Text(assembly.name))
    ]));
    return Ok(materia.component.extensions.DocumentKindContribution.DocumentKindCheckResult("policy", base.valid,
      summary,
      base.errors));
  }
}

private class PolicyExtension implements materia.cad.blueprint.commands.ExtensionCatalog.MateriaExtension {
  public function new() {}
  public function id():String return "test.policy";
  public function documentKinds():Array<materia.component.extensions.DocumentKindContribution>
    return [PolicyDocumentKind()];
}

@:test function cncRouterProjectVariantCheckInspectAndEnvelopeValidation():Void {
  final projectPath = repoFile("machines/cnc-router/materia.project.hxon");
  final jobPath = repoFile("machines/cnc-router/jobs/mount-plate.job.hxon");

  // 1. Standalone machining-job check & inspect dispatched via ExtensionCatalog DocumentKindContribution
  final jobCheck = Json.parse(MateriaCli.execute(["check", jobPath]).unwrap()).unwrap();
  Expect.equal(jobCheck.field("kind")?.asText() ?? "", "machining-job");
  Expect.that(jobCheck.field("valid")?.asBool() == true);
  final jobInspect = Json.parse(MateriaCli.execute(["inspect", jobPath]).unwrap()).unwrap();
  Expect.equal(jobInspect.field("kind")?.asText() ?? "", "machining-job");
  Expect.equal(jobInspect.field("stock")?.field("material")?.asText() ?? "", "aluminum-6061-t6");

  // 2. Full project variant check: evaluates cnc-router.assembly.hxon (Pinned lockfile!),
  // validates mount-plate.job.hxon bindings + cutting envelope, with 0 OCCT handle leaks!
  final beforeCounts = CadKit.resourceCountsGetChecked();
  final checkRaw = MateriaCli.execute(["check", projectPath, "--variant", "mount-plate"]).unwrap();
  final checkJson = Json.parse(checkRaw).unwrap();
  Expect.equal(checkJson.field("kind")?.asText() ?? "", "project");
  Expect.equal(checkJson.field("projectKind")?.asText() ?? "", "documents");
  Expect.that(checkJson.field("valid")?.asBool() == true);
  Expect.equal(checkJson.field("variant")?.field("id")?.asText() ?? "", "mount-plate");
  final rootJson = checkJson.field("root");
  Expect.that(rootJson?.field("valid")?.asBool() == true);
  Expect.equal(rootJson?.field("result")?.field("lockfile")?.field("status")?.asText() ?? "", "pinned");
  final attachments = checkJson.field("attachments")?.asList() ?? [];
  Expect.equal(attachments.length, 1);
  Expect.equal(attachments[0].field("kind")?.asText() ?? "", "machining-job");
  Expect.that(attachments[0].field("valid")?.asBool() == true);

  // 3. Project variant inspect emits variants, root assembly, and attached machining-job metadata
  final inspectRaw = MateriaCli.execute(["inspect", projectPath, "--variant", "mount-plate"]).unwrap();
  final inspectJson = Json.parse(inspectRaw).unwrap();
  Expect.equal(inspectJson.field("kind")?.asText() ?? "", "project");
  Expect.equal(inspectJson.field("selectedVariant")?.field("id")?.asText() ?? "", "mount-plate");
  final variantsList = inspectJson.field("variants")?.asList() ?? [];
  Expect.equal(variantsList.length, 1);
  Expect.equal(variantsList[0].field("id")?.asText() ?? "", "mount-plate");
  Expect.equal(inspectJson.field("root")?.field("kind")?.asText() ?? "", "assembly");
  Expect.equal(inspectJson.field("root")?.field("inspection")?.field("summary")?.field("name")?.asText() ?? "",
    "Desktop CNC Router");
  final inspectedAttachments = inspectJson.field("attachments")?.asList() ?? [];
  Expect.equal(inspectedAttachments.length, 1);
  Expect.equal(inspectedAttachments[0].field("kind")?.asText() ?? "", "machining-job");
  Expect.equal(inspectedAttachments[0].field("inspection")?.field("label")?.asText() ?? "",
    "NEMA 23 Mount Plate Machining");

  // 4. Parametric envelope failure check: shrinking x_gantry.travel below 120mm cutting envelope fails cleanly!
  final shrunkRes = MateriaCli.execute([
    "check",
    projectPath,
    "--variant",
    "mount-plate",
    "--param",
    "x_gantry.travel=80mm"
  ]);
  Expect.that(shrunkRes.isErr());
  final shrunkErr = switch shrunkRes {
    case Err(msg): msg;
    case Ok(_): "";
  };
  final shrunkJson = Json.parse(shrunkErr).unwrap();
  Expect.that(shrunkJson.field("valid")?.asBool() == false);
  final shrunkAtts = shrunkJson.field("attachments")?.asList() ?? [];
  Expect.equal(shrunkAtts.length, 1);
  Expect.that(shrunkAtts[0].field("valid")?.asBool() == false);
  Expect.that(shrunkErr.contains("travel envelope exceeded"));

  // 5. Zero OCCT handle leaks across all project check / inspect / failure paths
  final afterCounts = CadKit.resourceCountsGetChecked();
  Expect.equal(afterCounts.get_shapeCount(), beforeCounts.get_shapeCount());
  Expect.equal(afterCounts.get_meshCount(), beforeCounts.get_meshCount());
  Expect.equal(afterCounts.get_operationCount(), beforeCounts.get_operationCount());

  // 6. Custom DocumentKindContribution plugs into CLI automatically without any custom CliDocumentHandler
  scoped var temp = TempDir.create().unwrap();
  final policyFile = temp.path.join("safety.policy.hxon");
  Files.writeText(policyFile, 'policy "Shop Safety" { version = 1 }').unwrap();
  final catalog = MateriaCli.withBuiltinHandlers().withExtension(PolicyExtension());
  Expect.that(catalog.has("test.policy"));
  final polCheck = Json.parse(MateriaCli.execute(["check", policyFile.toString()], catalog).unwrap()).unwrap();
  Expect.equal(polCheck.field("kind")?.asText() ?? "", "policy");
  Expect.that(polCheck.field("valid")?.asBool() == true);

  // 7. Unified priority-ordered handler resolution across built-in & custom DocumentKindContributions
  final xyzPath = repoFile("machines/xyz-stage/xyz-stage.assembly.hxon");
  final partPath = repoFile("machines/cnc-router/parts/nema-mount-plate.part.hxon");
  final sitePath = repoFile("aec/building/examples/plot-two-houses-warehouse.hxon");
  final buildingPath = repoFile("aec/arch/examples/stack.hxon");

  Expect.equal(MateriaCli.resolveHandler(xyzPath, "assembly", catalog)?.id() ?? "", "blueprint-assembly");
  Expect.equal(MateriaCli.resolveHandler(partPath, "part", catalog)?.id() ?? "", "part");
  Expect.equal(MateriaCli.resolveHandler(sitePath, "site", catalog)?.id() ?? "", "site");
  Expect.equal(MateriaCli.resolveHandler(buildingPath, "building", catalog)?.id() ?? "", "building");
  Expect.equal(MateriaCli.resolveHandler(jobPath, "machining-job", catalog)?.id() ?? "",
    "document-kind:machining-job");
  // Extension added AFTER withBuiltinHandlers still wins ahead of fallback BuildingCliHandler!
  Expect.equal(MateriaCli.resolveHandler(policyFile.toString(), null, catalog)?.id() ?? "", "document-kind:policy");

  // 8. Custom DocumentKindContribution works as a project variant attachment (check + inspect)
  final customProjPath = temp.path.join("custom.project.hxon");
  final customAsmPath = temp.path.join("xyz-stage.assembly.hxon");
  Files.writeText(customAsmPath, Files.readText(xyzPath).unwrap()).unwrap();
  final customProjSrc = 'project "Policy Cell" {\n'
    + '  version = 1\n'
    + '  root = #a1\n'
    + '  document "Stage" #a1 { kind = "assembly" source = "xyz-stage.assembly.hxon" }\n'
    + '  document "Safety Policy" #pol1 { kind = "policy" source = "safety.policy.hxon" }\n'
    + '  variant "guarded" {\n'
    + '    label = "Guarded Stage"\n'
    + '    root = #a1\n'
    + '    documents = [#pol1]\n'
    + '    summary = "XYZ stage with custom policy attachment."\n'
    + '  }\n'
    + '}\n';
  Files.writeText(customProjPath, customProjSrc).unwrap();
  final customCheck =
    Json.parse(MateriaCli.execute(["check", customProjPath.toString(), "--variant", "guarded"], catalog).unwrap())
    .unwrap();
  Expect.that(customCheck.field("valid")?.asBool() == true);
  final customAtts = customCheck.field("attachments")?.asList() ?? [];
  Expect.equal(customAtts.length, 1);
  Expect.equal(customAtts[0].field("kind")?.asText() ?? "", "policy");
  Expect.equal(customAtts[0].field("summary")?.field("assembly")?.asText() ?? "", "XYZ Stage");
  final customInspect =
    Json.parse(MateriaCli.execute(["inspect", customProjPath.toString(), "--variant", "guarded"], catalog).unwrap())
    .unwrap();
  Expect.equal(customInspect.field("attachments")?.at(0)?.field("inspection")?.field("kind")?.asText() ?? "",
    "policy");

  // 9. MachiningJobExtension produces a structured MachiningJobAttachment capability
  final jobContrib = catalog.resolveDocumentKind("machining-job", jobPath, "machiningJob");
  Expect.that(jobContrib != null);
  final jobSource = Files.readText(jobPath).unwrap();
  final builtPayload = jobContrib?.buildAttachmentPayload(jobPath, jobSource, null)?.unwrap();
  final jobAttachment = builtPayload as? materia.jobs.MachiningJobExtension.MachiningJobAttachment;
  Expect.that(jobAttachment != null);
  Expect.equal(jobAttachment?.label ?? "", "NEMA 23 Mount Plate Machining");
  Expect.equal(jobAttachment?.stock?.material ?? "", "aluminum-6061-t6");
  Expect.equal(jobAttachment?.tools?.length ?? 0, 2);
  Expect.equal(jobAttachment?.axes?.length ?? 0, 3);
  Expect.equal(jobAttachment?.operations?.length ?? 0, 4);
}

@:test function printAndWireCutJobVariantsCheckInspectAndEnvelopeRejection():Void {
  final cncProject = repoFile("machines/cnc-router/materia.project.hxon");
  final printerProject = repoFile("machines/printer/materia.project.hxon");
  final printerJob = repoFile("machines/printer/jobs/calibration-cube.job.hxon");
  final foamProject = repoFile("machines/foam-cutter/materia.project.hxon");
  final foamJob = repoFile("machines/foam-cutter/jobs/airfoil-cut.job.hxon");

  final beforeCounts = CadKit.resourceCountsGetChecked();

  // 1. Standalone check & inspect disambiguate shared .job.hxon suffix by root block kind!
  final printCheck = Json.parse(MateriaCli.execute(["check", printerJob]).unwrap()).unwrap();
  Expect.equal(printCheck.field("kind")?.asText() ?? "", "print-job");
  Expect.that(printCheck.field("valid")?.asBool() == true);
  final printInspect = Json.parse(MateriaCli.execute(["inspect", printerJob]).unwrap()).unwrap();
  Expect.equal(printInspect.field("kind")?.asText() ?? "", "print-job");
  Expect.equal(printInspect.field("filament")?.field("material")?.asText() ?? "", "pla");

  final wireCheck = Json.parse(MateriaCli.execute(["check", foamJob]).unwrap()).unwrap();
  Expect.equal(wireCheck.field("kind")?.asText() ?? "", "wirecut-job");
  Expect.that(wireCheck.field("valid")?.asBool() == true);
  final wireInspect = Json.parse(MateriaCli.execute(["inspect", foamJob]).unwrap()).unwrap();
  Expect.equal(wireInspect.field("kind")?.asText() ?? "", "wirecut-job");
  Expect.equal(wireInspect.field("stock")?.field("material")?.asText() ?? "", "eps-foam-20");

  // 2. Default variant check & inspect on all 3 ADR-006 machine projects (lockfiles stay Pinned!)
  for (entry in [
    {path: cncProject, variantId: "mount-plate", kind: "machining-job", asmName: "Desktop CNC Router"},
    {path: printerProject, variantId: "calibration-cube", kind: "print-job", asmName: "Enclosed CoreXY 3D Printer"},
    {path: foamProject, variantId: "airfoil-cut", kind: "wirecut-job", asmName: "4-Axis Hot-Wire Foam Cutter"}
  ]) {
    final checked = Json.parse(MateriaCli.execute(["check", entry.path]).unwrap()).unwrap();
    Expect.equal(checked.field("kind")?.asText() ?? "", "project");
    Expect.that(checked.field("valid")?.asBool() == true);
    Expect.equal(checked.field("variant")?.field("id")?.asText() ?? "", entry.variantId);
    Expect.equal(checked.field("root")?.field("result")?.field("lockfile")?.field("status")?.asText() ?? "",
      "pinned");
    final atts = checked.field("attachments")?.asList() ?? [];
    Expect.equal(atts.length, 1);
    Expect.equal(atts[0].field("kind")?.asText() ?? "", entry.kind);
    Expect.that(atts[0].field("valid")?.asBool() == true);

    final inspected = Json.parse(MateriaCli.execute(["inspect", entry.path]).unwrap()).unwrap();
    Expect.equal(inspected.field("selectedVariant")?.field("id")?.asText() ?? "", entry.variantId);
    Expect.equal(inspected.field("root")?.field("inspection")?.field("summary")?.field("name")?.asText() ?? "",
      entry.asmName);
    final insAtts = inspected.field("attachments")?.asList() ?? [];
    Expect.equal(insAtts.length, 1);
    Expect.equal(insAtts[0].field("kind")?.asText() ?? "", entry.kind);
  }

  // 3. Print job envelope rejection: shrinking gantry.spanX below cube width fails cleanly!
  final shrunkPrinter = MateriaCli.execute([
    "check",
    printerProject,
    "--variant",
    "calibration-cube",
    "--param",
    "gantry.spanX=15mm"
  ]);
  Expect.that(shrunkPrinter.isErr());
  final shrunkPrinterErr = switch shrunkPrinter {
    case Err(msg): msg;
    case Ok(_): "";
  };
  Expect.that(shrunkPrinterErr.contains("travel envelope exceeded"));

  // Standalone out-of-bed print job rejected!
  scoped var temp = TempDir.create().unwrap();
  final badPrintPath = temp.path.join("oversized.print.hxon");
  final badPrintSrc = Files.readText(printerJob).unwrap().replace("x = 20mm", "x = 500mm");
  Files.writeText(badPrintPath, badPrintSrc).unwrap();
  final badPrintRes = MateriaCli.execute(["check", badPrintPath.toString()]);
  Expect.that(badPrintRes.isErr());
  final badPrintErr = switch badPrintRes {
    case Err(msg): msg;
    case Ok(_): "";
  };
  Expect.that(badPrintErr.contains("exceeds bed X build volume"));

  // 4. Wire-cut job envelope rejection: shrinking stage_x.travel and bow.wireSpanMm fail cleanly!
  final shrunkTower = MateriaCli.execute([
    "check",
    foamProject,
    "--variant",
    "airfoil-cut",
    "--param",
    "stage_x.travel=150mm"
  ]);
  Expect.that(shrunkTower.isErr());
  final shrunkTowerErr = switch shrunkTower {
    case Err(msg): msg;
    case Ok(_): "";
  };
  Expect.that(shrunkTowerErr.contains("travel envelope exceeded"));

  final shrunkBow = MateriaCli.execute([
    "check",
    foamProject,
    "--variant",
    "airfoil-cut",
    "--param",
    "bow.wireSpanMm=400mm"
  ]);
  Expect.that(shrunkBow.isErr());
  final shrunkBowErr = switch shrunkBow {
    case Err(msg): msg;
    case Ok(_): "";
  };
  Expect.that(shrunkBowErr.contains("Wire span exceeded"));

  // Standalone out-of-stock wire waypoint rejected!
  final badWirePath = temp.path.join("oversized.wirecut.hxon");
  final badWireSrc = Files.readText(foamJob).unwrap().replace("left = [290mm, 60mm]", "left = [420mm, 60mm]");
  Files.writeText(badWirePath, badWireSrc).unwrap();
  final badWireRes = MateriaCli.execute(["check", badWirePath.toString()]);
  Expect.that(badWireRes.isErr());
  final badWireErr = switch badWireRes {
    case Err(msg): msg;
    case Ok(_): "";
  };
  Expect.that(badWireErr.contains("exceeds foam stock X"));

  // 5. Typed PrintJobAttachment & WireCutJobAttachment payloads via ExtensionCatalog
  final catalog = materia.extensions.MateriaExtensions.createBuiltin();
  final printContrib = catalog.resolveDocumentKind("print-job", printerJob, "printJob");
  Expect.that(printContrib != null);
  final printPayload = printContrib?.buildAttachmentPayload(printerJob, Files.readText(printerJob).unwrap(), null)
    ?.unwrap();
  final printAtt = printPayload as? materia.jobs.PrintJobExtension.PrintJobAttachment;
  Expect.that(printAtt != null);
  Expect.equal(printAtt?.label ?? "", "20mm Calibration Cube");
  Expect.equal(printAtt?.regions?.length ?? 0, 1);

  final wireContrib = catalog.resolveDocumentKind("wirecut-job", foamJob, "wireCutJob");
  Expect.that(wireContrib != null);
  final wirePayload = wireContrib?.buildAttachmentPayload(foamJob, Files.readText(foamJob).unwrap(), null)?.unwrap();
  final wireAtt = wirePayload as? materia.jobs.WireCutJobExtension.WireCutJobAttachment;
  Expect.that(wireAtt != null);
  Expect.equal(wireAtt?.label ?? "", "Tapered Airfoil Wing Core");
  Expect.equal(wireAtt?.cuts?.length ?? 0, 1);
  final firstCut = wireAtt != null && wireAtt.cuts.length > 0 ? wireAtt.cuts[0] : null;
  Expect.equal(firstCut?.waypoints?.length ?? 0, 9);

  // 6. Zero OCCT handle leaks across all 3 machine checks/inspects & failure paths
  final afterCounts = CadKit.resourceCountsGetChecked();
  Expect.equal(afterCounts.get_shapeCount(), beforeCounts.get_shapeCount());
  Expect.equal(afterCounts.get_meshCount(), beforeCounts.get_meshCount());
  Expect.equal(afterCounts.get_operationCount(), beforeCounts.get_operationCount());
}

@:test function roboticMissionAndPressBrakeJobVariantsCheckInspectAndRejection():Void {
  final welderProject = repoFile("machines/robot-welder/materia.project.hxon");
  final welderJob = repoFile("machines/robot-welder/jobs/seam-weld.job.hxon");
  final driverProject = repoFile("machines/robot-screwdriver/materia.project.hxon");
  final gantryProject = repoFile("machines/gantry-picker/materia.project.hxon");
  final gantryJob = repoFile("machines/gantry-picker/jobs/bin-pick.job.hxon");
  final pickingProject = repoFile("machines/picking-station/materia.project.hxon");
  final mobileProject = repoFile("machines/mobile-base/materia.project.hxon");
  final tendingProject = repoFile("machines/machine-tending/materia.project.hxon");
  final pressProject = repoFile("machines/press-brake/materia.project.hxon");
  final pressJob = repoFile("machines/press-brake/jobs/u-channel.job.hxon");

  final beforeCounts = CadKit.resourceCountsGetChecked();

  // 1. Standalone check & inspect disambiguate shared .job.hxon suffix by root block kind!
  final missionCheck = Json.parse(MateriaCli.execute(["check", welderJob]).unwrap()).unwrap();
  Expect.equal(missionCheck.field("kind")?.asText() ?? "", "robot-mission");
  Expect.that(missionCheck.field("valid")?.asBool() == true);
  final missionInspect = Json.parse(MateriaCli.execute(["inspect", welderJob]).unwrap()).unwrap();
  Expect.equal(missionInspect.field("kind")?.asText() ?? "", "robot-mission");
  Expect.equal(missionInspect.field("tool")?.field("mode")?.asText() ?? "", "welder");

  final pressCheck = Json.parse(MateriaCli.execute(["check", pressJob]).unwrap()).unwrap();
  Expect.equal(pressCheck.field("kind")?.asText() ?? "", "press-brake-job");
  Expect.that(pressCheck.field("valid")?.asBool() == true);
  final pressInspect = Json.parse(MateriaCli.execute(["inspect", pressJob]).unwrap()).unwrap();
  Expect.equal(pressInspect.field("kind")?.asText() ?? "", "press-brake-job");
  Expect.equal(pressInspect.field("sheet")?.field("material")?.asText() ?? "", "steel.mild");
  Expect.that((pressInspect.field("envelope")?.field("max_tonnage_t")?.asNumber() ?? 0.0) > 5.0);

  // 2. Default variant check & inspect on all 7 ADR-006 robotic & press-brake machine projects (lockfiles Pinned!)
  for (entry in [
    {
      path: welderProject,
      variantId: "seam-weld",
      kind: "robot-mission",
      asmName: "6-Axis MIG Robot Welding Cell"
    },
    {
      path: driverProject,
      variantId: "fastener-grid",
      kind: "robot-mission",
      asmName: "Robotic Auto-Feed Screwdriving Cell"
    },
    {path: gantryProject, variantId: "bin-pick", kind: "robot-mission", asmName: "Gantry Picker"},
    {
      path: pickingProject,
      variantId: "tray-sort",
      kind: "robot-mission",
      asmName: "Robotic Bin-Picking Station"
    },
    {
      path: mobileProject,
      variantId: "aisle-patrol",
      kind: "robot-mission",
      asmName: "Differential-Drive Mobile Robot"
    },
    {
      path: tendingProject,
      variantId: "cnc-tend",
      kind: "robot-mission",
      asmName: "Multi-Machine CNC Tending Cell"
    },
    {
      path: pressProject,
      variantId: "u-channel",
      kind: "press-brake-job",
      asmName: "Hydraulic Servo Press Brake"
    }
  ]) {
    final checked = Json.parse(MateriaCli.execute(["check", entry.path]).unwrap()).unwrap();
    Expect.equal(checked.field("kind")?.asText() ?? "", "project");
    Expect.that(checked.field("valid")?.asBool() == true);
    Expect.equal(checked.field("variant")?.field("id")?.asText() ?? "", entry.variantId);
    Expect.equal(checked.field("root")?.field("result")?.field("lockfile")?.field("status")?.asText() ?? "",
      "pinned");
    final atts = checked.field("attachments")?.asList() ?? [];
    Expect.equal(atts.length, 1);
    Expect.equal(atts[0].field("kind")?.asText() ?? "", entry.kind);
    Expect.that(atts[0].field("valid")?.asBool() == true);

    final inspected = Json.parse(MateriaCli.execute(["inspect", entry.path]).unwrap()).unwrap();
    Expect.equal(inspected.field("selectedVariant")?.field("id")?.asText() ?? "", entry.variantId);
    Expect.equal(inspected.field("root")?.field("inspection")?.field("summary")?.field("name")?.asText() ?? "",
      entry.asmName);
    final insAtts = inspected.field("attachments")?.asList() ?? [];
    Expect.equal(insAtts.length, 1);
    Expect.equal(insAtts[0].field("kind")?.asText() ?? "", entry.kind);
  }

  // 3. Out-of-envelope / over-torque / over-tonnage rejection checks!
  final shrunkReach = MateriaCli.execute([
    "check",
    welderProject,
    "--variant",
    "seam-weld",
    "--param",
    "robot_unit.reach_mm=150mm"
  ]);
  Expect.that(shrunkReach.isErr());
  final shrunkReachErr = switch shrunkReach {
    case Err(msg): msg;
    case Ok(_): "";
  };
  Expect.that(shrunkReachErr.contains("reach envelope exceeded"));

  final lowTorque = MateriaCli.execute([
    "check",
    driverProject,
    "--variant",
    "fastener-grid",
    "--param",
    "screwdriver.maxTorqueNm=1.5Nm"
  ]);
  Expect.that(lowTorque.isErr());
  final lowTorqueErr = switch lowTorque {
    case Err(msg): msg;
    case Ok(_): "";
  };
  Expect.that(lowTorqueErr.contains("maxTorqueNm"));

  final shrunkGantry = MateriaCli.execute([
    "check",
    gantryProject,
    "--variant",
    "bin-pick",
    "--param",
    "x_stage.travel=100mm"
  ]);
  Expect.that(shrunkGantry.isErr());
  final shrunkGantryErr = switch shrunkGantry {
    case Err(msg): msg;
    case Ok(_): "";
  };
  Expect.that(shrunkGantryErr.contains("travel envelope exceeded"));

  final lowTonnage = MateriaCli.execute([
    "check",
    pressProject,
    "--variant",
    "u-channel",
    "--param",
    "press_ram.tonnageT=10"
  ]);
  Expect.that(lowTonnage.isErr());
  final lowTonnageErr = switch lowTonnage {
    case Err(msg): msg;
    case Ok(_): "";
  };
  Expect.that(lowTonnageErr.contains("exceeds press #press_ram capacity"));

  final lowStroke = MateriaCli.execute([
    "check",
    pressProject,
    "--variant",
    "u-channel",
    "--param",
    "press_ram.strokeMm=65mm"
  ]);
  Expect.that(lowStroke.isErr());
  final lowStrokeErr = switch lowStroke {
    case Err(msg): msg;
    case Ok(_): "";
  };
  Expect.that(lowStrokeErr.contains("exceeds press #press_ram strokeMm"));

  final narrowBed = MateriaCli.execute([
    "check",
    pressProject,
    "--variant",
    "u-channel",
    "--param",
    "bend_width=650mm"
  ]);
  Expect.that(narrowBed.isErr());
  final narrowBedErr = switch narrowBed {
    case Err(msg): msg;
    case Ok(_): "";
  };
  Expect.that(narrowBedErr.contains("exceeds press #press_ram bendWidthMm"));

  // Standalone out-of-workspace mission & invalid V-die press-brake job rejected!
  scoped var temp = TempDir.create().unwrap();
  final badMissionPath = temp.path.join("out-of-bounds.mission.hxon");
  final badMissionSrc = Files.readText(gantryJob).unwrap().replace("pose = [-220mm, -140mm, 80mm]",
    "pose = [-900mm, -140mm, 80mm]");
  Files.writeText(badMissionPath, badMissionSrc).unwrap();
  final badMissionRes = MateriaCli.execute(["check", badMissionPath.toString()]);
  Expect.that(badMissionRes.isErr());
  final badMissionErr = switch badMissionRes {
    case Err(msg): msg;
    case Ok(_): "";
  };
  Expect.that(badMissionErr.contains("exceeds workspace X bounds"));

  final badPressPath = temp.path.join("narrow-die.bend.hxon");
  final badPressSrc = Files.readText(pressJob).unwrap().replace("v_die_opening = 16mm", "v_die_opening = 4mm");
  Files.writeText(badPressPath, badPressSrc).unwrap();
  final badPressRes = MateriaCli.execute(["check", badPressPath.toString()]);
  Expect.that(badPressRes.isErr());
  final badPressErr = switch badPressRes {
    case Err(msg): msg;
    case Ok(_): "";
  };
  Expect.that(badPressErr.contains("narrower than 4x sheet thickness"));

  // 4. Typed MissionJobAttachment & PressBrakeJobAttachment payloads via ExtensionCatalog
  final catalog = materia.extensions.MateriaExtensions.createBuiltin();
  final missionContrib = catalog.resolveDocumentKind("robot-mission", gantryJob, "robotMission");
  Expect.that(missionContrib != null);
  final missionPayload = missionContrib?.buildAttachmentPayload(gantryJob, Files.readText(gantryJob).unwrap(), null)
    ?.unwrap();
  final missionAtt = missionPayload as? materia.jobs.MissionJobExtension.MissionJobAttachment;
  Expect.that(missionAtt != null);
  Expect.equal(missionAtt?.label ?? "", "Gantry Bin Pick-and-Place Cycle");
  Expect.equal(missionAtt?.tool?.mode ?? "", "gripper");
  Expect.equal(missionAtt?.joints?.length ?? 0, 3);
  Expect.equal(missionAtt?.steps?.length ?? 0, 6);

  final pressContrib = catalog.resolveDocumentKind("press-brake-job", pressJob, "pressBrakeJob");
  Expect.that(pressContrib != null);
  final pressPayload = pressContrib?.buildAttachmentPayload(pressJob, Files.readText(pressJob).unwrap(), null)
    ?.unwrap();
  final pressAtt = pressPayload as? materia.jobs.PressBrakeJobExtension.PressBrakeJobAttachment;
  Expect.that(pressAtt != null);
  Expect.equal(pressAtt?.label ?? "", "90-Deg Mild Steel U-Channel");
  Expect.equal(pressAtt?.bends?.length ?? 0, 2);
  Expect.that((pressAtt?.maxTonnageT ?? 0.0) > 10.0 && (pressAtt?.maxTonnageT ?? 99.0) < 15.0);
  Expect.near(pressAtt?.maxStrokeMm ?? 0.0, 70.0, 1e-3);

  // 5. Zero OCCT handle leaks across all 7 machine checks/inspects & failure paths
  final afterCounts = CadKit.resourceCountsGetChecked();
  Expect.equal(afterCounts.get_shapeCount(), beforeCounts.get_shapeCount());
  Expect.equal(afterCounts.get_meshCount(), beforeCounts.get_meshCount());
  Expect.equal(afterCounts.get_operationCount(), beforeCounts.get_operationCount());
}

@:test function blueprintDrawingAnnotationsWave2():Void {
  final beforeCounts = CadKit.resourceCountsGetChecked();
  final directory = TempDir.create().unwrap();
  defer directory.dispose();
  final session = McpSession();
  defer session.dispose();
  final server = session.protocol();

  final targets = [
    {slug: "cnc-router", path: repoFile("machines/cnc-router/cnc-router.assembly.hxon"), expectCbore: true},
    {slug: "xyz-stage", path: repoFile("machines/xyz-stage/xyz-stage.assembly.hxon"), expectCbore: false},
    {
      slug: "picking-station",
      path: repoFile("machines/picking-station/picking-station.assembly.hxon"),
      expectCbore: false
    }
  ];

  for (t in targets) {
    final svgPath = '${directory.path}/${t.slug}.drawing.svg';
    final dxfPath = '${directory.path}/${t.slug}.drawing.dxf';
    final pdfPath = '${directory.path}/${t.slug}.drawing.pdf';

    _ = call(server, "blueprint.export",
      '{"path":${jsonText(t.path)},"format":"drawing_svg","outputPath":${jsonText(svgPath)}}');
    _ = call(server, "blueprint.export",
      '{"path":${jsonText(t.path)},"format":"drawing_dxf","outputPath":${jsonText(dxfPath)}}');
    _ = call(server, "blueprint.export",
      '{"path":${jsonText(t.path)},"format":"drawing_pdf","outputPath":${jsonText(pdfPath)}}');

    final svg = Files.readText(svgPath).unwrap();
    final dxf = Files.readText(dxfPath).unwrap();
    final pdf = Files.read(pdfPath).unwrap();

    final centermarks = svg.split('data-style="centermark"').length - 1;
    final calloutLabels = svg.split('data-style="callout-label"').length - 1;
    final circles = svg.split("<circle ").length - 1;
    final arcs = svg.split('<path d="M ').length - 1;

    Expect.that(svg.contains('<g class="dimensions">'), '${t.slug} SVG has dimensions group');
    Expect.that(svg.contains('<g class="centerlines">') && centermarks > 0,
      '${t.slug} SVG emits centermarks (got $centermarks)');
    Expect.that(svg.contains('<g class="callouts">') && calloutLabels > 0,
      '${t.slug} SVG emits hole callouts (got $calloutLabels)');
    Expect.that(circles > 0 || arcs > 0, '${t.slug} SVG retains native B-Rep circles/arcs');
    Expect.that(dxf.contains("CENTER") && dxf.contains("DIMENSION") && dxf.contains("CALLOUTS")
      && dxf.contains("EOF"), '${t.slug} DXF contains CENTER, DIMENSION, CALLOUTS layers');
    Expect.that(pdf.length > 2000 && pdf.sub(0, 7).toString() == "%PDF-1.",
      '${t.slug} PDF is valid PDF/A-2b (${pdf.length} B)');
    if (t.expectCbore) {
      Expect.that(svg.contains("⌴ Ø9.5 ↧5.4"), '${t.slug} SVG emits NEMA 23 counterbore callout');
      Expect.that(dxf.contains("CBORE %%C9.5 DP 5.4"), '${t.slug} DXF emits R12 counterbore callout');
    }
    println('MCP Wave 2 ${t.slug}: centermarks=$centermarks, callouts=$calloutLabels, '
      + 'circles=$circles, arcs=$arcs, SVG=${svg.byteLength()} B, DXF=${dxf.byteLength()} B, PDF=${pdf.length} B');
  }

  final afterCounts = CadKit.resourceCountsGetChecked();
  Expect.equal(afterCounts.get_shapeCount(), beforeCounts.get_shapeCount());
  Expect.equal(afterCounts.get_meshCount(), beforeCounts.get_meshCount());
  Expect.equal(afterCounts.get_operationCount(), beforeCounts.get_operationCount());
}

@:test function shadedPngRenderPartAndAssembly():Void {
  final beforeCounts = CadKit.resourceCountsGetChecked();
  final directory = TempDir.create().unwrap();
  defer directory.dispose();
  final dir = directory.path.toString();

  function assertPngFile(path:String, expectedW:Int, expectedH:Int):Int {
    final bytes = Files.read(path).unwrap();
    Expect.that(bytes.length > 64, 'PNG "$path" should be non-empty');
    Expect.equal(bytes.get(0), 0x89);
    Expect.equal(bytes.get(1), 0x50);
    Expect.equal(bytes.get(2), 0x4E);
    Expect.equal(bytes.get(3), 0x47);
    final w = ((bytes.get(16) & 0xFF) << 24) | ((bytes.get(17) & 0xFF) << 16)
      | ((bytes.get(18) & 0xFF) << 8) | (bytes.get(19) & 0xFF);
    final h = ((bytes.get(20) & 0xFF) << 24) | ((bytes.get(21) & 0xFF) << 16)
      | ((bytes.get(22) & 0xFF) << 8) | (bytes.get(23) & 0xFF);
    Expect.equal(w, expectedW);
    Expect.equal(h, expectedH);
    Expect.that(bytes.length < expectedW * expectedH * 4, 'PNG "$path" should be zlib-compressed');
    return bytes.length;
  }

  // 1. CLI `render` on a multi-body .part.hxon -> 4-view shaded PNG with section cut.
  final partPath = '$dir/enclosure.part.hxon';
  final partSource = DirectModelingMcpTests.ENCLOSURE;
  Files.writeAtomicText(partPath, partSource).unwrap();

  final partPng = '$dir/enclosure.preview.png';
  final cliPartOut = Json.parse(MateriaCli.execute([
    "render",
    partPath,
    "--out",
    partPng,
    "--width",
    "320",
    "--height",
    "240",
    "--section-axis",
    "y"
  ]).unwrap()).unwrap();
  Expect.equal(cliPartOut.field("kind")?.asText() ?? "", "part");
  Expect.equal(cliPartOut.field("path")?.asText() ?? "", partPng);
  Expect.equal(cliPartOut.field("format")?.asText() ?? "", "png");
  Expect.equal(cliPartOut.field("width")?.asInteger()?.toInt() ?? 0, 320);
  Expect.equal(cliPartOut.field("height")?.asInteger()?.toInt() ?? 0, 240);
  Expect.that((cliPartOut.field("triangleCount")?.asInteger()?.toInt() ?? 0) > 0);
  Expect.equal(cliPartOut.field("bodyCount")?.asInteger()?.toInt() ?? 0, 2);
  Expect.equal((cliPartOut.field("views")?.asList() ?? []).length, 4);
  final partBytes = assertPngFile(partPng, 320, 240);
  Expect.equal(cliPartOut.field("byteSize")?.asInteger()?.toInt() ?? 0, partBytes);

  // 2. MCP `cad.export` `format: "png_views"` with custom orbit camera and dark theme.
  final session = McpSession();
  defer session.dispose();
  final server = session.protocol();
  final customPng = '$dir/housing.custom.png';
  final mcpPart = call(server, "cad.export",
    '{"source":${jsonText(partSource)},"format":"png_views","outputPath":${jsonText(customPng)},'
    + '"width":240,"height":180,"azimuthDeg":40,"elevationDeg":25,"background":"dark"}');
  final customBytes = assertPngFile(customPng, 240, 180);
  Expect.equal(mcpPart.field("byteSize")?.asInteger()?.toInt() ?? 0, customBytes);

  // 3. CLI `render` on an ADR-006 `.assembly.hxon` machine (xyz-stage).
  final xyzPath = repoFile("machines/xyz-stage/xyz-stage.assembly.hxon");
  final asmCliPng = '$dir/xyz-stage.cli.png';
  final cliAsmOut = Json.parse(MateriaCli.execute([
    "render",
    xyzPath,
    "--out",
    asmCliPng,
    "--width",
    "320",
    "--height",
    "240",
    "--views",
    "front,iso"
  ]).unwrap()).unwrap();
  Expect.equal(cliAsmOut.field("kind")?.asText() ?? "", "assembly");
  Expect.equal(cliAsmOut.field("path")?.asText() ?? "", asmCliPng);
  Expect.equal(cliAsmOut.field("format")?.asText() ?? "", "png");
  Expect.equal(cliAsmOut.field("width")?.asInteger()?.toInt() ?? 0, 320);
  Expect.equal(cliAsmOut.field("height")?.asInteger()?.toInt() ?? 0, 240);
  Expect.equal((cliAsmOut.field("views")?.asList() ?? []).length, 2);
  Expect.that((cliAsmOut.field("triangleCount")?.asInteger()?.toInt() ?? 0) > 0);
  Expect.that((cliAsmOut.field("bodyCount")?.asInteger()?.toInt() ?? 0) > 1);
  Expect.that((cliAsmOut.field("assembly")?.asText() ?? "") != "");
  Expect.that((cliAsmOut.field("occurrenceCount")?.asInteger()?.toInt() ?? 0) > 0);
  final asmCliBytes = assertPngFile(asmCliPng, 320, 240);
  Expect.equal(cliAsmOut.field("byteSize")?.asInteger()?.toInt() ?? 0, asmCliBytes);

  // 4. MCP `blueprint.export` `format: "render_png"` with section cut, dark backdrop, and explicit GPU backend.
  final asmMcpPng = '$dir/xyz-stage.mcp.png';
  final mcpAsm = call(server, "blueprint.export",
    '{"path":${jsonText(xyzPath)},"format":"render_png","outputPath":${jsonText(asmMcpPng)},'
    + '"width":280,"height":210,"sectionAxis":"y","background":"dark","backend":"gpu"}');
  Expect.equal(mcpAsm.field("format")?.asText() ?? "", "render_png");
  Expect.that((mcpAsm.field("triangleCount")?.asInteger()?.toInt() ?? 0) > 0);
  Expect.that((mcpAsm.field("bodyCount")?.asInteger()?.toInt() ?? 0) > 1);
  final asmMcpBytes = assertPngFile(asmMcpPng, 280, 210);
  Expect.equal(mcpAsm.field("byteSize")?.asInteger()?.toInt() ?? 0, asmMcpBytes);

  // 4b. Explicit CPU fallback backend also produces a valid compressed PNG.
  final asmCpuPng = '$dir/xyz-stage.cpu.png';
  final cpuAsm = call(server, "blueprint.export",
    '{"path":${jsonText(xyzPath)},"format":"render_png","outputPath":${jsonText(asmCpuPng)},'
    + '"width":240,"height":180,"backend":"cpu"}');
  final asmCpuBytes = assertPngFile(asmCpuPng, 240, 180);
  Expect.equal(cpuAsm.field("byteSize")?.asInteger()?.toInt() ?? 0, asmCpuBytes);

  // 5. Zero OCCT handle leaks across all part & assembly shaded PNG renders.
  final afterCounts = CadKit.resourceCountsGetChecked();
  Expect.equal(afterCounts.get_shapeCount(), beforeCounts.get_shapeCount());
  Expect.equal(afterCounts.get_meshCount(), beforeCounts.get_meshCount());
  Expect.equal(afterCounts.get_operationCount(), beforeCounts.get_operationCount());
}

@:test function shadedPngRenderAecBuildingSiteAndMtrg():Void {
  final directory = TempDir.create().unwrap();
  defer directory.dispose();
  final dir = directory.path.toString();

  function assertPng(path:String, expectedW:Int, expectedH:Int):Int {
    final bytes = Files.read(path).unwrap();
    Expect.that(bytes.length > 64, 'PNG "$path" should be non-empty');
    Expect.equal(bytes.get(0), 0x89);
    Expect.equal(bytes.get(1), 0x50);
    Expect.equal(bytes.get(2), 0x4E);
    Expect.equal(bytes.get(3), 0x47);
    final w = ((bytes.get(16) & 0xFF) << 24) | ((bytes.get(17) & 0xFF) << 16)
      | ((bytes.get(18) & 0xFF) << 8) | (bytes.get(19) & 0xFF);
    final h = ((bytes.get(20) & 0xFF) << 24) | ((bytes.get(21) & 0xFF) << 16)
      | ((bytes.get(22) & 0xFF) << 8) | (bytes.get(23) & 0xFF);
    Expect.equal(w, expectedW);
    Expect.equal(h, expectedH);
    Expect.that(bytes.length < expectedW * expectedH * 4, 'PNG "$path" should be zlib-compressed');
    return bytes.length;
  }

  // 1. CLI `render` on a building `.hxon` with perspective + workplane grid + GPU backend.
  final housePath = repoFile("aec/arch/examples/house.hxon");
  final housePng = '$dir/house.preview.png';
  final cliHouse = Json.parse(MateriaCli.execute([
    "render",
    housePath,
    "--out",
    housePng,
    "--width",
    "320",
    "--height",
    "240",
    "--views",
    "front,iso",
    "--perspective",
    "--grid",
    "--backend",
    "gpu"
  ]).unwrap()).unwrap();
  Expect.equal(cliHouse.field("kind")?.asText() ?? "", "building");
  Expect.equal(cliHouse.field("path")?.asText() ?? "", housePng);
  Expect.equal(cliHouse.field("format")?.asText() ?? "", "png");
  Expect.equal(cliHouse.field("width")?.asInteger()?.toInt() ?? 0, 320);
  Expect.equal(cliHouse.field("height")?.asInteger()?.toInt() ?? 0, 240);
  Expect.equal((cliHouse.field("views")?.asList() ?? []).length, 2);
  Expect.that((cliHouse.field("triangleCount")?.asInteger()?.toInt() ?? 0) > 100);
  Expect.that((cliHouse.field("bodyCount")?.asInteger()?.toInt() ?? 0) > 5);
  Expect.that((cliHouse.field("targetId")?.asText() ?? "") != "");
  Expect.that((cliHouse.field("targetLabel")?.asText() ?? "") != "");
  final houseBytes = assertPng(housePng, 320, 240);
  Expect.equal(cliHouse.field("byteSize")?.asInteger()?.toInt() ?? 0, houseBytes);

  // 2. MCP `aec.render` on a multi-building `Site` `.hxon` (3 buildings + terrain/pads) keeps its wire schema.
  final session = McpSession();
  defer session.dispose();
  final server = session.protocol();
  final sitePath = repoFile("aec/building/examples/plot-two-houses-warehouse.hxon");
  final sitePng = '$dir/estate.preview.png';
  final mcpSite = call(server, "aec.render",
    '{"path":${jsonText(sitePath)},"output_path":${jsonText(sitePng)},'
    + '"width":320,"height":240,"azimuth_deg":35,"elevation_deg":30,"perspective":true,"backend":"gpu"}');
  Expect.equal(mcpSite.field("kind")?.asText() ?? "", "site");
  Expect.that((mcpSite.field("triangle_count")?.asInteger()?.toInt() ?? 0) > 200);
  Expect.that((mcpSite.field("body_count")?.asInteger()?.toInt() ?? 0) > 20);
  final siteBytes = assertPng(sitePng, 320, 240);
  Expect.equal(mcpSite.field("byte_size")?.asInteger()?.toInt() ?? 0, siteBytes);

  // 2b. CLI `render` on a multi-building `Site` `.hxon` emits unified camelCase fields.
  final siteCliPng = '$dir/estate.cli.png';
  final cliSite = Json.parse(MateriaCli.execute([
    "render",
    sitePath,
    "--out",
    siteCliPng,
    "--width",
    "320",
    "--height",
    "240",
    "--azimuth",
    "35",
    "--elevation",
    "30",
    "--perspective",
    "--backend",
    "gpu"
  ]).unwrap()).unwrap();
  Expect.equal(cliSite.field("kind")?.asText() ?? "", "site");
  Expect.equal(cliSite.field("path")?.asText() ?? "", siteCliPng);
  Expect.equal(cliSite.field("format")?.asText() ?? "", "png");
  Expect.equal(cliSite.field("width")?.asInteger()?.toInt() ?? 0, 320);
  Expect.equal(cliSite.field("height")?.asInteger()?.toInt() ?? 0, 240);
  Expect.equal((cliSite.field("views")?.asList() ?? []).length, 1);
  Expect.that((cliSite.field("triangleCount")?.asInteger()?.toInt() ?? 0) > 200);
  Expect.that((cliSite.field("bodyCount")?.asInteger()?.toInt() ?? 0) > 20);
  Expect.that((cliSite.field("targetId")?.asText() ?? "") != "");
  Expect.that((cliSite.field("targetLabel")?.asText() ?? "") != "");
  final siteCliBytes = assertPng(siteCliPng, 320, 240);
  Expect.equal(cliSite.field("byteSize")?.asInteger()?.toInt() ?? 0, siteCliBytes);

  // 3. CLI `render` on a `.mtrg` `SceneArtifact` file.
  final mtrgPath = '$dir/cube.mtrg';
  final pts = [
    [-20.0, -20.0, 0.0],
    [20.0, -20.0, 0.0],
    [20.0, 20.0, 0.0],
    [-20.0, 20.0, 0.0],
    [-20.0, -20.0, 30.0],
    [20.0, -20.0, 30.0],
    [20.0, 20.0, 30.0],
    [-20.0, 20.0, 30.0]
  ];
  final verts = Bytes.alloc(8 * 24);
  final norms = Bytes.alloc(8 * 24);
  for (i in 0...8) {
    final px = pts[i][0];
    final py = pts[i][1];
    final pz = pts[i][2];
    verts.setDouble(i * 24, px);
    verts.setDouble(i * 24 + 8, py);
    verts.setDouble(i * 24 + 16, pz);
    final dz = pz - 15.0;
    final len = Math.sqrt(px * px + py * py + dz * dz);
    norms.setDouble(i * 24, px / len);
    norms.setDouble(i * 24 + 8, py / len);
    norms.setDouble(i * 24 + 16, dz / len);
  }
  final tris = [
    4, 5, 6, 4, 6, 7, 0, 2, 1, 0, 3, 2, 0, 1, 5, 0, 5, 4,
    1, 2, 6, 1, 6, 5, 0, 4, 7, 0, 7, 3, 3, 7, 6, 3, 6, 2
  ];
  final idxs = Bytes.alloc(tris.length * 4);
  for (i in 0...tris.length) idxs.setInt32(i * 4, tris[i]);
  final mtrgBytes = materia.project.SceneArtifact.encode({
    metresPerUnit: 0.001,
    parts: [
      {
        id: "cube",
        name: "Test Cube",
        closed: true,
        red: 0.35,
        green: 0.55,
        blue: 0.78,
        vertexCount: 8,
        indexCount: tris.length,
        vertices: verts,
        normals: norms,
        indices: idxs,
        faceRanges: []
      }
    ]
  });
  Files.writeAtomic(mtrgPath, mtrgBytes).unwrap();
  final mtrgPng = '$dir/cube.preview.png';
  final cliMtrg = Json.parse(MateriaCli.execute([
    "render",
    mtrgPath,
    "--out",
    mtrgPng,
    "--width",
    "240",
    "--height",
    "180",
    "--views",
    "iso",
    "--backend",
    "gpu"
  ]).unwrap()).unwrap();
  Expect.equal(cliMtrg.field("kind")?.asText() ?? "", "scene");
  Expect.equal(cliMtrg.field("path")?.asText() ?? "", mtrgPng);
  Expect.equal(cliMtrg.field("format")?.asText() ?? "", "png");
  Expect.equal(cliMtrg.field("width")?.asInteger()?.toInt() ?? 0, 240);
  Expect.equal(cliMtrg.field("height")?.asInteger()?.toInt() ?? 0, 180);
  Expect.equal((cliMtrg.field("views")?.asList() ?? []).length, 1);
  Expect.equal(cliMtrg.field("triangleCount")?.asInteger()?.toInt() ?? 0, 12);
  Expect.equal(cliMtrg.field("bodyCount")?.asInteger()?.toInt() ?? 0, 1);
  final mtrgPngBytes = assertPng(mtrgPng, 240, 180);
  Expect.equal(cliMtrg.field("byteSize")?.asInteger()?.toInt() ?? 0, mtrgPngBytes);
}

@:test function shadedPngRenderExplodedProjectAndJob():Void {
  final tmp = TempDir.create().unwrap();
  defer tmp.dispose();
  final dir = tmp.path.toString();

  function assertPng(path:String, expectedW:Int, expectedH:Int):Int {
    final bytes = Files.read(path).unwrap();
    Expect.that(bytes.length > 64, 'PNG "$path" should be non-empty');
    Expect.equal(bytes.get(0), 0x89);
    Expect.equal(bytes.get(1), 0x50);
    Expect.equal(bytes.get(2), 0x4E);
    Expect.equal(bytes.get(3), 0x47);
    final w = (bytes.get(16) << 24) | (bytes.get(17) << 16) | (bytes.get(18) << 8) | bytes.get(19);
    final h = (bytes.get(20) << 24) | (bytes.get(21) << 16) | (bytes.get(22) << 8) | bytes.get(23);
    Expect.equal(w, expectedW);
    Expect.equal(h, expectedH);
    return bytes.length;
  }

  // 1. Exploded 3D GPU render of an ADR-006 assembly with dashed explosion trail lines.
  final asmPath = repoFile("machines/xyz-stage/xyz-stage.assembly.hxon");
  final assembledPng = '$dir/xyz-assembled.png';
  final explodedPng = '$dir/xyz-exploded.png';
  final cliAssembled = Json.parse(MateriaCli.execute([
    "render",
    asmPath,
    "--out",
    assembledPng,
    "--width",
    "320",
    "--height",
    "240",
    "--views",
    "iso",
    "--perspective",
    "--backend",
    "gpu"
  ]).unwrap()).unwrap();
  final cliExploded = Json.parse(MateriaCli.execute([
    "render",
    asmPath,
    "--out",
    explodedPng,
    "--width",
    "320",
    "--height",
    "240",
    "--views",
    "iso",
    "--perspective",
    "--explode",
    "0.6",
    "--explode-mode",
    "mate_axis",
    "--backend",
    "gpu"
  ]).unwrap()).unwrap();
  final assembledTris = cliAssembled.field("triangleCount")?.asInteger()?.toInt() ?? 0;
  final explodedTris = cliExploded.field("triangleCount")?.asInteger()?.toInt() ?? 0;
  Expect.equal(cliExploded.field("kind")?.asText() ?? "", "assembly");
  Expect.equal(cliExploded.field("path")?.asText() ?? "", explodedPng);
  Expect.equal(cliExploded.field("format")?.asText() ?? "", "png");
  Expect.equal(cliExploded.field("width")?.asInteger()?.toInt() ?? 0, 320);
  Expect.equal(cliExploded.field("height")?.asInteger()?.toInt() ?? 0, 240);
  Expect.equal((cliExploded.field("views")?.asList() ?? []).length, 1);
  Expect.that((cliExploded.field("bodyCount")?.asInteger()?.toInt() ?? 0) > 1);
  Expect.that(assembledTris > 100, "assembled xyz-stage has triangles");
  Expect.that(explodedTris > assembledTris, "exploded render adds 3D dashed explosion trail geometry");
  final explodedBytes = assertPng(explodedPng, 320, 240);
  Expect.equal(cliExploded.field("byteSize")?.asInteger()?.toInt() ?? 0, explodedBytes);

  // 2. Workspace `.project.hxon` CLI render resolves root document and forwards render flags.
  final projPath = repoFile("machines/cnc-router/materia.project.hxon");
  final projPng = '$dir/cnc-project.png';
  final cliProj = Json.parse(MateriaCli.execute([
    "render",
    projPath,
    "--out",
    projPng,
    "--width",
    "320",
    "--height",
    "240",
    "--views",
    "iso",
    "--backend",
    "gpu"
  ]).unwrap()).unwrap();
  Expect.that((cliProj.field("project")?.asText() ?? "") != "", "project render reports project name");
  Expect.equal(cliProj.field("rootKind")?.asText() ?? "", "assembly");
  Expect.equal(cliProj.field("kind")?.asText() ?? "", "assembly");
  Expect.equal(cliProj.field("path")?.asText() ?? "", projPng);
  Expect.equal(cliProj.field("format")?.asText() ?? "", "png");
  Expect.equal(cliProj.field("width")?.asInteger()?.toInt() ?? 0, 320);
  Expect.equal(cliProj.field("height")?.asInteger()?.toInt() ?? 0, 240);
  Expect.equal((cliProj.field("views")?.asList() ?? []).length, 1);
  Expect.that((cliProj.field("triangleCount")?.asInteger()?.toInt() ?? 0) > 0);
  Expect.that((cliProj.field("bodyCount")?.asInteger()?.toInt() ?? 0) > 0);
  final projBytes = assertPng(projPng, 320, 240);
  Expect.equal(cliProj.field("byteSize")?.asInteger()?.toInt() ?? 0, projBytes);

  // 3. Standalone CNC `.job.hxon` CLI render (stock block + fixtures + compiled/preview 3D toolpath).
  final jobPath = repoFile("machines/cnc-router/jobs/mount-plate.job.hxon");
  final jobPng = '$dir/mount-plate-job.png';
  final cliJob = Json.parse(MateriaCli.execute([
    "render",
    jobPath,
    "--out",
    jobPng,
    "--width",
    "320",
    "--height",
    "240",
    "--views",
    "iso",
    "--perspective",
    "--backend",
    "gpu"
  ]).unwrap()).unwrap();
  Expect.equal(cliJob.field("kind")?.asText() ?? "", "machining-job");
  Expect.equal(cliJob.field("path")?.asText() ?? "", jobPng);
  Expect.equal(cliJob.field("format")?.asText() ?? "", "png");
  Expect.equal(cliJob.field("width")?.asInteger()?.toInt() ?? 0, 320);
  Expect.equal(cliJob.field("height")?.asInteger()?.toInt() ?? 0, 240);
  Expect.equal((cliJob.field("views")?.asList() ?? []).length, 1);
  Expect.that((cliJob.field("bodyCount")?.asInteger()?.toInt() ?? 0) > 0);
  Expect.that((cliJob.field("operationCount")?.asInteger()?.toInt() ?? 0) >= 4, "job reports operations");
  Expect.that((cliJob.field("triangleCount")?.asInteger()?.toInt() ?? 0) > 12, "job renders stock + toolpath");
  final jobBytes = assertPng(jobPng, 320, 240);
  Expect.equal(cliJob.field("byteSize")?.asInteger()?.toInt() ?? 0, jobBytes);
}

@:test function shadedPngRenderCutStockAndMotionFilmstrip():Void {
  final tmp = TempDir.create().unwrap();
  defer tmp.dispose();
  final dir = tmp.path.toString();

  function assertPng(path:String, expectedW:Int, expectedH:Int):Int {
    final bytes = Files.read(path).unwrap();
    Expect.that(bytes.length > 64, 'PNG "$path" should be non-empty');
    Expect.equal(bytes.get(0), 0x89);
    Expect.equal(bytes.get(1), 0x50);
    Expect.equal(bytes.get(2), 0x4E);
    Expect.equal(bytes.get(3), 0x47);
    final w = ((bytes.get(16) & 0xFF) << 24) | ((bytes.get(17) & 0xFF) << 16)
      | ((bytes.get(18) & 0xFF) << 8) | (bytes.get(19) & 0xFF);
    final h = ((bytes.get(20) & 0xFF) << 24) | ((bytes.get(21) & 0xFF) << 16)
      | ((bytes.get(22) & 0xFF) << 8) | (bytes.get(23) & 0xFF);
    Expect.equal(w, expectedW);
    Expect.equal(h, expectedH);
    return bytes.length;
  }

  // 1. CLI `render` on `.job.hxon` with `--cut-stock` runs materia-stock simulation and overlays 3D toolpath.
  final jobPath = repoFile("machines/cnc-router/jobs/mount-plate.job.hxon");
  final jobUncutPng = '$dir/mount-plate-uncut.png';
  final jobCutPng = '$dir/mount-plate-cut.png';
  final cliUncut = Json.parse(MateriaCli.execute([
    "render",
    jobPath,
    "--out",
    jobUncutPng,
    "--width",
    "320",
    "--height",
    "240",
    "--views",
    "iso",
    "--perspective",
    "--backend",
    "gpu"
  ]).unwrap()).unwrap();
  final cliCut = Json.parse(MateriaCli.execute([
    "render",
    jobPath,
    "--out",
    jobCutPng,
    "--cut-stock",
    "--resolution",
    "1.0",
    "--width",
    "320",
    "--height",
    "240",
    "--views",
    "iso",
    "--perspective",
    "--backend",
    "gpu"
  ]).unwrap()).unwrap();
  Expect.equal(cliCut.field("kind")?.asText() ?? "", "machining-job");
  Expect.equal(cliCut.field("cutStock")?.asBool() ?? false, true);
  Expect.equal(cliUncut.field("cutStock")?.asBool() ?? true, false);
  final cutTris = cliCut.field("triangleCount")?.asInteger()?.toInt() ?? 0;
  final uncutTris = cliUncut.field("triangleCount")?.asInteger()?.toInt() ?? 0;
  Expect.that(cutTris > uncutTris, 'cut-stock mesh ($cutTris) should have more triangles than cage ($uncutTris)');
  final cutBytes = assertPng(jobCutPng, 320, 240);
  Expect.equal(cliCut.field("byteSize")?.asInteger()?.toInt() ?? 0, cutBytes);

  // 2. CLI `render` on `.assembly.hxon` with `--sweep-frames 4` renders 4-keyframe filmstrip (~4x triangles).
  final asmPath = repoFile("machines/xyz-stage/xyz-stage.assembly.hxon");
  final oneFramePng = '$dir/xyz-one.png';
  final filmstripPng = '$dir/xyz-sweep-4.png';
  final cliOne = Json.parse(MateriaCli.execute([
    "render",
    asmPath,
    "--out",
    oneFramePng,
    "--width",
    "320",
    "--height",
    "240",
    "--views",
    "iso",
    "--perspective",
    "--backend",
    "gpu"
  ]).unwrap()).unwrap();
  final cliStrip = Json.parse(MateriaCli.execute([
    "render",
    asmPath,
    "--out",
    filmstripPng,
    "--sweep-frames",
    "4",
    "--width",
    "960",
    "--height",
    "320",
    "--views",
    "iso",
    "--perspective",
    "--backend",
    "gpu"
  ]).unwrap()).unwrap();
  Expect.equal(cliStrip.field("kind")?.asText() ?? "", "assembly");
  Expect.equal(cliStrip.field("sweepFrames")?.asInteger()?.toInt() ?? 0, 4);
  Expect.that((cliStrip.field("jointCount")?.asInteger()?.toInt() ?? 0) >= 2, "xyz-stage has kinematic joints");
  final oneTris = cliOne.field("triangleCount")?.asInteger()?.toInt() ?? 0;
  final stripTris = cliStrip.field("triangleCount")?.asInteger()?.toInt() ?? 0;
  Expect.that(oneTris > 100, "single frame has assembly triangles");
  Expect.equal(stripTris, oneTris * 4);
  final stripViews = [for (v in (cliStrip.field("views")?.asList() ?? [])) v.asText() ?? ""];
  Expect.equal(stripViews.join(","), "q=0%,q=33%,q=67%,q=100%");
  final stripBytes = assertPng(filmstripPng, 960, 320);
  Expect.equal(cliStrip.field("byteSize")?.asInteger()?.toInt() ?? 0, stripBytes);

  // 3. MCP `blueprint.sweep_motion` with `renderOutputPath` writes a valid filmstrip PNG.
  final session = McpSession();
  defer session.dispose();
  final server = session.protocol();
  final mcpStripPng = '$dir/xyz-mcp-sweep.png';
  final mcpRes = call(server, "blueprint.sweep_motion",
    '{"path":${jsonText(asmPath)},"stepsPerJoint":3,"renderOutputPath":${jsonText(mcpStripPng)},'
    + '"renderFrames":3,"renderWidth":640,"renderHeight":240,"perspective":true,"backend":"gpu"}');
  Expect.equal(mcpRes.field("renderOutputPath")?.asText() ?? "", mcpStripPng);
  Expect.that((mcpRes.field("jointCount")?.asInteger()?.toInt() ?? 0) >= 2, "MCP sweep reports joints");
  _ = assertPng(mcpStripPng, 640, 240);
}
