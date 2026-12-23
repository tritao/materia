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
import machinekit.authoring.CoaxialMate.Insertion;
import machinekit.authoring.FaceMate;
import machinekit.authoring.FaceMate.FaceMateEdit;
import machinekit.authoring.PrismaticJoint;
import machinekit.authoring.RevoluteJoint;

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
    function commit(edit:Void->Result<machinekit.authoring.RecipeDocument, String>):Void {
      if (!available()) return;
      switch project.apply(source, edit()) {
        case Ok(_): session.placementError = null;
        case Err(reason): session.rejectMateEdit(mate.id, reason);
      }
    }
    rows.push(new Keyed(prefix + "heading",
      new Text("Concentric · Travel " + mate.axis.toUpperCase() + " · " + (parent?.label ?? mate.parent))));
    function quantity(key:String, title:String, value:Null<Float>, editable:Bool, unlock:String,
        edit:Null<Float>->Result<machinekit.authoring.RecipeDocument, String>):Void {
      final id = prefix + key + "-";
      if (!editable && value == null) {
        rows.push(new Keyed(id + "driven", new Text(title + " · Travel already driven")));
        return;
      }
      rows.push(new Keyed(id + "title", new Text(title + (editable ? " · Enter to apply" : " · Driven by HXD"))));
      final input = new LayoutStyle();
      input.width = LayoutAxis.grow();
      input.height = LayoutAxis.fixed(32);
      rows.push(new Keyed(id + scene.contentRevision,
        new TextField(value == null ? "" : "" + value, null, input, "Free",
        enabled: available(), readOnly: !editable, onSubmit: text -> {
          if (editable) commit(() -> edit(text.trim() == ""
            ? null : Float.parse(text.trim().replace(",", ".")).unwrapOr(Math.NaN)));
        })));
      if (value != null && editable) rows.push(new Keyed(id + "unlock",
        new Button(unlock, null, () -> commit(() -> edit(null)), available())));
    }
    function choice(key:String, title:String, first:String, second:String):Void {
      final values = Insertion.options(key);
      final options = [
        new SelectOption(values[0], title + " · " + first, values[0]),
        new SelectOption(values[1], title + " · " + second, values[1])
      ];
      final style = new LayoutStyle();
      style.width = LayoutAxis.grow();
      final editable = source.editableInsertion(mate, key);
      rows.push(new Keyed(prefix + key + "-" + session.mateRejectionRevision,
        new Select<String>(options, mate.insertion.value(key),
        value -> commit(() -> source.setInsertion(mate, key, value)),
        style, available() && editable, title)));
      if (!editable) rows.push(new Keyed(prefix + key + "-fx", new Text(title + " is driven by HXD")));
    }
    final axis = mate.axis.toUpperCase();
    choice("entrySide", "Enter from", "+" + axis, "−" + axis);
    quantity("twist", "Twist (°)", mate.twist, source.editableTwist(mate), "Free twist",
      value -> source.setTwist(mate, value));
    quantity("offset", "Axial offset (mm)", mate.offset, source.editableOffset(mate), "Free travel",
      value -> source.setOffset(mate, value, view.placementPose(mate.child)));
    if (mate.offset != null) {
      choice("parentEnd", "Parent end", "Entry", "Exit");
      choice("childEnd", "Child end", "Leading", "Trailing");
    }
    rows.push(new Keyed(prefix + "release",
      new Button("Release concentric mate", null,
      () -> commit(() -> source.releaseCoaxial(mate, view.placementPose(mate.child))), available())));
  }

  public static function appendPrismatic(rows:Array<Keyed>, session:ProjectDocumentSession, project:RecipeProject,
      joint:PrismaticJoint, blocked:Void->Bool):Void {
    final source = project.current.source;
    appendJoint(rows, session, project, joint.mate, joint.id, "Prismatic", "Position", "mm", "millimetres",
      joint.position, source.editableJointPosition(joint), value -> source.setJointPosition(joint, value), blocked);
  }

  public static function appendRevolute(rows:Array<Keyed>, session:ProjectDocumentSession, project:RecipeProject,
      joint:RevoluteJoint, blocked:Void->Bool):Void {
    final source = project.current.source;
    appendJoint(rows, session, project, joint.mate, joint.id, "Revolute", "Angle", "°", "degrees", joint.angle,
      source.editableJointAngle(joint), value -> source.setJointAngle(joint, value), blocked);
  }

  static function appendJoint(rows:Array<Keyed>, session:ProjectDocumentSession, project:RecipeProject,
      mate:CoaxialMate, id:String, kind:String, title:String, unit:String, units:String, value:Float, editable:Bool,
      edit:Float->Result<machinekit.authoring.RecipeDocument, String>, blocked:Void->Bool):Void {
    final view = project.current;
    final prefix = "joint-" + id + "-";
    function available():Bool return !blocked() && session.canSaveAssembly() && session.mechanical == project
      && project.current == view && session.scene.selectedId == RecipeScene.objectId(mate.child);
    rows.push(new Keyed(prefix + "heading", new Text('$kind joint #$id · mate #${mate.id}')));
    rows.push(new Keyed(prefix + "title",
      new Text('$title ($unit) · ' + (editable ? "Enter to apply" : "Driven by HXD"))));
    final input = new LayoutStyle();
    input.width = LayoutAxis.grow();
    input.height = LayoutAxis.fixed(32);
    rows.push(new Keyed(prefix + title.toLowerCase() + "-" + session.scene.contentRevision + "-"
      + session.mateRejectionRevision,
      new TextField("" + value, null, input, '$title in $units', enabled: available(), readOnly: !editable,
      onSubmit: text -> {
        if (!editable || !available()) return;
        switch project.apply(view.source, edit(Float.parse(text.trim().replace(",", ".")).unwrapOr(Math.NaN))) {
          case Ok(_): session.placementError = null;
          case Err(reason): session.rejectMateEdit(mate.id, reason);
        }
      })));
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
