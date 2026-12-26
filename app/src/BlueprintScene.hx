package app;

import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.PlacementFrames;
import componentkit.Blueprint.BlueprintPose;
import nativekit.scene.GeometryData;

/** Projects compiled ADR-006 `BlueprintAssemblySession` occurrences into live `EditorScene` meshes. */
class BlueprintScene {
  public static inline final OBJECT_PREFIX = "blueprint:";
  public static inline final VARIANT_PREFIX = "blueprint-variant:";
  public static inline final UNRESOLVED_PREFIX = "blueprint-unresolved:";

  public static function objectId(occurrenceId:String):String return OBJECT_PREFIX + occurrenceId;
  public static function variantKey(variantId:String):String return VARIANT_PREFIX + variantId;
  public static function unresolvedKey(occurrenceId:String):String return UNRESOLVED_PREFIX + occurrenceId;

  /** Map a scene/tree selection key or raw occurrence/variant ID to an inspectable blueprint target ID. */
  public static function targetId(session:BlueprintAssemblySession, selected:Null<String>):Null<String> {
    if (selected == null || selected == "" || selected == "scene") return null;
    final candidate = if (selected.startsWith(OBJECT_PREFIX)) selected.substr(OBJECT_PREFIX.length)
      else if (selected.startsWith(VARIANT_PREFIX)) selected.substr(VARIANT_PREFIX.length)
      else if (selected.startsWith(UNRESOLVED_PREFIX)) selected.substr(UNRESOLVED_PREFIX.length)
      else selected;
    if (session.occurrence(candidate) != null || session.unresolvedOccurrence(candidate) != null
      || session.variant(candidate) != null) return candidate;
    return null;
  }

  /**
   * Build `SceneObjectData` records and tessellated `GeometryData` meshes for every compiled occurrence,
   * transformed into world coordinates by each occurrence's `BlueprintPose`.
   */
  public static function prepare(session:BlueprintAssemblySession, generation:Int):{
    records:Array<SceneObjectData>,
    meshes:Map<String, GeometryData>
  } {
    final records:Array<SceneObjectData> = [];
    final meshes = new Map<String, GeometryData>();
    final assembly = session.assembly;
    if (assembly == null) return {records: records, meshes: meshes};
    for (occ in assembly.resolved) {
      final compiled = session.compiled(occ.id);
      if (compiled == null) continue;
      final meshKey = OBJECT_PREFIX + generation + ":" + occ.id + ":" + compiled.blueprintHash;
      if (isIdentityPose(occ.pose)) {
        records.push(CadSceneGeometry.preview(compiled.part.shape, objectId(occ.id), occ.label, meshKey, meshes));
      } else {
        final frame = BlueprintCompiler.poseToFrame(occ.pose);
        final placed = PlacementFrames.fromAssemblyFrame(frame).location.apply(compiled.part.shape);
        defer placed.close();
        records.push(CadSceneGeometry.preview(placed, objectId(occ.id), occ.label, meshKey, meshes));
      }
    }
    return {records: records, meshes: meshes};
  }

  static function isIdentityPose(pose:BlueprintPose):Bool {
    return pose.ox == 0.0 && pose.oy == 0.0 && pose.oz == 0.0
      && pose.xx == 1.0 && pose.xy == 0.0 && pose.xz == 0.0
      && pose.yx == 0.0 && pose.yy == 1.0 && pose.yz == 0.0
      && pose.zx == 0.0 && pose.zy == 0.0 && pose.zz == 1.0;
  }
}
