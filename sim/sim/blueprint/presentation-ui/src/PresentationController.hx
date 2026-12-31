package materia.sim.blueprint.presentation.ui;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.presentation.AssemblyPresentation;
import materia.presentation.AssemblyPresentation.SectionPlane;
import materia.project.presentation.CompiledPresentation;
import materia.project.presentation.PresentationEvaluator;
import std.Observable;

/** A temporary cut shown instead of the view's own sections; it is never part of the presentation record. */
typedef InspectionSection = {
  /** In assembly coordinates; empty hides the view's own sections. */
  var planes:Array<SectionPlane>;
  /** The camera state to return to when the inspection closes; null when it did not move the camera. */
  var camera:Null<Array<Float>>;
}

/** Each viewport owns one cursor; changes derive display state and never edit engineering state. */
class PresentationController implements Observable {
  final compiled:CompiledPresentation;
  final sourceDefinition:AssemblyDefinition;
  final sourceRecord:AssemblyPresentation;
  public final definition:AssemblyDefinition;
  public final record:AssemblyPresentation;
  public private(set) var cursor:PresentationCursor;
  public private(set) var animating:Bool = false;
  /** The cut in place of the view's own sections, or null to show the view as authored. */
  var inspection:Null<InspectionSection> = null;
  static inline final MOTION_SECONDS:Float = 0.6;
  public function new(definition:AssemblyDefinition, record:AssemblyPresentation) {
    sourceDefinition = definition;
    sourceRecord = record;
    compiled = CompiledPresentation(definition, record);
    this.definition = compiled.definition;
    this.record = compiled.record;
    cursor = PresentationEvaluator.reset(this.record);
  }
  /** Binding identity belongs to the published source; evaluation owns an independent snapshot. */
  public function matchesSource(record:Null<AssemblyPresentation>, definition:Null<AssemblyDefinition>):Bool
    return sourceRecord == record && sourceDefinition == definition;
  public function matchesDefinition(definition:AssemblyDefinition):Bool return sourceDefinition == definition;
  public function retainCursor(previous:PresentationController):Void {
    if (!restoreCursor(previous.cursor)) return;
    animating = previous.animating;
    inspection = previous.inspection;
  }
  /** Adopts a cursor if this record still has its view and procedure step; returns whether it did. */
  public function restoreCursor(next:PresentationCursor):Bool {
    if (!record.views.any(v -> v.id == next.view)) return false;
    if (next.procedure != null
      && !record.procedures.any(p -> p.id == next.procedure && p.steps.length >= next.step)) {
      return false;
    }
    cursor = PresentationCursor(next.view, next.explode, next.procedure, next.step, next.progress);
    return true;
  }
  /**
   * Shows `planes` (assembly coordinates) instead of the view's own sections until the inspection closes or a view is
   * chosen. `camera` is the state before the inspection moved it; moving to another cut keeps the first one.
   */
  public function showInspection(planes:Array<SectionPlane>, ?camera:Array<Float>):Void {
    final current = inspection;
    final returnTo = current?.camera;
    inspection = {planes: planes, camera: returnTo ?? camera};
  }
  /** Ends an inspection and returns the camera to restore. Without one, hides the view's own sections until it is chosen again. */
  public function closeInspection():Null<Array<Float>> {
    final current = inspection;
    final camera = current?.camera;
    inspection = camera == null ? {planes: [], camera: null} : null;
    return camera;
  }
  public function reset():Void {
    animating = false;
    inspection = null;
    cursor = PresentationEvaluator.reset(record);
  }
  public function selectView(id:String):Void {
    for (view in record.views) {
      if (view.id == id) {
        animating = false;
        inspection = null;
        cursor = PresentationCursor(id, view.explode, null, 0, 0);
        return;
      }
    }
    throw 'Unknown presentation view "$id"';
  }
  public function setExplode(value:Float):Void {
    if (!Math.isFinite(value) || value < 0 || value > 1) throw "Explode must be in 0..1";
    if (cursor.explode != value) {
      cursor = PresentationCursor(cursor.view, value, cursor.procedure, cursor.step, cursor.progress);
    }
  }
  public function selectedProcedure():Null<Procedure> {
    for (procedure in record.procedures) {
      if (procedure.id == cursor.procedure) return procedure;
    }
    return null;
  }
  public function selectProcedure(id:Null<String>):Void {
    if (id != null && !record.procedures.any(p -> p.id == id)) throw 'Unknown procedure "$id"';
    animating = false;
    cursor = PresentationCursor(cursor.view, 0, id, 0, 0);
  }
  public function restart():Void {
    animating = false;
    cursor = PresentationCursor(cursor.view, cursor.explode, cursor.procedure, 0, 0);
  }
  public function previous():Void {
    animating = false;
    cursor = PresentationCursor(cursor.view, cursor.explode, cursor.procedure,
      Math.max(0, cursor.step - 1).toInt(), 0);
  }
  public function failedMovement():Bool {
    final procedure = selectedProcedure();
    if (procedure == null || cursor.step >= procedure.steps.length) return false;
    return materia.presentation.StepMotions.failed(procedure.steps[cursor.step].action);
  }
  public function next(animate:Bool = true):Void {
    final procedure = selectedProcedure();
    if (procedure == null || cursor.step >= procedure.steps.length || animating || failedMovement()) return;
    final moving = materia.presentation.StepMotions.members(procedure.steps[cursor.step].action).length > 0;
    if (animate && moving) {
      animating = true;
      cursor = PresentationCursor(cursor.view, cursor.explode, cursor.procedure, cursor.step, 0);
    } else {
      cursor = PresentationCursor(cursor.view, cursor.explode, cursor.procedure, cursor.step + 1, 0);
    }
  }
  /** Host time is explicit so transport and animation are reproducible in tests. */
  public function advance(seconds:Float):Bool {
    if (!animating) return false;
    if (!Math.isFinite(seconds) || seconds < 0) throw "Invalid procedure frame duration";
    var progress = Math.min(1, cursor.progress + seconds / MOTION_SECONDS);
    var step = cursor.step;
    if (progress >= 1) {
      step++;
      progress = 0;
      animating = false;
    }
    cursor = PresentationCursor(cursor.view, cursor.explode, cursor.procedure, step, progress);
    return true;
  }
  public function evaluate(solved:Map<String, AssemblyFrame>, fingerprint:String,
      playing:Bool = false):PresentationFrame {
    final frame = compiled.evaluate(solved, cursor, fingerprint, playing);
    final cut = inspection;
    if (cut == null) return frame;
    var display:Null<AssemblyFrame> = null;
    for (view in record.views) {
      if (view.id == frame.view) display = view.displayTransform;
    }
    final shown = display ?? AssemblyFrames.identity();
    final sections = [for (plane in cut.planes) {
      final p = AssemblyFrames.transformPoint(shown, plane.point.x, plane.point.y, plane.point.z);
      final n = AssemblyFrames.transformVector(shown, plane.normal.x, plane.normal.y, plane.normal.z);
      {
        occurrence: null,
        point: AssemblyVector(p.x, p.y, p.z),
        normal: AssemblyVector(n.x, n.y, n.z)
      };
    }];
    return {
      view: frame.view,
      poses: frame.poses,
      visibility: frame.visibility,
      highlight: frame.highlight,
      jointOverrides: frame.jointOverrides,
      sections: sections,
      camera: frame.camera,
      activeStep: frame.activeStep,
      evidence: frame.evidence
    };
  }
}
