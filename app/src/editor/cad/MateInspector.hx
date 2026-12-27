package app.editor.cad;

import app.blueprint.PartInsertion;
import app.blueprint.PlacementGizmo;
import app.blueprint.RecipeProject;
import app.blueprint.RecipeScene;
import app.project.ProjectDocumentSession;
import app.ui.EditorPerspectiveViewport;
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
import machinekit.authoring.JointControls;
import machinekit.authoring.PrismaticJoint;
import machinekit.authoring.RevoluteJoint;

private typedef ConcentricEdits = {
  final available:() -> Bool;
  final editableInsertion:(String) -> Bool;
  final editableTwist:Bool;
  final editableOffset:Bool;
  final setInsertion:(String, String) -> Void;
  final setTwist:(Null<Float>) -> Void;
  final setOffset:(Null<Float>) -> Void;
  final release:() -> Void;
}

/** Bind each control to the exact projection used to display its starting value. */
class MateInspector {
  /** Distinguish the motion left by directed mates from the coordinates a user can drag. */
  public static function appendFreedom(rows:Array<Keyed>, source:machinekit.authoring.RecipeDocument, id:String):Void {
    final status = machinekit.authoring.PlacementFreedom.describe(source, id);
    if (status == null) return;
    final joint = status.joint;
    if (joint != null) {
      final motion = joint.control.prismatic ? "Slide" : "Turn";
      rows.push(new Keyed("joint-motion",
        new Text('Joint motion · $motion' + (joint.editable ? "" : " · Driven by HXON"))));
      return;
    }
    final motions = [for (motion in status.freedoms) switch motion {
      case Translate(axis): axis.toUpperCase();
      case Rotate(axis): "R" + axis.toUpperCase();
      case Slide(_, _): "Slide";
      case Turn(_, _): "Turn";
    }];
    final parent = source.placementParent(id);
    final summary = parent != null ? 'Rigidly attached to #$parent' : motions.length == 0 ? "Fully constrained by mates"
      : "Free under mates (" + motions.length + ") · " + motions.join(", ");
    rows.push(new Keyed("mate-freedom", new Text(summary)));
    final handles:Array<String> = [];
    final formulas:Array<String> = [];
    for (handle in status.handles) {
      switch handle.state {
        case Editable(_): handles.push(handle.axis.toUpperCase());
        case Formula: formulas.push(handle.axis.toUpperCase());
        default:
      }
    }
    final direct = handles.length == 0 ? "None" : handles.join(", ");
    rows.push(new Keyed("placement-handles", new Text((parent == null ? "Direct edits · " : "Parent axes · ") + direct
      + (formulas.length == 0 ? "" : " · HXON · " + formulas.join(", ")))));
  }

  public static function appendConcentric(rows:Array<Keyed>, session:ProjectDocumentSession, project:RecipeProject,
      mate:CoaxialMate, blocked:() -> Bool):Void {
    final view = project.current;
    final source = view.source;
    final scene = session.scene;
    function available():Bool return !blocked() && session.canSaveAssembly() && session.mechanical == project
      && project.current == view && scene.selectedId == RecipeScene.objectId(mate.child);
    function commit(edit:() -> Result<machinekit.authoring.RecipeDocument, String>):Void {
      if (!available()) return;
      switch project.apply(source, edit()) {
        case Ok(_): session.placementError = null;
        case Err(reason): session.rejectMateEdit(mate.id, reason);
      }
    }
    concentricControls(rows, session, mate, "coaxial-" + mate.id + "-", {
      available: available,
      editableInsertion: key -> source.editableInsertion(mate, key),
      editableTwist: source.editableTwist(mate),
      editableOffset: source.editableOffset(mate),
      setInsertion: (key, value) -> commit(() -> source.setInsertion(mate, key, value)),
      setTwist: value -> commit(() -> source.setTwist(mate, value)),
      setOffset: value -> commit(() -> source.setOffset(mate, value, view.placementPose(mate.child))),
      release: () -> commit(() -> source.releaseCoaxial(mate, view.placementPose(mate.child)))
    });
  }

  /** The draft solves locally. Only Place part publishes the resulting mate. */
  public static function appendPending(rows:Array<Keyed>, session:ProjectDocumentSession, draft:PartInsertion,
      mate:CoaxialMate, enabled:() -> Bool):Void {
    function available():Bool return enabled() && draft.live(session) && draft.pendingMate == mate;
    function preview(edit:() -> Result<Bool, String>):Void {
      if (!available()) return;
      switch edit() {
        case Ok(_): session.placementError = null;
        case Err(reason): session.rejectEdit("Concentric mate · " + reason);
      }
    }
    concentricControls(rows, session, mate, "placing-concentric-", {available: available,
      editableInsertion: _ -> true,
      editableTwist: true,
      editableOffset: mate.offset != null || draft.free(PlacementGizmo.axes.indexOf(mate.axis)),
      setInsertion: (key, value) -> preview(() -> draft.setInsertion(key, value)),
      setTwist: value -> preview(() -> draft.setTwist(value)),
      setOffset: value -> preview(() -> draft.setOffset(value)),
      release: () -> {
        if (!available()) return;
        draft.releaseCylinder();
        session.placementError = null;
      }
    });
  }

