package app.editor.cad;

import app.blueprint.RecipeProject;
import app.blueprint.RecipeScene;
import app.project.ProjectDocumentSession;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.text.Text;
import machinekit.authoring.AssemblyRelations.AssemblyRelation;

/** Navigation within the current accepted recipe. Selecting a counterpart never edits the recipe. */
class RelationsInspector {
  static function describe(rule:AssemblyRelation):String {
    final id = "#" + rule.id;
    return switch rule.kind {
      case Fixed: 'Fixed mate $id';
      case Face(axis): 'Face mate $id · ' + axis.toUpperCase();
      case Pattern: 'Pattern $id';
      case Concentric(axes, joint):
        final motion = joint == null ? "" : ' · ${joint.type} #${joint.id}';
        'Concentric $id · ' + axes.join("").toUpperCase() + motion;
    };
  }

  public static function append(rows:Array<Keyed>, session:ProjectDocumentSession, project:RecipeProject,
      select:(String) -> Void, blocked:() -> Bool):Void {
    final view = project.current;
    final assembly = view.assembly;
    final selected = session.scene.selectedId;
    final path = view.memberOf(selected);
    if (assembly == null || path == null) return;
    final relations = assembly.relations;
    final incoming = relations.dependsOn(path);
    final outgoing = relations.usedBy(path);
    if (incoming.length == 0 && outgoing.length == 0) return;
    function text(key:String, label:String):Void rows.push(Keyed("relations-" + key,
      Text(label, null, null, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    function available():Bool return !blocked() && session.mechanical == project && project.current == view
      && session.scene.selectedId == selected && session.patternDraft == null;
    function link(key:String, target:String, label:String):Void {
      rows.push(Keyed("relations-go-" + key, Button(label, null, () -> {
        if (available()) select(target);
      }, available())));
    }
    function occurrence(key:String, other:String):Void {
      final target = RecipeScene.objectId(other);
      final label = session.scene.object(target)?.label ?? other;
      link(key, target, '$label · #$other');
    }
    text("heading", "Relations");
    for (rule in incoming) {
      text("in-" + rule.id, "Depends on · " + describe(rule));
      occurrence("in-" + rule.id, rule.parent);
    }
    for (rule in outgoing) {
      final key = "out-" + rule.id;
      text(key, "Used by · " + describe(rule));
      // Large patterns already have an expandable group in the hierarchy.
      if (rule.children.length == 0) text(key + "-empty", "No active copies");
      else if (rule.children.length == 1) occurrence(key, rule.children[0]);
      else link(key, "recipe-pattern:" + rule.id, 'Show ${rule.children.length} copies · #${rule.id}');
    }
    final impact = relations.impact(path);
    final direct = impact.direct.length;
    final additional = impact.transitive.length;
    // Without direct dependents there are no transitive ones.
    if (direct > 0) {
      text("reach",
        'May affect $direct directly' + (additional > 0 ? ' · $additional more indirectly' : ""));
    }
  }
}
