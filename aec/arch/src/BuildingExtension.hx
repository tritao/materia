package materia.arch;

import materia.arch.BuildingSheetInput.ViewportInput;
import materia.arch.ServiceReview.ServiceClash;
import materia.bim.core.Building;
import materia.bim.core.OrientedBox;
import materia.drawing.Sheet.Viewport;

/**
 * Open, composable building-level extension hook for `materia.arch.Plan` (validation, clash detection,
 * and custom sheet viewports). Multiple domain or external plugin extensions can be attached to a
 * `Plan` alongside an optional structural `FramingExtension`.
 */
interface BuildingExtension {
  /** Stable identifier for this building extension (e.g. `"mep.rules"`, `"acoustics"`). */
  function id():String;

  /** Validates a resolved `Building`, returning `Err(reason)` on failure. */
  function validateBuilding(building:Building):Result<Void, String>;

  /** Contributes additional obstacle boxes or service clashes during `ServiceReview.clashes`. */
  function collectServiceClashes(building:Building, boxes:Array<OrientedBox>, clashes:Array<ServiceClash>):Void;

  /** Produces a custom sheet viewport for `view`, or returns null if not handled by this extension. */
  function customViewport(plan:Plan, view:ViewportInput):Null<Viewport>;
}