  static function concentricControls(rows:Array<Keyed>, session:ProjectDocumentSession, mate:CoaxialMate,
      prefix:String, edits:ConcentricEdits):Void {
    final scene = session.scene;
    final parent = scene.object(RecipeScene.objectId(mate.parent));
    final available = edits.available;
    rows.push(new Keyed(prefix + "heading",
      new Text("Concentric · Travel " + mate.axis.toUpperCase() + " · " + (parent?.label ?? mate.parent))));
    function quantity(key:String, title:String, value:Null<Float>, editable:Bool, unlock:String,
        edit:(Null<Float>) -> Void):Void {
      final id = prefix + key + "-";
      if (!editable && value == null) {
        rows.push(new Keyed(id + "driven", new Text(title + " · Travel already driven")));
        return;
      }
      rows.push(new Keyed(id + "title", new Text(title + (editable ? " · Enter to apply" : " · Driven by HXON"))));
      final input = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.fixed(32)};
      rows.push(new Keyed(id + scene.contentRevision + "-" + session.mateRejectionRevision + "-" + value,
        new TextField(value == null ? "" : "" + value, null, input, title, placeholder: "Free",
        enabled: available(), readOnly: !editable, onSubmit: text -> {
          if (editable) {
            edit(text.trim() == ""
              ? null : Float.parse(text.trim().replace(",", ".")).unwrapOr(Math.NaN));
          }
        })));
      if (value != null && editable) {
        rows.push(new Keyed(id + "unlock",
          new Button(unlock, null, () -> edit(null), available())));
      }
    }
    function choice(key:String, title:String, first:String, second:String):Void {
      final values = Insertion.options(key);
      final options = [
        new SelectOption(values[0], title + " · " + first, values[0]),
        new SelectOption(values[1], title + " · " + second, values[1])
      ];
      final style = new LayoutStyle();
      style.width = LayoutAxis.grow();
      final editable = edits.editableInsertion(key);
      rows.push(new Keyed(prefix + key + "-" + session.mateRejectionRevision,
        new Select<String>(options, mate.insertion.value(key),
        value -> edits.setInsertion(key, value),
        style, available() && editable, title)));
      if (!editable) rows.push(new Keyed(prefix + key + "-fx", new Text(title + " is driven by HXON")));
    }
    final axis = mate.axis.toUpperCase();
    choice("entrySide", "Enter from", "+" + axis, "−" + axis);
    quantity("twist", "Twist (°)", mate.twist, edits.editableTwist, "Free twist", edits.setTwist);
    quantity("offset", "Axial offset (mm)", mate.offset, edits.editableOffset, "Free travel", edits.setOffset);
    if (mate.offset != null) {
      choice("parentEnd", "Parent end", "Entry", "Exit");
      choice("childEnd", "Child end", "Leading", "Trailing");
    }
    rows.push(new Keyed(prefix + "release",
      new Button("Release concentric mate", null,
      edits.release, available())));
  }

  public static function appendPrismatic(rows:Array<Keyed>, session:ProjectDocumentSession, project:RecipeProject,
      joint:PrismaticJoint, blocked:() -> Bool):Void
    appendJoint(rows, session, project, joint.mate, "Prismatic", "Position", "mm", "millimetres", blocked);

  public static function appendRevolute(rows:Array<Keyed>, session:ProjectDocumentSession, project:RecipeProject,
      joint:RevoluteJoint, blocked:() -> Bool):Void
    appendJoint(rows, session, project, joint.mate, "Revolute", "Angle", "°", "degrees", blocked);

  static function appendJoint(rows:Array<Keyed>, session:ProjectDocumentSession, project:RecipeProject,
      mate:CoaxialMate, kind:String, title:String, unit:String, units:String, blocked:() -> Bool):Void {
    final view = project.current;
    final source = view.source;
    final joint = JointControls.forMate(source, mate.id);
    if (joint == null) return;
    final prefix = "joint-" + joint.id + "-";
    function available():Bool return !blocked() && session.canSaveAssembly() && session.mechanical == project
      && project.current == view && session.scene.selectedId == RecipeScene.objectId(mate.child);
    function commit(edit:() -> Result<machinekit.authoring.RecipeDocument, String>):Void {
      if (!available()) return;
      switch project.apply(source, edit()) {
        case Ok(_): session.placementError = null;
        case Err(reason): session.rejectMateEdit(mate.id, reason);
      }
    }
    function number(text:String):Float return Float.parse(text.trim().replace(",", ".")).unwrapOr(Math.NaN);
    function field(key:String, value:String, placeholder:String, editable:Bool, submit:(String) -> Void):Void {
      final input = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.fixed(32)};
      rows.push(new Keyed(prefix + key + "-" + session.scene.contentRevision + "-" + session.mateRejectionRevision,
        new TextField(value, null, input, placeholder, enabled: available(), readOnly: !editable,
        onSubmit: text -> {
          if (editable && available()) submit(text);
        })));
    }
    rows.push(new Keyed(prefix + "heading", new Text('$kind joint #${joint.id} · mate #${mate.id}')));
    final editable = JointControls.editableValue(source, joint);
    rows.push(new Keyed(prefix + "title",
      new Text('$title ($unit) · ' + (editable ? "Enter to apply" : "Driven by HXON"))));
    field(title.toLowerCase(), "" + joint.value, '$title in $units', editable,
      text -> commit(() -> JointControls.setValue(source, joint, number(text))));
    for (limit in [
      {key: "lower", label: "Lower limit", value: joint.lower},
      {key: "upper", label: "Upper limit", value: joint.upper}
    ]) {
      final open = JointControls.editableLimit(source, joint, limit.key);
      rows.push(new Keyed(prefix + limit.key + "-title",
        new Text('${limit.label} ($unit) · ' + (open ? "Blank for none" : "Driven by HXON"))));
      final value = limit.value;
      field(limit.key, value == null ? "" : "" + value, '${limit.label} in $units', open,
        text -> commit(() -> JointControls.setLimit(source, joint, limit.key,
        text.trim() == "" ? null : number(text))));
    }
    function remove(reset:Bool):Void
      commit(() -> JointControls.remove(source, joint, view.placementPose(mate.child), reset));
    rows.push(new Keyed(prefix + "remove", new Button("Remove joint, keep pose", null, () -> remove(false),
      available() && editable)));
    if (joint.value != 0) {
      rows.push(new Keyed(prefix + "reset",
        new Button("Remove joint and reset to zero", null, () -> remove(true), available() && editable)));
    }
  }

  public static function append(rows:Array<Keyed>, session:ProjectDocumentSession, project:RecipeProject,
      mate:FaceMate, blocked:() -> Bool, ?viewport:EditorPerspectiveViewport):Void {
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
        edit:(String) -> FaceMateEdit):Void {
      final literal = source.editableMateField(mate, key);
      // Select retains its last pick until the supplied value changes. Recreate it on rejection.
      rows.push(new Keyed(prefix + key + "-" + session.mateRejectionRevision,
        new Select<String>(options, current, value -> commit(edit(value)), field(),
        available() && literal, label)));
      if (!literal) rows.push(new Keyed(prefix + key + "-fx", new Text(label + " is driven by HXON")));
    }
    rows.push(new Keyed(prefix + "heading", new Text('Face mate #${mate.id} · $axis = $position mm')));
    final parents:Array<SelectOption<String>> = [];
    for (b in source.document.roots[0].children) {
      if (b.id != null && b.id != mate.child
        && (source.binding.isMember(b.kind)
        || (b.kind == "linkedPart" && session.scene.object(RecipeScene.objectId(b.id)) != null))) {
        parents.push(new SelectOption(b.id, "Parent · " + b.labels[0] + " #" + b.id, b.id));
      }
    }
    choice("parent", "Parent", parents, mate.parent, id -> SetParent(id));
    final picking = viewport?.activeMatePick();
    if (viewport != null && picking != null && picking.reparenting?.id == mate.id) {
      rows.push(new Keyed(prefix + "pick-message", new Text(picking.message)));
      rows.push(new Keyed(prefix + "pick-cancel", new Button("Cancel parent pick", null, () -> {
        if (viewport.activeMatePick() == picking) viewport.cancelDrag();
      }, true)));
    } else {
      final pickable = picking == null && viewport != null && available() && source.editableMateField(mate, "parent");
      rows.push(new Keyed(prefix + "pick-parent", new Button("Pick parent face", null, () -> {
        if (viewport != null && viewport.activeMatePick() == null && available())
          viewport.beginMatePick(app.blueprint.MatePickTool.forFaceParent(session, project, mate, blocked));
      }, pickable)));
    }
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
      new Text(editable ? "Gap (mm) · Enter to apply" : "Gap (mm) · Driven by HXON")));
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
