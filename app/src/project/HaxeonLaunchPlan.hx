package app.project;

import projectkit.scene.ProjectLoadControl;
#if !wasm
import materia.project.JsonText;
import std.fs.Files;
import std.fs.Path;
import std.json.Json;
import std.json.JsonValue;
import std.process.Environment;

/**
 * A program haxeon built, and how to run it (`haxeon run --launch-plan`): the command, its arguments, the directory and the
 * variables to set over the editor's, among them the library path that finds the program's own native libraries. `identity`
 * is the digest of what runs (module, executable and libraries), so what the program made can be kept under it.
 */
class HaxeonLaunchPlan {
  public final command:String;
  public final arguments:Array<String>;
  public final directory:Path;
  public final environment:Map<String, String>;
  public final identity:String;

  function new(command:String, arguments:Array<String>, directory:Path, environment:Map<String, String>,
      identity:String) {
    this.command = command;
    this.arguments = arguments;
    this.directory = directory;
    this.environment = environment;
    this.identity = identity;
  }

  /**
   * Builds `project` (a directory or a manifest file) with the haxeon command of the checkout's SDK and reads how to run it.
   * The SDK's command, as a release ships it (`bin/haxeon`), runs the CLI built ahead of time when it is current; the checkout's
   * `scripts/haxeon` would first check that haxeon's own CLI is built, which is for working on haxeon.
   */
  public static function build(project:Path, description:String, ?control:ProjectLoadControl):HaxeonLaunchPlan {
    var haxeon = MateriaProjectRunner.haxeonCommand();
    var file = Environment.temporaryDirectory().join("materia-launch-plan-" + Environment.id() + "-"
      + std.random.Random.fromEntropy().int(1000000000) + ".json");
    try {
      MateriaProjectRunner.runCommand(haxeon, [
        "run",
        "--project",
        project.toString(),
        "--launch-plan",
        file.toString(),
        "--quiet"
      ],
        description, control);
      var plan = switch Files.readText(file) {
        case Ok(text): parse(text);
        case Err(error): throw '$description: haxeon wrote no launch plan ($error)';
      };
      if (Files.remove(file) is Err(error)) {
        throw 'Could not remove $file: $error';
      }
      return plan;
    } catch (error:Exception) {
      // The build's own failure is what to report; a plan file left behind is not worth hiding it.
      _ = Files.remove(file);
      throw error;
    }
  }

  static function parse(json:String):HaxeonLaunchPlan {
    var parsed = JsonText.parse(json, "the Haxeon launch plan").asObject();
    if (parsed == null) throw "Haxeon launch plan must be a JSON object";
    final value = parsed;
    function text(name:String):String {
      var field = value.string(name);
      if (field == null) throw 'Haxeon launch plan has no "$name"';
      return field;
    }
    var arguments = value.array("arguments"), variables = value.object("environment");
    if (arguments == null || variables == null) throw "Haxeon launch plan has no arguments or environment";
    var environment:Map<String, String> = [];
    for (entry in variables) environment.set(entry.name, scalarText(entry.value));
    return new HaxeonLaunchPlan(text("command"),
      [for (argument in arguments) scalarText(argument)],
      Path.of(text("cwd")), environment, text("identity"));
  }

  static function scalarText(value:JsonValue):String return switch value {
    case Text(s): s;
    case Null: "null";
    case Bool(b): b ? "true" : "false";
    case Integer(v): '$v';
    case Number(v): '$v';
    case _: Json.print(value);
  };

  /**
   * Runs the program with `extra` after its own arguments, in `workingDirectory` (else the plan's); returns what it wrote to
   * its output.
   */
  public function run(extra:Array<String>, description:String, ?control:ProjectLoadControl,
      ?workingDirectory:Path):String
    return MateriaProjectRunner.runCommand(command, arguments.concat(extra), description, control, environment,
      workingDirectory ?? directory);
}
#end
