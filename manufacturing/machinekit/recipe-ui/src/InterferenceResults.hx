package machinekit.recipe.ui;

import machinekit.recipe.ui.RecipeHostSurface.RecipeSessionSurface;
import machinekit.recipe.ui.RecipeProject.RecipeProjection;
import cadkit.Shape;
import cadkit.parametric.PlacementFrames;
import haxeon.ui.Color;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.text.Text;
import machinekit.assembly.InterferenceCheck;
import machinekit.assembly.InterferenceCheck.BoundedSolid;
import machinekit.assembly.InterferenceCheck.InterferencePair;
import machinekit.assembly.InterferenceCheck.InterferenceReport;
import machinekit.assembly.PosedParts;
import machinekit.assembly.PosedParts.PartBox;
import machinekit.authoring.RecipeDocument;
import materia.assembly.AssemblyFrames;
import spatialkit.Transform3;

/** Inspector rows for the advisory interference result of the accepted assembly revision. */
class InterferenceResults {
  /** Longest list of each kind shown in the inspector. The summary counts all of them. */
  static inline final SHOWN = 50;
  /** Longest list of part names in the insertion advisory. */
  static inline final PREVIEW_SHOWN = 6;

  public static function summary(report:InterferenceReport):String {
    final found = report.interfering.length;
    var text = if (found == 0)(if (report.complete()) "No interference" else "No interference found") else found
      + (if (found == 1) " interfering pair" else " interfering pairs");
    text += " · " + report.checkedPairs + (report.checkedPairs == 1 ? " pair checked" : " pairs checked");
    if (report.allowed.length > 0) text += " · " + report.allowed.length + " within allowance";
    if (!report.complete()) {
      text = "Incomplete check · " + text + " · " + report.unchecked.length
        + " pairs unchecked, " + report.missing.length + " parts without geometry";
    }
    return text;
  }

  public static function describe(pair:InterferencePair, name:(String) -> String):String {
    var text = name(pair.a) + " / " + name(pair.b) + ": " + volume(pair.volume) + " mm³";
    if (pair.allowance > InterferenceCheck.VOLUME_TOLERANCE)
      text += " (allowance " + (Math.isFinite(pair.allowance) ? volume(pair.allowance) + " mm³" : "unlimited") + ")";
    return text;
  }

  static function volume(value:Float):String return value < 0.001 ? '$value' : '${value.roundTo(3)}';

