package app.editor;

import app.project.DesignProject;
import app.project.SceneFileDialogs;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.View;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import projectkit.authoring.ProjectEdit;
import projectkit.authoring.ProjectModel.DocumentKind;
import projectkit.authoring.ProjectModel.ProjectLink;
import std.Observable;
import std.fs.Path;

private enum LinkAction {
  ChooseTemplate;
  Create(kind:DocumentKind);
  Add;
  Rename;
  Remove;
}

/** A form belongs to one project and selection. Never apply an old chooser result to a new form. */
class ProjectLinkEditor implements Observable {
  var action:Null<LinkAction> = null;
  var owner:Null<DesignProject> = null;
  var selection:Null<String> = null;
  var label = "";
  var source = "";
  var message = "";
  @:unobservable var ticket = 0;

  public function new() {}

  public function reset():Void {
    ticket++;
    action = null;
    owner = null;
    selection = null;
    message = "";
  }

  function browse(files:SceneFileDialogs, project:DesignProject):Void {
    final request = ++ticket;
    files.choose(false, project.path, (file, error) -> {
      if (request != ticket) return;
      message = error ?? "";
      if (file == null) return;
      final path = Path.of(file);
      final relative = project.relativeSource(path);
      if (relative == null) {
        message = "Choose a file inside the project folder.";
        return;
      }
      source = relative;
      if (label == "") label = DesignProject.designName(path);
    });
  }

  public function build(project:DesignProject, link:ProjectLink, files:Null<SceneFileDialogs>,
      apply:(ProjectEdit) -> Void):View {
    final rows:Array<Keyed> = [];
    function button(key:String, title:String, click:() -> Void):Void {
      final style = new LayoutStyle();
      style.width = LayoutAxis.grow();
      rows.push(new Keyed(key, new Button(title, style, click)));
    }
    function begin(next:LinkAction):Void {
      reset();
      owner = project;
      selection = link.id;
      label = next == Rename ? link.label : "";
      source = "";
      action = next;
    }
    final mode = owner == project && selection == link.id ? action : null;
    switch mode {
      case null:
        if (link.id != project.rootId) button("startup", "Set as startup", () -> apply(SetStartup(link.id)));
        button("new", "New document…", () -> begin(ChooseTemplate));
        button("add", "Link existing…", () -> begin(Add));
        button("rename", "Rename link", () -> begin(Rename));
        if (link.id != project.rootId) button("remove", "Remove link", () -> begin(Remove));
      case ChooseTemplate:
        rows.push(new Keyed("heading", new Text("Choose a template")));
        button("building", "Building · Empty floor", () -> begin(Create(Building)));
        button("assembly", "Assembly · Motor and plate", () -> begin(Create(Assembly)));
        button("part", "Part · Pivot lug", () -> begin(Create(Part)));
      case Create(kind):
        final field = new LayoutStyle();
        field.width = LayoutAxis.grow();
        rows.push(new Keyed("name", new TextField(label, value -> {
          label = value;
          message = "";
        }, field, "Document name", placeholder: "Document name")));
        final name = label.trim();
        rows.push(new Keyed("filename", new Text((name == "" ? "Name" : name) + DesignProject.extension(kind))));
        button("create", "Create and open", () -> {
          if (name == "" || name.contains("/") || name.contains("\\") || name.contains(":")) {
            message = "Enter a name without a path.";
            return;
          }
          apply(DesignProject.newDocument(kind, name));
        });
      case Add, Rename:
        final field = new LayoutStyle();
        field.width = LayoutAxis.grow();
        if (mode == Add) {
          rows.push(new Keyed("path",
            new TextField(source, value -> source = value, field, "Project-relative HXON path",
            placeholder: "Project-relative HXON path")));
          if (files != null) {
            final chooser:SceneFileDialogs = files;
            button("browse", "Browse…", () -> browse(chooser, project));
          }
        }
        rows.push(new Keyed("label",
          new TextField(label, value -> label = value, field, "Display name", placeholder: "Display name")));
        button("save", mode == Add ? "Add link" : "Save name", () -> {
          if (label.trim() == "") {
            message = "Enter a display name.";
            return;
          }
          apply(mode == Add ? AddLink(label.trim(), source.trim()) : RenameLink(link.id, label.trim()));
        });
      case Remove:
        rows.push(new Keyed("target", new Text("Unlink " + link.label + "?")));
        rows.push(new Keyed("keep", new Text("The file and tab will be kept.")));
        button("confirm", "Confirm removal", () -> apply(RemoveLink(link.id)));
    }
    if (mode != null) {
      if (message != "") rows.push(new Keyed("error", new Text(message)));
      button("cancel", "Cancel", reset);
    }
    final style = new LayoutStyle {width = LayoutAxis.grow(), childGap = 6.0};
    return new Column(rows, style);
  }
}
