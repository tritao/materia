package app.editor;

import haxeon.ui.Path;

#if !wasm
import app.HaxeonLaunchPlan;
import std.process.Environment;
#end
import app.Main.ReferenceEditorApp;
import app.ProjectSourceLoader;
import cadkit.parametric.DocumentCodec;
import haxeon.ui.core.View;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;
import std.fs.Files;
import std.json.Json;
import std.json.JsonObject;
import std.toml.Toml;
import std.toml.TomlTable;

typedef ProjectUiColour = {
  var id:String;
  var r:Float;
  var g:Float;
  var b:Float;
}

/** A project-declared editor panel and selection handler, hosted through JSON files.
 * The project's program owns its state and view description; the editor owns widgets. Haxeon builds the program when the
 * project opens and says how to run it (its launch plan), native libraries included.
 */
class ProjectUiExtension {
  public final projectPath:String;
  #if !wasm
  final program:HaxeonLaunchPlan;
  final command:String;
  final temporaryDirectory:std.fs.Path;
  #end
  final actions:Array<Dynamic> = [];
  var response:Null<JsonObject> = null;
  var lastSelection:String = "";

  public static function open(projectPath:String, ?initialAction:String):Null<ProjectUiExtension> {
    // Published artifacts contain geometry and runtime settings, not executable UI declarations.
    if (ProjectSourceLoader.isPrebuilt(projectPath)) return null;
    var absolute = switch Files.canonical(projectPath) {
      case Ok(path): path;
      case Err(error): throw 'Project $projectPath: $error';
    };
    var root = switch Toml.parse(readText(absolute)) {
      case Ok(table): table;
      case Err(error): throw 'Could not parse project $projectPath: $error';
    };
    var declaration = root.table("uiExtension");
    if (declaration == null) return null;
    if (declaration.string("kind") != "haxeon-command"
      || declaration.string("protocol") != "materia.project-ui.v1") throw "Unsupported project UI extension";
    var projectRoot = absolute.parent();
    var manifest = requiredPath(projectRoot == null ? std.fs.Path.of("/") : projectRoot,
      declaration.string("manifest"));
    var command = requiredText(declaration, "command");
    #if wasm
    // The guard keeps the following statements reachable for the compiler's no-return analysis.
    if (command.length >= 0)
      throw "Project UI extensions are built by a child process, which the browser build cannot start";
    return null;
    #else
    var program = HaxeonLaunchPlan.build(manifest, "Could not build project UI extension");
    var result = new ProjectUiExtension(absolute.toString(), program, command);
    try {
      if (initialAction != null && initialAction.length > 0) result.actions.push({kind: "action", id: initialAction});
      result.evaluate();
      return result;
    } catch (error:Exception) {
      result.dispose();
      throw error;
    }
    #end
  }

  #if wasm
  function new(projectPath:String) this.projectPath = projectPath;
  #else
  function new(projectPath:String, program:HaxeonLaunchPlan, command:String) {
    this.projectPath = projectPath;
    this.program = program;
    this.command = command;
    temporaryDirectory =
      Environment.temporaryDirectory().join("materia-project-ui-" + Environment.id() + "-"
      + std.random.Random.fromEntropy().int(1000000000));
    switch Files.createDirectory(temporaryDirectory) {
      case Ok(_):
      case Err(error): throw 'Could not create $temporaryDirectory: $error';
    }
  }
  #end

  public function action(id:String):Void {
    if (id == null || id.length == 0) throw "Project UI action needs an ID";
    actions.push({kind: "action", id: id});
    try evaluate() catch (error:Exception) {
      actions.pop();
      throw error;
    }
  }

  public function select(sceneId:String):Void {
    if (sceneId == null || !sceneId.startsWith("project:")) {
      lastSelection = "";
      return;
    }
    if (sceneId == lastSelection) return;
    var previousSelection = lastSelection;
    lastSelection = sceneId;
    actions.push({kind: "select", id: sceneId});
    try evaluate() catch (error:Exception) {
      actions.pop();
      lastSelection = previousSelection;
      throw error;
    }
  }

