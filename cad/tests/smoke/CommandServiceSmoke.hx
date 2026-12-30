import materia.cad.commands.CadCommandHandler;
import materia.cad.commands.CadCommandService;
import materia.cad.commands.CadCommandService.cadCommands;
import materia.cad.commands.CadCommandTypes.InspectRequest;
import std.json.Json;
import std.rpc.ServiceDispatch;

/** The CAD commands on documents an application already has open, and their dispatch tables. */
class CommandServiceSmoke {
  static function check(value:Bool,
      message:String):Void if (!value) throw Exception("CommandServiceSmoke: " + message);

  static function refused<T>(result:Result<T, CadCommandError>, code:String):Void switch result {
    case Ok(_): check(false, 'expected $code');
    case Err(error): check(error.code == code, 'expected $code, got $error');
  }

  static function call(commands:Array<ServiceMethodInfo>, name:String, args:String):Result<String, DispatchError> {
    final command = commands.find(item -> item.name == name) ?? throw Exception('No command $name');
    return command.invokeJson(Json.parse(args).unwrap()).map(value -> Json.print(value));
  }

  static function size(cad:CadCommandHandler):CadPoint
    return cad.inspect(InspectRequest(include: ["bounds"])).unwrap().boundsMm?.size ?? throw Exception("No bounds");

  /** A `.part.hxon` parameter sizes its features, invalid edits roll back atomically, and undo restores it. */
  static function hxonParameters():Void {
    final cad = CadCommandHandler();
    defer cad.dispose();
    final source = 'part "Plate" #p0 {\n'
      + '  length_unit = "mm"\n'
      + '  param "length" #len { export = true value = 40mm }\n'
      + '  block "Plate" #b1 { x = param.length.value y = param.length.value z = 5mm }\n'
      + '}\n';
    final opened = cad.openHxon(CadHxonInput(null, source)).unwrap();
    check(opened.params.length == 1 && opened.params[0].value == 40.0, '${opened.params}');

    _ = cad.editHxonField(EditHxonFieldRequest("len", "value", "60mm")).unwrap();
    final sized = size(cad);
    check((sized.x - 60).abs() < 1e-4 && (sized.y - 60).abs() < 1e-4, "one parameter sizes both sides");

    // A size the kernel refuses leaves the document, its shapes and its history as they were.
    refused(cad.editHxonField(EditHxonFieldRequest("len", "value", "-5mm")), "recompute_failed");
    check((size(cad).x - 60).abs() < 1e-4, "the shape is restored");
    _ = cad.undo().unwrap();
    final summary = cad.inspect(InspectRequest(include: ["summary"])).unwrap().summary ?? throw Exception("No summary");
    check(summary.params[0].value == 40.0,
      "undo takes back the last change that was made");
  }

  static function dispatch():Void {
    final cad = CadCommandHandler();
    defer cad.dispose();
    final commands = cadCommands(cad);
    for (command in commands) {
      check(command.doc != ""
        && command.errorSchema?.field("properties")?.field("code") != null,
        '${command.name} describes itself and its error');
    }
    check([for (command in commands) if (command.readOnly) command.name].join(" ")
      == "cad.validate_hxon cad.read_hxon cad.inspect",
      "the commands that change nothing");
    check(call(commands, "cad.validate_hxon",
      '{"source":"part \\"B\\" #b { block \\"Box\\" #k { x = 10mm y = 10mm z = 10mm } }"}').isOk(),
      "called by name");
    check(call(commands, "cad.inspect", '{"include":["mass"],"density":0}').match(Err(InvalidArgs(_))),
      "a limit is enforced");
    check(call(commands, "cad.inspect", "{}").match(Err(HandlerError(_, _))), "a refusal is the handler's");
  }

  public static function run():Void {
    hxonParameters();
    dispatch();
    println("CommandServiceSmoke: CAD commands edit whole or not at all");
  }

  public static function main():Void run();
}
