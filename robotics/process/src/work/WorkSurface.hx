package materia.process.work;

import materia.robot.spatial.FrameTransform3;
import materia.spatial.Transform3;

/** Optional tolerance, material tag, provenance, and local frame name for `WorkSurface`. */
typedef WorkSurfaceOptions = {
  ?tolerance:Float,
  ?materialTag:String,
  ?provenance:Provenance,
  ?surfaceFrameId:String
}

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
  public final tolerance:Float;
  public final materialTag:String;
  public final surfaceFrameId:String;
  public final exclusions:Array<Polygon2>;
  public final provenance:Provenance;

  public function new(public final id:WorkSurfaceId,
      public final frameId:String,
      public final frame_T_surface:Transform3,
      public final boundary:Polygon2,
      ?exclusions:Array<Polygon2>,
      ?options:WorkSurfaceOptions) {
    final tolerance = options?.tolerance ?? 0.002;
    final materialTag = options?.materialTag ?? "";
    final provenance = options?.provenance;
    final surfaceFrameId = options?.surfaceFrameId;
    if (id == null || id == "") throw "WorkSurface requires a non-empty id";
    if (frameId == null || frameId == "") throw "WorkSurface requires a non-empty frame id";
    if (frame_T_surface == null) throw "WorkSurface requires a frame_T_surface transform";
    if (boundary == null) throw "WorkSurface requires a boundary polygon";
    if (!Math.isFinite(tolerance) || tolerance < 0.0) throw "WorkSurface tolerance must be finite and non-negative";
    this.tolerance = tolerance;
    this.materialTag = materialTag;
    this.surfaceFrameId = surfaceFrameId ?? id;
    this.exclusions = exclusions?.copy() ?? [];
    this.provenance = provenance ?? Provenance(id, SourceKind.Design);
  }

  /** The `frameId -> surfaceFrameId` registration edge, ready for `FrameTree3.add`. */
  public function frameEdge():FrameTransform3 return FrameTransform3(frameId, surfaceFrameId, frame_T_surface);
}
