package materia.sim.blueprint.ui;

import app.core.project.AssemblyDocumentSurface;
import app.core.project.DocumentSessionSurface;
import app.core.project.PresentationSessionHost;
import app.core.project.PresentationSessionHost.PresentationSessionHosts;
import haxeon.ui.editing.EditHistory.EditOperation;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import std.Observable;
import materia.presentation.AssemblyPresentation;
import materia.presentation.AssemblyPresentation.ExplodeOffset;
import materia.presentation.AssemblyPresentation.PresentationView;
import materia.presentation.AssemblyPresentation.Procedure;
import materia.project.presentation.PresentationEdits;
import materia.project.presentation.PresentationEdits.AuthoredPresentation;
import materia.project.scene.PresentationCopies;

/** Per-session presentation state, authored presentation edits, and isolated procedure pose evaluation. */
class AssemblyPresentationStore implements PresentationSessionHost implements Observable {
  public var current(get, never):Null<AssemblyPresentation>;
  public var authored(get, never):Null<AuthoredPresentation>;

  var generated:Null<AssemblyPresentation> = null;
  var edits:Null<AuthoredPresentation> = null;
  var shown:Null<AssemblyPresentation> = null;

  public function new(final session:AssemblyDocumentSurface) {}

  public static function of(session:DocumentSessionSurface):AssemblyPresentationStore
    return PresentationSessionHosts.of(session) as? AssemblyPresentationStore
      ?? throw Exception("Document session is missing AssemblyPresentationStore");

  function get_current():Null<AssemblyPresentation> return shown;
  function get_authored():Null<AuthoredPresentation> return edits;

  public function adoptGenerated(value:Null<AssemblyPresentation>):Void generated = value;
  public function adoptAuthored(value:Null<AuthoredPresentation>):Void edits = value;
  public function setCurrent(value:Null<AssemblyPresentation>):Void shown = value;

  /** A separate kinematic state for procedure display; the live runtime is never edited. */
  public function jointPoses(overrides:Map<String, Float>):Map<String, AssemblyFrame> {
    final runtime = AssemblySessionRuntime.find(session)?.runtime;
    if (runtime == null) throw "Procedure requires an assembly runtime";
    final display = AssemblyState.fromModel(runtime.model, runtime.record());
    for (id => value in overrides) display.setJoint(id, value);
    final poses = Map<String, AssemblyFrame>();
    for (part in display.definition.occurrences) poses.set(part.id, display.worldPose(part.id));
    return poses;
  }

  /** Authored procedures cannot claim planner evidence. Generated originals remain read-only. */
  public function saveProcedure(procedure:Procedure):Void {
    final copied = PresentationCopies.procedure(procedure);
    final copy:Procedure = {
      id: copied.id,
      label: copied.label,
      kind: copied.kind,
      start: copied.start,
      steps: copied.steps,
      source: Authored
    };
    applyAuthored("Procedure authoring requires an assembly", "Save procedure " + copy.label, next -> {
      var found = false;
      for (index in 0...next.procedures.length) {
        if (next.procedures[index].id == copy.id) {
          next.procedures[index] = copy;
          found = true;
        }
      }
      if (!found) next.procedures.push(copy);
      return next;
    });
  }

  /** Replace an occurrence's generated offset with an undoable authored display offset. */
  public function saveOffset(offset:ExplodeOffset):Void {
    final copied = PresentationCopies.explodeOffset(offset);
    final copy:ExplodeOffset = {
      select: copied.select,
      direction: copied.direction,
      distance: copied.distance,
      stage: copied.stage,
      source: Authored
    };
    applyAuthored("Offset authoring requires an assembly", "Edit explode offset " + copy.select.occurrence, next -> {
      final nextExplode = [
        for (item in next.explode)
          if (item.select.occurrence != copy.select.occurrence || item.select.subtree != copy.select.subtree) item
      ];
      nextExplode.push(copy);
      return {
        schemaVersion: next.schemaVersion,
        definition: next.definition,
        views: next.views,
        explode: nextExplode,
        procedures: next.procedures
      };
    });
  }

  /** Save or update an authored view as one undoable display-only edit. */
  public function saveView(view:PresentationView):Void {
    final copy:PresentationView = PresentationCopies.view(view);
    copy.source = Authored;
    applyAuthored("View authoring requires a generated assembly", "Save presentation view " + copy.label, next -> {
      var found = false;
      for (index in 0...next.views.length) {
        if (next.views[index].id == copy.id) {
          next.views[index] = copy;
          found = true;
        }
      }
      if (!found) next.views.push(copy);
      return next;
    });
  }

  function applyAuthored(missingMessage:String, label:String,
      update:(AuthoredPresentation) -> AuthoredPresentation):Void {
    final definition = session.projectAssemblyDefinition;
    if (definition == null) throw missingMessage;
    final prior = edits;
    final cloned:AuthoredPresentation = prior == null ? PresentationEdits.empty(definition.id)
      : PresentationEdits.decode(PresentationEdits.encode(prior));
    final next = update(cloned);
    final merged = PresentationEdits.merge(definition, generated, next);
    final previous = shown;
    // The history outlives this store when a script reload keeps the document, so entries look the store up.
    final target = session;
    _ = target.document.apply(EditOperation(label, () -> {
      final store = of(target);
      store.adoptAuthored(next);
      store.setCurrent(merged);
    }, () -> {
      final store = of(target);
      store.adoptAuthored(prior);
      store.setCurrent(previous);
    }));
  }
}
