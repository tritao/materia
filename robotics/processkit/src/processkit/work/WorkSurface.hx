package processkit.work;

import robotkit.spatial.FrameTransform3;
import spatialkit.Transform3;

/**
 * A planar region of design/observed/work geometry to run a surface process
 * over. `frameId` is the frame this surface is registered against (e.g. a
 * BIM wall's frame or a robot's world frame); `surfaceFrameId` names this
 * surface's own local plane frame (+Z outward normal), and `frame_T_surface`
 * is the `frameId -> surfaceFrameId` edge a caller registers into a
 * `FrameTree3` (see `frameEdge()`). `boundary`/`exclusions`, and every
 * `Toolpath` a generator builds over this surface, are expressed directly
 * in `surfaceFrameId`.
 */
class WorkSurface {
  public final surfaceFrameId:String;
  public final exclusions:Array<Polygon2>;
  public final provenance:Provenance;

  public function new(public final id:WorkSurfaceId,
      public final frameId:String,
      public final frame_T_surface:Transform3,
      public final boundary:Polygon2,
      ?exclusions:Array<Polygon2>,
      public final tolerance:Float = 0.002,
      public final materialTag:String = "",
      ?provenance:Provenance,
      ?surfaceFrameId:String) {
    if (id == null || id == "") throw "WorkSurface requires a non-empty id";
    if (frameId == null || frameId == "") throw "WorkSurface requires a non-empty frame id";
    if (frame_T_surface == null) throw "WorkSurface requires a frame_T_surface transform";
    if (boundary == null) throw "WorkSurface requires a boundary polygon";
    if (!Math.isFinite(tolerance) || tolerance < 0.0) throw "WorkSurface tolerance must be finite and non-negative";
    this.surfaceFrameId = surfaceFrameId ?? id;
    this.exclusions = exclusions?.copy() ?? [];
    this.provenance = provenance ?? Provenance(id, SourceKind.Design);
  }

  /** The `frameId -> surfaceFrameId` registration edge, ready for `FrameTree3.add`. */
  public function frameEdge():FrameTransform3 return FrameTransform3(frameId, surfaceFrameId, frame_T_surface);
}
