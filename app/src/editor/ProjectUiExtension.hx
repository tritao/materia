package app.editor;

import app.editor.viewport.ViewportPresentation;
import haxeon.ui.Path;

#if !wasm
import app.headless.HaxeonLaunchPlan;
import materia.project.CanonicalJson;
import materia.project.JsonText;
import std.process.Environment;
#end
import app.Main.ReferenceEditorApp;
import app.core.ui.EditorStyles;
import app.headless.ProjectSourceLoader;
import haxeon.ui.core.View;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;
import std.fs.Files;
import std.json.Json;
import std.json.JsonObject;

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
class ProjectUiExtension implements std.Disposable {
  public final projectPath:String;
  #if !wasm
  final program:HaxeonLaunchPlan;
  final command:String;
  final temporaryDirectory:std.fs.Path;
  #end
  final actions:Array<{kind:String, id:String}> = [];
  var response:Null<JsonObject> = null;
  var lastSelection:String = "";

  public static function open(projectPath:String, ?initialAction:String):Null<ProjectUiExtension> {
    // Published artifacts contain geometry and runtime settings, not executable UI declarations.
    if (ProjectSourceLoader.isPrebuilt(projectPath)) return null;
    final absolute = switch Files.canonical(projectPath) {
      case Ok(path): path;
      case Err(error): throw 'Project $projectPath: $error';
    };
    final declaration = projectkit.scene.ProjectVariants.parse(readText(absolute)).uiExtension;
    if (declaration == null) return null;
    if (declaration.kind != "haxeon-command"
      || declaration.protocol != "materia.project-ui.v1") {
      throw "Unsupported project UI extension";
    }
    final projectRoot = absolute.parent();
    final manifest = requiredPath(projectRoot ?? std.fs.Path.of("/"),
      declaration.manifest);
    var command = declaration.command;
    #if wasm
    // The guard keeps the following statements reachable for the compiler's no-return analysis.
    if (command.byteLength() >= 0)
      throw "Project UI extensions are built by a child process, which the browser build cannot start";
    return null;
    #else
    final program = HaxeonLaunchPlan.build(manifest, "Could not build project UI extension");
    final result = ProjectUiExtension(absolute.toString(), program, command);
    try {
      if (initialAction != null && initialAction != "") result.actions.push({kind: "action", id: initialAction});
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
    if (Files.createDirectory(temporaryDirectory) is Err(error)) {
      throw 'Could not create $temporaryDirectory: $error';
    }
  }
  #end

  public function action(id:String):Void {
    if (id == null || id == "") throw "Project UI action needs an ID";
    actions.push({kind: "action", id: id});
    try evaluate() catch (error:Exception) {
      actions.pop();
      throw error;
    }
  }

  public function select(sceneId:String):Void {
    if (sceneId == null || !ViewportPresentation.isAssemblyObject(sceneId)) {
      lastSelection = "";
      return;
    }
    if (sceneId == lastSelection) return;
    final previousSelection = lastSelection;
    lastSelection = sceneId;
    actions.push({kind: "select", id: sceneId});
    try evaluate() catch (error:Exception) {
      actions.pop();
      lastSelection = previousSelection;
      throw error;
    }
  }

  /** The project's panel; `heading` makes its title in the style of the editor's own sections. */
  public function panel(onAction:(String) -> Void, heading:(String) -> View):View {
    final currentResponse = response;
    final panel = currentResponse?.object("panel");
    final title = panel?.string("title");
    final rows:Array<Keyed> = [Keyed("heading", heading(title ?? ""))];
    final buttons:Array<Keyed> = [];
    final declarations = panel?.array("actions");
    if (declarations != null) {
      for (item in declarations) {
        final entry = item.asObject();
        if (entry == null) continue;
        final id = entry.string("id");
        if (id == null) continue;
        final label = entry.string("label");
        final button = Button(label ?? "", null, () -> onAction(id), entry.bool("enabled") == true);
        buttons.push(Keyed(id, button));
      }
    }
    final lines = panel?.array("rows");
    final actionAfter:Null<Int> = panel?.int("actionAfter");
    if (lines != null) {
      for (index in 0...lines.length) {
        if (buttons.length > 0 && actionAfter == index) {
          rows.push(Keyed("actions",
            Row(buttons, EditorStyles.actionRowStyle())));
        }
        final line = lines[index].asObject();
        final text = line?.string("text");
        rows.push(Keyed("line-" + index, Text(text ?? "")));
      }
    }
    if (buttons.length > 0 && (lines == null
      || actionAfter == null || actionAfter < 0 || actionAfter >= lines.length)) {
      rows.push(Keyed("actions",
        Row(buttons, EditorStyles.actionRowStyle())));
    }
    return Column(rows);
  }

  public function colours():Array<ProjectUiColour> {
    final currentResponse = response;
    final list = currentResponse?.array("colours");
    if (list == null) return [];
    final result:Array<ProjectUiColour> = [];
    for (item in list) {
      final entry = item.asObject();
      if (entry == null) continue;
      final id = entry.string("id");
      final r = entry.number("r");
      final g = entry.number("g");
      final b = entry.number("b");
      if (id != null && r != null && g != null && b != null) result.push({id: id, r: r, g: g, b: b});
    }
    return result;
  }

  public function requestedSelection():Null<String> {
    final currentResponse = response;
    return currentResponse?.string("selectScene");
  }

  public function dispose():Void {
    #if !wasm
    if (Files.removeTree(temporaryDirectory) is Err(error)) {
      throw 'Could not remove $temporaryDirectory: $error';
    }
    #end
  }

  function evaluate():Void {
    #if wasm
    throw "Project UI extensions run as a child process, which the browser build cannot start";
    #else
    final input = temporaryDirectory.join("request.json");
    final output = temporaryDirectory.join("response.json");
    if (Files.writeText(input,
      Json.print(CanonicalJson.toJsonValue({protocol: "materia.project-ui.v1", actions: actions}))) is Err(error)) {
      throw 'Could not write $input: $error';
    }
    if (Files.remove(output) is Err(error)) {
      throw 'Could not remove $output: $error';
    }
    program.run([command, input.toString(), output.toString()], "Could not run project UI extension");
    final value = switch Files.readText(output) {
      case Ok(text): JsonText.parse(text, "the project UI extension's response").asObject();
      case Err(_): throw "Project UI extension did not write a response";
    };
    if (value == null || value.string("protocol") != "materia.project-ui.v1"
      || value.object("panel") == null) {
      throw "Project UI extension returned an invalid response";
    }
    response = value;
    #end
  }

  static function readText(path:std.fs.Path):String
    return switch Files.readText(path) {
      case Ok(text): text;
      case Err(error): throw 'Could not read $path: $error';
    };

  static function requiredPath(root:std.fs.Path, value:Null<String>):std.fs.Path {
    if (value == null || value.trim() == "") throw "Project UI extension needs a file path";
    final path = std.fs.Path.of(value);
    return path.isAbsolute() ? path : root.join(path);
  }

  /** Prepare project-owned UI before tracked panel builds; opening it can publish scene colours. */
  public static function updateHost(app:ReferenceEditorApp):Void {
    final reference = app.session.projectReference;
    if (app.projectUiReference == reference) return;
    app.projectUiExtension?.dispose();
    app.projectUiExtension = null;
    app.projectUiError = null;
    app.projectUiReference = reference;
    if (reference == null) return;
    try {
      app.projectUiExtension = open(reference, app.projectInitialAction);
      app.projectInitialAction = null;
      syncColours(app);
    } catch (error:Exception) {
      app.projectUiError = '$error';
      app.log("Project UI extension: " + app.projectUiError);
    }
  }

  public static function panelFor(app:ReferenceEditorApp):Null<View> {
    if (app.session.projectReference == null) return null;
    if (app.projectUiError != null) return Text("Project UI extension: " + app.projectUiError);
    return app.projectUiExtension?.panel(id -> runAction(app, id),
      label -> EditorStyles.sectionHeading(label, app.appearance.theme.tokens));
  }

  public static function runAction(app:ReferenceEditorApp, id:String):Void {
    final extension = app.projectUiExtension;
    if (extension == null) return;
    try {
      extension.action(id);
      final selected = extension.requestedSelection();
      if (selected != null && app.scene.selectedId != selected) app.scene.select(selected);
      syncColours(app);
    } catch (error:Exception) {
      app.log("Project UI extension: " + '$error');
    }
  }

  public static function syncColours(app:ReferenceEditorApp):Void {
    if (app.projectUiExtension == null) return;
    for (colour in app.projectUiExtension.colours()) {
      if (app.scene.object(colour.id) != null) app.scene.setColour(colour.id, colour.r, colour.g, colour.b);
    }
  }
}
