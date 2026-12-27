package app.blueprint;

import app.blueprint.RecipeProject.RecipeProjection;
import cadkit.Shape;
import cadkit.parametric.PlacementFrames;
import machinekit.assembly.InterferenceCheck;
import machinekit.assembly.InterferenceCheck.BoundedSolid;
import machinekit.assembly.InterferenceCheck.InterferenceReport;
import machinekit.assembly.PosedParts;
import machinekit.assembly.PosedParts.PartBox;
import machinekit.authoring.RecipeDocument;
import materia.assembly.AssemblyFrames;
import spatialkit.Transform3;

/**
 * Exact interference for a draft insertion or placement. Reports name pairs by occurrence path. Geometry failures make a report incomplete. A stale or invalid request throws.
 *
 * Runs synchronously on the editor's thread. No native object outlives a call.
 */
class PlacementInterference {
  /** Detached boxes belong to a single placement gesture on one accepted projection. */
  final boxes:Map<String, PartBox> = [];
  public final current:RecipeProjection;

  public function new(current:RecipeProjection) {
    this.current = current;
  }

  /** The new part at the draft's current pose. Its ID in the report is `draft.id`. */
  public function insertion(draft:PartInsertion):InterferenceReport {
    if (!draft.isOn(current)) throw new Exception("Stale part insertion");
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
    if (current.isClosed() || current.assembly == null) throw new Exception("No assembly to check");
    final candidate = RecipeProjection.prepare(source, null);
    defer candidate.dispose();
    final assembly = candidate.assembly ?? throw new Exception("No preview assembly");
    final motions = new Map<String, Transform3>();
    final moving:Array<BoundedSolid> = [], stationary:Array<BoundedSolid> = [];
    final ids = new Map<String, String>();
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
      throw new Exception("Placement changed assembly membership");
    final report = InterferenceCheck.movingGroup(moving, stationary,
      (a, b) -> assembly.engagementAllowance(ids.get(a) ?? a, ids.get(b) ?? b));
    return {motions: motions, report: report};
  }

  /** Fast path for a placement with no downstream occurrences. */
  public function move(id:String, motion:Transform3):InterferenceReport {
    final assembly = current.assembly;
    if (current.isClosed() || assembly == null) throw new Exception("No assembly to check");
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
    final assembly = current.assembly ?? throw new Exception("No assembly to check");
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
