package app;

import app.RecipeProject.RecipeProjection;
import cadkit.Shape;
import materia.assembly.AssemblyFrames;
import spatialkit.Transform3;
import cadkit.parametric.PlacementFrames;
import machinekit.assembly.InterferenceCheck;
import machinekit.assembly.InterferenceCheck.BoundedSolid;
import machinekit.assembly.InterferenceCheck.InterferenceReport;
import machinekit.assembly.PosedParts;
import machinekit.assembly.PosedParts.PartBox;

/**
 * Exact interference of one part at an uncommitted pose with the accepted assembly. Reports hold only pairs with that
 * part, named by occurrence path. Geometry failures make a report incomplete. A stale or invalid request throws.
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
   * Occurrence `id` carried by `motion` from its accepted pose. Every other occurrence stays at its accepted pose,
   * including parts mated to this one.
   */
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
