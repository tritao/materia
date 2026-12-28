package archkit;

import archkit.BuildingSheetInput.ViewportInput;
import archkit.ServiceReview.ServiceClash;
import bimkit.core.Building;
import bimkit.core.OrientedBox;
import drawingkit.Sheet.Viewport;

/**
 * Open, composable building-level extension hook for `archkit.Plan` (validation, clash detection,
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
