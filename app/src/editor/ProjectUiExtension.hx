package app.editor;

import haxeon.ui.Path;

#if !wasm
import app.HaxeonLaunchPlan;
import std.process.Environment;
#end
import app.ProjectSourceLoader;
import app.Main.ReferenceEditorApp;
import haxe.Json;
import haxeon.ui.core.View;
import haxeon.ui.widgets.KeyedView;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;
import std.fs.Files;

/** A project-declared editor panel and selection handler, hosted through JSON files.
 * The project's program owns its state and view description; the editor owns widgets. Haxeon builds the program when the
 * project opens and says how to run it (its launch plan), native libraries included.
 */
class ProjectUiExtension {
  public final projectPath:String;
  #if !wasm
  final program:HaxeonLaunchPlan;
  #end
  final command:String;
  final temporaryDirectory:std.fs.Path;
  final actions:Array<Dynamic> = [];
  var response:Dynamic;
  var lastSelection:String = "";

  public static function open(projectPath:String, ?initialAction:String):Null<ProjectUiExtension> {
    // Published artifacts contain geometry and runtime settings, not executable UI declarations.
    if (ProjectSourceLoader.isPrebuilt(projectPath)) return null;
    var absolute = switch Files.canonical(projectPath) {
      case Ok(path): path;
      case Err(error): throw 'Project $projectPath: $error';
    };
    var root:Dynamic = Json.parse(readText(absolute));
    var declaration:Dynamic = Reflect.field(root, "uiExtension");
    if (declaration == null) return null;
    if (Reflect.field(declaration, "kind") != "haxeon-command" || Reflect.field(declaration,
      "protocol") != "materia.project-ui.v1") throw "Unsupported project UI extension";
    var projectRoot = absolute.parent();
    var manifest = requiredPath(projectRoot == null ? std.fs.Path.of("/") : projectRoot, Reflect.field(declaration, "manifest"));
    var command = requiredText(declaration, "command");
    #if wasm
    // The guard keeps the following statements reachable for the compiler's no-return analysis.
    if (command.length >= 0) throw "Project UI extensions are built by a child process, which the browser build cannot start";
    return null;
    #else
    var program = HaxeonLaunchPlan.build(manifest, "Could not build project UI extension");
    var result = new ProjectUiExtension(absolute.toString(), program, command);
    try {
      if (initialAction != null && initialAction.length > 0) result.actions.push({kind: "action", id: initialAction});
      result.evaluate();
      return result;
    } catch (error:Dynamic) {
      result.dispose();
      throw error;
    }
    #end
  }

  #if !wasm
  function new(projectPath:String, program:HaxeonLaunchPlan, command:String) {
    this.projectPath = projectPath;
    this.program = program;
    this.command = command;
    temporaryDirectory = Environment.temporaryDirectory().join("materia-project-ui-" + Environment.id() + "-" + Std.random(1000000000));
    switch Files.createDirectory(temporaryDirectory) {
      case Ok(_):
      case Err(error): throw 'Could not create $temporaryDirectory: $error';
    }
  }

  #end

  public function action(id:String):Void {
    if (id == null || id.length == 0) throw "Project UI action needs an ID";
    actions.push({kind: "action", id: id});
    try evaluate() catch (error:Dynamic) {
      actions.pop();
      throw error;
    }
  }

  public function select(sceneId:String):Void {
    if (sceneId == null || !StringTools.startsWith(sceneId, "project:")) {
      lastSelection = "";
      return;
    }
    if (sceneId == lastSelection) return;
    var previousSelection = lastSelection;
    lastSelection = sceneId;
    actions.push({kind: "select", id: sceneId});
    try evaluate() catch (error:Dynamic) {
      actions.pop();
      lastSelection = previousSelection;
      throw error;
    }
  }

  public function panel(onAction:String -> Void):View {
    var panel:Dynamic = Reflect.field(response, "panel");
    var rows:Array<KeyedView> = [new KeyedView("heading", new Text(Std.string(Reflect.field(panel, "title"))))];
    var buttons:Array<KeyedView> = [];
    var declarations:Array<Dynamic> = Reflect.field(panel, "actions");
    if (declarations != null) for (entry in declarations) {
      var id:String = Reflect.field(entry, "id");
      var button = new Button(Std.string(Reflect.field(entry, "label")), null, function() onAction(id), "project-ui-" + id
      , Reflect.field(entry, "enabled") == true
      );
      buttons.push(new KeyedView(id, button));
    }
    var lines:Array<Dynamic> = Reflect.field(panel, "rows");
    var actionAfter:Null<Int> = Reflect.field(panel, "actionAfter");
    if (lines != null) for (index in 0...lines.length) {
      if (buttons.length > 0 && actionAfter == index) rows.push(new KeyedView(
        "actions",
        new Row("project-ui-actions", buttons, ReferenceEditorApp.actionRowStyle())
      ));
      var line = lines[index];
      rows.push(new KeyedView("line-" + index, new Text(Std.string(Reflect.field(line, "text")))));
    }
    if (buttons.length > 0 && (lines == null
      || actionAfter == null || actionAfter < 0 || actionAfter >= lines.length)) rows.push(new KeyedView(
        "actions",
        new Row("project-ui-actions", buttons, ReferenceEditorApp.actionRowStyle())
      ));
    return new Column("project-ui-panel", rows);
  }

  public function colours():Array<Dynamic> {
    var value:Dynamic = Reflect.field(response, "colours");
    return value == null ? [] : cast value;
  }

  public function requestedSelection():Null<String> return Reflect.field(response, "selectScene");

  public function dispose():Void {
    switch Files.removeTree(temporaryDirectory) {
      case Ok(_):
      case Err(error): throw 'Could not remove $temporaryDirectory: $error';
    }
  }

  function evaluate():Void {
    var input = temporaryDirectory.join("request.json"), output = temporaryDirectory.join("response.json");
    switch Files.writeText(input, Json.stringify({protocol: "materia.project-ui.v1", actions: actions})) {
      case Ok(_):
      case Err(error): throw 'Could not write $input: $error';
    }
    switch Files.remove(output) {
      case Ok(_):
      case Err(error): throw 'Could not remove $output: $error';
    }
    #if wasm
    throw "Project UI extensions run as a child process, which the browser build cannot start";
    #else
    program.run([command, input.toString(), output.toString()], "Could not run project UI extension");
    #end
    var value:Dynamic = switch Files.readText(output) {
      case Ok(text): Json.parse(text);
      case Err(_): throw "Project UI extension did not write a response";
    };
    if (Reflect.field(value, "protocol") != "materia.project-ui.v1" || Reflect.field(value,
      "panel") == null) throw "Project UI extension returned an invalid response";
    response = value;
  }

  static function readText(path:std.fs.Path):String
    return switch Files.readText(path) {
      case Ok(text): text;
      case Err(error): throw 'Could not read $path: $error';
    };

  static function requiredText(value:Dynamic, field:String):String {
    var result:Dynamic = Reflect.field(value, field);
    if (!Std.isOfType(result,
      String) || StringTools.trim(result).length == 0) throw 'Project UI extension needs "$field"';
    return result;
  }

  static function requiredPath(root:std.fs.Path, value:Dynamic):std.fs.Path {
    if (!Std.isOfType(value,
      String) || StringTools.trim(value).length == 0) throw "Project UI extension needs a file path";
    var path = std.fs.Path.of(value);
    return path.isAbsolute() ? path : root.join(path);
  }
}
