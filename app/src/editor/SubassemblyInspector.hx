package app.editor;

import app.ProjectDocumentSession;
import app.RecipeProject;
import app.RecipeScene;
import app.SubassemblyEdit;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import machinekit.authoring.LinkedAssemblyEdit;

/** Insert, repoint and place linked assemblies. Controls act only on the revision that built them. */
class SubassemblyInspector {
  static inline final GROUP_PREFIX = "recipe-assembly:";

  /** The `linkedAssembly` block of the selected hierarchy group or nested occurrence, or null. */
  public static function selectedOwner(session:ProjectDocumentSession, project:RecipeProject,
      groupKey:String):Null<String> {
    final view = project.current;
    if (groupKey.startsWith(GROUP_PREFIX)) return groupKey.substr(GROUP_PREFIX.length);
    final path = view.memberOf(session.scene.selectedId);
    final assembly = view.assembly;
    if (path == null || assembly == null) return null;
    final block = assembly.occurrence(path).source;
    return block.kind == "linkedAssembly" ? block.id : null;
  }

  public static function append(rows:Array<Keyed>, session:ProjectDocumentSession, project:RecipeProject,
      groupKey:String, blocked:Void->Bool):Void {
    if (!session.canSaveRecipeAssembly()) return;
    final view = project.current;
    final source = view.source;
    final owner = selectedOwner(session, project, groupKey);
    final candidates = SubassemblyEdit.candidates(session);
    function available():Bool return !blocked() && session.canSaveRecipeAssembly()
      && session.mechanical == project && project.current == view;
    function reject(reason:String):Void session.rejectEdit("Linked assembly · " + reason);
    function selectFirst(id:String):Void {
      final prefix = RecipeScene.objectId(id) + "/";
      final leaf = session.scene.items().find(item -> item.id.startsWith(prefix));
      if (leaf != null) session.scene.select(leaf.id);
    }
    if (owner != null) {
      final block = source.document.byId(owner);
      if (block != null) {
        final prefix = "subassembly-" + owner + "-";
        final style = new LayoutStyle();
        style.width = LayoutAxis.grow();
        rows.push(new Keyed(prefix + "heading", new Text('Linked assembly #$owner · ${block.labels[0]}')));
        final path = view.memberOf(session.scene.selectedId);
        if (path != null && path.startsWith(owner + "/"))
          rows.push(new Keyed(prefix + "path", new Text('Selected part $path · read-only, edits move #$owner')));
        final target = LinkedAssemblyEdit.target(source, owner);
        if (target == null) rows.push(new Keyed(prefix + "reference-fx", new Text("Reference is driven by HXON")));
        else {
          final options = [for (link in candidates)
            new SelectOption(link.id, 'Reference · ${link.label} #${link.id}', link.id)];
          rows.push(new Keyed(prefix + "reference-" + session.mateRejectionRevision,
            new Select<String>(options, target, value -> {
              if (!available()) return;
              switch SubassemblyEdit.retarget(session, project, source, owner, value) {
                case Ok(changed): if (changed) selectFirst(owner);
                case Err(reason): reject(reason);
              }
            }, style, available(), "Linked assembly reference")));
        }
        for (axis in LinkedAssemblyEdit.AXES) {
          final angle = ["roll", "pitch", "yaw"].contains(axis);
          final title = (angle ? axis.charAt(0).toUpperCase() + axis.substr(1) : axis.toUpperCase())
            + (angle ? " (°)" : " (mm)");
          final value = LinkedAssemblyEdit.placementValue(source, owner, axis);
          rows.push(new Keyed(prefix + axis + "-title",
            new Text(title + (value == null ? " · Driven by HXON" : " · Enter to apply"))));
          if (value == null) continue;
          final input = new LayoutStyle();
          input.width = LayoutAxis.grow();
          input.height = LayoutAxis.fixed(32);
          rows.push(new Keyed(prefix + axis + "-" + session.scene.contentRevision + "-"
            + session.mateRejectionRevision,
            new TextField("" + value, null, input, "Linked assembly " + title, enabled: available(),
            onSubmit: text -> {
              if (!available()) return;
              final entered = Float.parse(text.trim().replace(",", ".")).unwrapOr(Math.NaN);
              switch SubassemblyEdit.place(session, project, source, owner, axis, entered) {
                case Ok(_): session.placementError = null;
                case Err(reason): reject(reason);
              }
            })));
        }
      }
    }
    for (link in candidates) rows.push(new Keyed("subassembly-insert-" + link.id,
      new Button('Insert assembly · ${link.label} #${link.id}', null, () -> {
        if (!available()) return;
        switch SubassemblyEdit.insert(session, project, source, link) {
          case Ok(id): selectFirst(id);
          case Err(reason): reject(reason);
        }
      }, available())));
  }
}
