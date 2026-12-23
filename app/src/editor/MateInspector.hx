package app.editor;

import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import machinekit.authoring.CoaxialMate;
import machinekit.authoring.FaceMate;
import machinekit.authoring.FaceMate.FaceMateEdit;

/** Bind each control to the exact projection used to display its starting value. */
class MateInspector {
  public static function appendConcentric(rows:Array<Keyed>, session:ProjectDocumentSession, project:RecipeProject,
      mate:CoaxialMate, blocked:Void->Bool):Void {
    final view = project.current;
    final source = view.source;
    final scene = session.scene;
    final prefix = "coaxial-" + mate.id + "-";
    final parent = scene.object(RecipeScene.objectId(mate.parent));
    function available():Bool return !blocked() && session.canSaveAssembly() && session.mechanical == project
      && project.current == view && scene.selectedId == RecipeScene.objectId(mate.child);
    function commit(degrees:Null<Float>, release:Bool):Void {
      if (!available()) return;
      final proposal = release ? source.releaseCoaxial(mate, view.placementPose(mate.child)) : source.setTwist(mate,
        degrees);
      switch project.apply(source, proposal) {
        case Ok(_): session.placementError = null;
        case Err(reason): session.rejectMateEdit(mate.id, reason);
      }
    }
    rows.push(new Keyed(prefix + "heading",
      new Text("Concentric · Travel " + mate.axis.toUpperCase() + " · " + (parent?.label ?? mate.parent))));
    final editable = source.editableTwist(mate);
    rows.push(new Keyed(prefix + "twist-title",
      new Text(editable ? "Twist (°) · Enter to apply" : "Twist (°) · Driven by HXD")));
    final input = new LayoutStyle();
    input.width = LayoutAxis.grow();
    input.height = LayoutAxis.fixed(32);
    rows.push(new Keyed(prefix + "twist-" + scene.contentRevision,
      new TextField(mate.twist == null ? "" : "" + mate.twist, null, input, "Free",
      enabled: available(), readOnly: !editable, onSubmit: text -> {
        if (editable) commit(text.trim() == "" ? null : Float.parse(text.trim().replace(",", ".")).unwrapOr(Math.NaN),
          false);
      })));
    if (mate.twist != null && editable) rows.push(new Keyed(prefix + "unlock",
      new Button("Free twist", null, () -> commit(null, false), available())));
    rows.push(new Keyed(prefix + "release",
      new Button("Release concentric mate", null, () -> commit(null, true), available())));
  }

  public static function append(rows:Array<Keyed>, session:ProjectDocumentSession, project:RecipeProject,
      mate:FaceMate, blocked:Void->Bool):Void {
    final view = project.current;
    final source = view.source;
    final scene = session.scene;
    final axis = mate.axis.toUpperCase();
    final prefix = "mate-" + mate.id + "-";
    final position = view.placementOrigin(mate.child)[PlacementGizmo.axes.indexOf(mate.axis)];
    function available():Bool return !blocked() && session.canSaveAssembly() && session.mechanical == project
      && project.current == view && scene.selectedId == RecipeScene.objectId(mate.child);
    function commit(change:Null<FaceMateEdit>):Void {
      if (!available()) return;
      final proposal = change == null ? source.releaseFace(mate, position) : source.editFace(mate, change);
      switch project.apply(source, proposal) {
        case Ok(_): session.placementError = null;
        case Err(reason): session.rejectMateEdit(mate.id, reason);
      }
    }
    function field():LayoutStyle {
      final style = new LayoutStyle();
      style.width = LayoutAxis.grow();
      return style;
    }
    function choice(key:String, label:String, options:Array<SelectOption<String>>, current:String,
        edit:String->FaceMateEdit):Void {
      final literal = source.editableMateField(mate, key);
      // Select retains its last pick until the supplied value changes. Recreate it on rejection.
      rows.push(new Keyed(prefix + key + "-" + session.mateRejectionRevision,
        new Select<String>(options, current, value -> commit(edit(value)), field(),
        available() && literal, label)));
      if (!literal) rows.push(new Keyed(prefix + key + "-fx", new Text(label + " is driven by HXD")));
    }
    rows.push(new Keyed(prefix + "heading", new Text('Face mate #${mate.id} · $axis = $position mm')));
    final parents:Array<SelectOption<String>> = [];
    for (b in source.document.roots[0].children) if (b.id != null && b.id != mate.child
      && (b.kind == "linkedPart" || source.binding.isMember(b.kind)))
      parents.push(new SelectOption(b.id, "Parent · " + b.labels[0] + " #" + b.id, b.id));
    choice("parent", "Parent", parents, mate.parent, id -> SetParent(id));
    choice("axis", "Axis", [for (name in ["x", "y", "z"])
      new SelectOption(name, "Axis · " + name.toUpperCase(), name,
      name == mate.axis || source.placementValue(mate.child, name) != null)],
      mate.axis, name -> SetAxis(name, position));
    choice("side", "Parent face", [
      new SelectOption("min", "Parent face · Minimum", "min"),
      new SelectOption("max", "Parent face · Maximum", "max")
    ], mate.sign > 0 ? "max" : "min", side -> SetSide(side));
    final editable = source.editableMateField(mate, "gap");
    rows.push(new Keyed(prefix + "gap-title",
      new Text(editable ? "Gap (mm) · Enter to apply" : "Gap (mm) · Driven by HXD")));
    final input = field();
    input.height = LayoutAxis.fixed(32);
    rows.push(new Keyed(prefix + "gap-" + scene.contentRevision,
      new TextField("" + mate.gap, null, input, "Gap in millimetres",
      enabled: available(), readOnly: !editable, onSubmit: text -> {
        if (editable) commit(SetGap(Float.parse(text.trim().replace(",", ".")).unwrapOr(Math.NaN)));
      })));
    rows.push(new Keyed(prefix + "release",
      new Button("Release " + axis + " mate", null, () -> commit(null), available())));
  }
}