  public static function append(rows:Array<Keyed>, session:RecipeSessionSurface, blocked:() -> Bool,
      warning:Color):Void {
    final revision = session.interferenceRevision;
    final report = session.interferenceReport();
    if (report == null) return;
    function name(id:String):String {
      final item = session.recipeScene.sceneObject(RecipeScene.objectId(id));
      return (item == null ? "" : item.label + " ") + "#" + id;
    }
    function line(key:String, message:String, ?color:Color):Void rows.push(Keyed(key,
      Text(message, null, color, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    line("interference-summary", summary(report), report.clear() ? null : warning);
    for (index => pair in report.interfering) {
      if (index < SHOWN) {
        rows.push(Keyed('interference-$revision-$index',
          Button(describe(pair, name), null, () -> {
            if (!blocked()) session.selectInterference(pair);
          }, !blocked())));
      }
    }
    for (index => pair in report.allowed) {
      if (index < SHOWN) {
        line('interference-allowed-$index',
          "Allowed · " + describe(pair, name));
      }
    }
    for (index => part in report.missing) {
      if (index < SHOWN) {
        line('interference-missing-$index',
          "No geometry · " + name(part.id) + ": " + part.reason, warning);
      }
    }
    for (index => pair in report.unchecked) {
      if (index < SHOWN) {
        line('interference-unchecked-$index',
          "Unchecked · " + name(pair.a) + " / " + name(pair.b) + ": " + pair.reason, warning);
      }
    }
  }

  /** Advisory rows for a pending insertion: colliding part names and whether the check is incomplete. No actions. */
  public static function appendPreview(rows:Array<Keyed>, session:RecipeSessionSurface, report:InterferenceReport,
      draft:Null<PartInsertion>, warning:Color):Void {
    function line(key:String, message:String, ?color:Color):Void rows.push(Keyed(key,
      Text(message, null, color, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    final names:Array<String> = [];
    final seen = Map<String, Bool>();
    for (pair in report.interfering) {
      for (path in [pair.a, pair.b]) {
        if (seen.exists(path)) continue;
        seen.set(path, true);
        if (draft != null && path == draft.id) {
          names.unshift(draft.label + " (preview)");
        }
        else {
          final item = session.recipeScene.sceneObject(RecipeScene.objectId(path));
          names.push((item == null ? "" : item.label + " ") + "#" + path);
        }
      }
    }
    if (names.length > 0) {
      var message = "Interference: " + names.slice(0, PREVIEW_SHOWN).join(", ");
      if (names.length > PREVIEW_SHOWN) message += " +" + (names.length - PREVIEW_SHOWN) + " more";
      line("insertion-interference", message, warning);
    } else if (report.complete()) line("insertion-interference", "No interference");
    if (!report.complete()) {
      line("insertion-interference-incomplete", "Incomplete interference check · "
        + report.unchecked.length + " pairs unchecked, " + report.missing.length + " parts without geometry", warning);
    }
  }
}

/**
 * Exact interference for a draft insertion or placement. Reports name pairs by occurrence path. Geometry failures
 * make a report incomplete. A stale or invalid request throws.
 *
 * Runs synchronously on the editor's thread. No native object outlives a call.
 */
class PlacementInterference {
  /** Detached boxes belong to a single placement gesture on one accepted projection. */
  final boxes:Map<String, PartBox> = [];

  public function new(public final current:RecipeProjection) {}

  /** The new part at the draft's current pose. Its ID in the report is `draft.id`. */
  public function insertion(draft:PartInsertion):InterferenceReport {
    if (!draft.isOn(current)) throw Exception("Stale part insertion");
    var placed:Null<Shape> = null;
    function release():Void placed?.close();
    defer release();
    // Linked parts declare no engagement, so the new part has no allowances.
    return InterferenceCheck.against({id: draft.id,
      box: () -> draft.solidBox(),
      borrow: () -> {
        final shape = draft.placedSolid();
        placed = shape;
        return shape;
      }
    }, others(null));
  }

  /**
   * Solve a settled drag with the same recipe edit used on release. The temporary projection owns
   * all measured solids. Only detached relative transforms and the report reach the viewport.
   */
  public function group(id:String, source:RecipeDocument):{motions:Map<String, Transform3>, report:InterferenceReport} {
    if (current.isClosed() || current.assembly == null) throw Exception("No assembly to check");
    final candidate = RecipeProjection.prepare(source, null);
    defer candidate.dispose();
    final assembly = candidate.assembly ?? throw Exception("No preview assembly");
    final motions = Map<String, Transform3>();
    final moving:Array<BoundedSolid> = [];
    final stationary:Array<BoundedSolid> = [];
    final ids = Map<String, String>();
    for (entry in assembly.occurrences()) {
      final path = entry.path;
      ids.set(path, entry.occurrenceId);
      final before = PlacementFrames.toAssemblyFrame(current.placementPose(entry.occurrenceId));
      final after = PlacementFrames.toAssemblyFrame(candidate.placementPose(entry.occurrenceId));
      final delta = AssemblyFrames.compose(after, AssemblyFrames.inverse(before));
      final moved = path == id || Math.abs(delta.x) + Math.abs(delta.y) + Math.abs(delta.z) > 1e-8
        || Math.abs(delta.qx) + Math.abs(delta.qy) + Math.abs(delta.qz) > 1e-12;
      if (moved) motions.set(entry.occurrenceId, AssemblyFrames.toTransform(delta));
      final borrow = () -> candidate.occurrenceInstance(path).shape();
      final solid:BoundedSolid = {id: path, box: () -> InterferenceCheck.boxOf(borrow()), borrow: borrow};
      if (moved) moving.push(solid);
      else stationary.push(solid);
    }
    if (!ids.exists(id) || current.assembly.occurrences().exists(item -> !ids.exists(item.path)))
      throw Exception("Placement changed assembly membership");
    final report = InterferenceCheck.movingGroup(moving, stationary,
      (a, b) -> assembly.engagementAllowance(ids.get(a) ?? a, ids.get(b) ?? b));
    return {motions: motions, report: report};
  }

  /** Fast path for a placement with no downstream occurrences. */
  public function move(id:String, motion:Transform3):InterferenceReport {
    final assembly = current.assembly;
    if (current.isClosed() || assembly == null) throw Exception("No assembly to check");
    final frame = AssemblyFrames.fromTransform(Transform3.checked(motion));
    final member = assembly.occurrence(id);
    var placed:Null<Shape> = null;
    function release():Void placed?.close();
    defer release();
    final ids = [for (entry in assembly.occurrences()) entry.path => entry.occurrenceId];
    return InterferenceCheck.against({id: id,
      box: () -> PosedParts.carried(box(id), frame),
      borrow: () -> {
        final plain = InterferenceCheck.plain(current.occurrenceInstance(id).shape());
        defer plain.close();
        final shape = PlacementFrames.fromAssemblyFrame(frame).location.apply(plain);
        placed = shape;
        return shape;
      }
    }, others(id), (_, other) -> assembly.engagementAllowance(member.occurrenceId, ids.get(other) ?? other));
  }

  function others(moving:Null<String>):Array<BoundedSolid> {
    final assembly = current.assembly ?? throw Exception("No assembly to check");
    return [for (entry in assembly.occurrences()) if (entry.path != moving) {
      id: entry.path,
      box: () -> box(entry.path),
      borrow: () -> current.occurrenceInstance(entry.path).shape()
    }];
  }

  function box(path:String):PartBox {
    final known = boxes.get(path);
    if (known != null) return known;
    final found = InterferenceCheck.boxOf(current.occurrenceInstance(path).shape());
    boxes.set(path, found);
    return found;
  }
}