  public function panel(onAction:String->Void):View {
    var currentResponse = response;
    var panel = currentResponse == null ? null : currentResponse.object("panel");
    var title = panel == null ? null : panel.string("title");
    var rows:Array<Keyed> = [new Keyed("heading", new Text(title == null ? "" : title))];
    var buttons:Array<Keyed> = [];
    var declarations = panel == null ? null : panel.array("actions");
    if (declarations != null) for (item in declarations) {
      var entry = item.asObject();
      if (entry == null) continue;
      var id = entry.string("id");
      if (id == null) continue;
      var label = entry.string("label");
      var button = new Button(label == null ? "" : label, null, () -> onAction(id), entry.bool("enabled") == true);
      buttons.push(new Keyed(id, button));
    }
    var lines = panel == null ? null : panel.array("rows");
    var actionAfter:Null<Int> = panel == null ? null : panel.int("actionAfter");
    if (lines != null) for (index in 0...lines.length) {
      if (buttons.length > 0 && actionAfter == index) rows.push(new Keyed("actions",
        new Row(buttons, ReferenceEditorApp.actionRowStyle())));
      var line = lines[index].asObject();
      var text = line == null ? null : line.string("text");
      rows.push(new Keyed("line-" + index, new Text(text == null ? "" : text)));
    }
    if (buttons.length > 0 && (lines == null
      || actionAfter == null || actionAfter < 0 || actionAfter >= lines.length)) rows.push(new Keyed("actions",
      new Row(buttons, ReferenceEditorApp.actionRowStyle())));
    return new Column(rows);
  }

  public function colours():Array<ProjectUiColour> {
    var currentResponse = response;
    var list = currentResponse == null ? null : currentResponse.array("colours");
    if (list == null) return [];
    var result:Array<ProjectUiColour> = [];
    for (item in list) {
      var entry = item.asObject();
      if (entry == null) continue;
      var id = entry.string("id");
      var r = entry.number("r"), g = entry.number("g"), b = entry.number("b");
      if (id != null && r != null && g != null && b != null) result.push({id: id, r: r, g: g, b: b});
    }
    return result;
  }

  public function requestedSelection():Null<String> {
    var currentResponse = response;
    return currentResponse == null ? null : currentResponse.string("selectScene");
  }

  public function dispose():Void {
    #if !wasm
    switch Files.removeTree(temporaryDirectory) {
      case Ok(_):
      case Err(error): throw 'Could not remove $temporaryDirectory: $error';
    }
    #end
  }

  function evaluate():Void {
    #if wasm
    throw "Project UI extensions run as a child process, which the browser build cannot start";
    #else
    var input = temporaryDirectory.join("request.json"), output = temporaryDirectory.join("response.json");
    switch Files.writeText(input,
      Json.print(DocumentCodec.toJsonValue({protocol: "materia.project-ui.v1", actions: actions}))) {
      case Ok(_):
      case Err(error): throw 'Could not write $input: $error';
    }
    switch Files.remove(output) {
      case Ok(_):
      case Err(error): throw 'Could not remove $output: $error';
    }
    program.run([command, input.toString(), output.toString()], "Could not run project UI extension");
    var value = switch Files.readText(output) {
      case Ok(text): Json.parse(text).unwrap().asObject();
      case Err(_): throw "Project UI extension did not write a response";
    };
    if (value == null || value.string("protocol") != "materia.project-ui.v1"
      || value.object("panel") == null) throw "Project UI extension returned an invalid response";
    response = value;
    #end
  }

  static function readText(path:std.fs.Path):String
    return switch Files.readText(path) {
      case Ok(text): text;
      case Err(error): throw 'Could not read $path: $error';
    };

  static function requiredText(value:TomlTable, field:String):String {
    var result = value.string(field);
    if (result == null || result.trim().length == 0) throw 'Project UI extension needs "$field"';
    return result;
  }

  static function requiredPath(root:std.fs.Path, value:Null<String>):std.fs.Path {
    if (value == null || value.trim().length == 0) throw "Project UI extension needs a file path";
    var path = std.fs.Path.of(value);
    return path.isAbsolute() ? path : root.join(path);
  }
}
