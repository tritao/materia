import cadkit.commands.AssemblyCommandHandler;
import cadkit.commands.AssemblyCommandService;
import cadkit.commands.AssemblyCommandService.assemblyCommands;
import cadkit.commands.CadCommandHandler;
import cadkit.commands.CadCommandService;
import cadkit.commands.CadCommandService.cadCommands;
import cadkit.parametric.recording.DocumentBuilder;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.json.Json;
import std.rpc.ServiceDispatch;

/** The CAD and assembly commands on documents an application already has open, and their dispatch tables. */
class CommandServiceSmoke {
  static function check(value:Bool,
      message:String):Void if (!value) throw new Exception("CommandServiceSmoke: " + message);

  static function refused<T>(result:Result<T, CadCommandError>, code:String):Void switch result {
    case Ok(_): check(false, 'expected $code');
    case Err(error): check(error.code == code, 'expected $code, got $error');
  }

  static function call(commands:Array<ServiceMethodInfo>, name:String, args:String):Result<String, DispatchError> {
    final command = commands.find(item -> item.name == name) ?? throw new Exception('No command $name');
    return command.invokeJson(Json.parse(args).unwrap()).map(value -> Json.print(value));
  }

  /** A parameter of the document sizes its features, and one with a rule of its own is not for a caller to set. */
  static function documentParameters():Void {
    final cad = new CadCommandHandler(DocumentBuilder.build(builder -> {
      final length = builder.length("plate.length", 40);
      final thickness = builder.length("plate.thickness", 5).fixedBy("ground flat stock 5 mm");
      builder.output(builder.box(length, length, thickness));
    }));
    defer cad.dispose();
    final listed = cad.inspectDocument().unwrap();
    check(listed.parameters.map(item -> '${item.name}=${item.value} ${item.unit} ${item.editable}').join(", ")
      == "plate.length=40 mm true, plate.thickness=5 mm false", '${listed.parameters}');
    _ = cad.setParameter(SetCadParameterRequest("plate.length", 60)).unwrap();
    final size = cad.measureBounds(CadShapeRequest()).unwrap().size;
    check((size.x - 60).abs() < 1e-4 && (size.y - 60).abs() < 1e-4, "one parameter sizes both sides");

    refused(cad.setParameter(SetCadParameterRequest("plate.thickness", 6)), "read_only_parameter");
    final fixed = [for (feature in listed.features) for (item in feature.parameters) if (!item.editable) item];
    check(fixed.length == 1, "the feature's thickness follows the fixed parameter");
    refused(cad.setParameter(SetCadParameterRequest(fixed[0].name, 6, fixed[0].feature)), "read_only_parameter");

    // A size the kernel refuses leaves the document, its shapes and its history as they were.
    refused(cad.setParameter(SetCadParameterRequest("plate.length", -5)), "invalid_edit");
    check((cad.measureBounds(CadShapeRequest()).unwrap().size.x - 60).abs() < 1e-4, "the shape is restored");
    _ = cad.undo().unwrap();
    check(cad.inspectDocument().unwrap().parameters[0].value == 40, "undo takes back the last change that was made");
  }

  /** The members of a nested assembly can be read, and its solution is not written to the definition. */
  static function nestedAssembly():Void {
    final frame = new AssemblyFrame(0, 0, 0, 0, 0, 0, 1);
    final definition:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION, id: "cell", lengthUnit: "mm", definitions: [
        {id: "base", connectors: [{name: "top", frame: frame}]}
      ],
      occurrences: [
        {id: "base", definition: "base", initialPose: frame},
        {
          id: "module", definition: "module", assembly: "module", initialPose: new AssemblyFrame(0, 0, 100, 0, 0, 0, 1)
        }
      ],
      joints: [], assemblies: [{
        id: "module", definitions: [{id: "body", connectors: [{name: "foot", frame: frame}]}],
        occurrences: [{id: "body", definition: "body", initialPose: new AssemblyFrame(0, 0, 7, 0, 0, 0, 1)}],
        joints: [],
        exposedConnectors: [{name: "foot", occurrence: "body", connector: "foot"}]
      }]
    };
    final assembly = new AssemblyCommandHandler(new AssemblyHistory(definition));
    final body = assembly.inspectOccurrence(AssemblyOccurrenceRequest("module/body")).unwrap();
    check((body.worldPose.z - 107).abs() < 1e-9, 'a member is in the world: ${body.worldPose}');
    _ = assembly.setMate(SetAssemblyMateRequest("seat", Lock, "base", "top", "module", "foot")).unwrap();
    check(assembly.checkMates().unwrap().converged, "a nested assembly's mates are checked");
    refused(assembly.solve(), "nested_assembly");
    refused(assembly.setOccurrence(SetAssemblyOccurrenceRequest("module", "base")), "nested_assembly");
    check(definition.mates == null && assembly.undo().unwrap().mates.length == 0,
      "the caller's definition is not edited");
  }

  static function dispatch():Void {
    final cad = new CadCommandHandler();
    defer cad.dispose();
    final assembly = new AssemblyCommandHandler();
    final commands = cadCommands(cad).concat(assemblyCommands(assembly));
    for (command in commands) {
      check(command.doc != ""
        && command.errorSchema?.field("properties")?.field("code") != null,
        '${command.name} describes itself and its error');
    }
    check([for (command in commands) if (command.readOnly) command.name].join(" ") == "cad.read_document "
      + "cad.inspect_document cad.measure_bounds cad.measure_mass assembly.read_definition assembly.list_occurrences "
      + "assembly.inspect_occurrence assembly.check_mates", "the commands that change nothing");
    check(call(commands, "cad.new_document", "{}").isOk(), "called by name");
    check(call(commands, "cad.add_box", '{"x":1,"y":2,"z":0}').match(Err(InvalidArgs(_))), "a limit is enforced");
    check(call(commands, "cad.measure_bounds", "{}").match(Err(HandlerError(_, _))), "a refusal is the handler's");
  }

  public static function run():Void {
    documentParameters();
    nestedAssembly();
    dispatch();
    println("CommandServiceSmoke: CAD and assembly commands edit whole or not at all");
  }

  public static function main():Void run();
}
