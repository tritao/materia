package simkit.blueprint.ui;

import app.core.editor.viewport.ViewportHandleGizmo;
import app.core.ui.PerspectiveCamera;
import app.core.ui.PerspectiveCamera.PerspectiveScreenPoint;
import app.core.ui.SceneSurface;
import cadkit.scene.CadSceneGeometry;
import componentkit.Blueprint.BlueprintPose;
import projectkit.authoring.ComponentAssembly.AssemblyParameterState;
import projectkit.authoring.ComponentAssembly.ResolvedOccurrence;
import simkit.blueprint.ui.BlueprintViewportHandles.DimensionHandle3D;

private typedef DimensionCandidate = {
  final param:AssemblyParameterState;
  final value:Float;
  final min:Float;
  final max:Float;
  final dimension:String;
  final isInt:Bool;
  final axisIndex:Int;
  final fallbackAxes:Array<Int>;
  final priority:Int;
  final order:Int;
}

/** Finds the length parameters of the selected occurrence that a drag can set, and places a handle for each. */
class BlueprintDimensionHandles {
  static inline final HIT_RADIUS_PX:Float = 14.0;
  static inline final HANDLE_SCREEN_PX:Float = 78.0;
  static inline final MIN_HANDLE_LENGTH_M:Float = 0.045;
  static inline final MAX_HANDLE_LENGTH_M:Float = 0.45;

  public function new(final blueprint:BlueprintAssemblySession, final scene:SceneSurface,
      final solids:BlueprintOccurrenceSolids) {}

  /**
   * Compute up to 3 orthogonal 3D parametric dimension handles (`X`, `Y`, `Z`) on the outer faces
   * of the currently selected blueprint occurrence using its resolved world `BlueprintPose` and
   * compiled (or live Manifold preview) bounds.
   */
  public function handles(camera:PerspectiveCamera, height:Float, hoveredKey:Null<String>,
      activeKey:Null<String>):Array<DimensionHandle3D> {
    final assembly = blueprint.evaluated();
    if (assembly == null) return [];

    final selectedTarget = BlueprintScene.targetId(blueprint, scene.selectedId);
    if (selectedTarget == null) return [];

    var occ:Null<ResolvedOccurrence> = assembly.occurrence(selectedTarget);
    final targetId = selectedTarget;
    if (occ == null) {
      final variant = assembly.variant(selectedTarget);
      if (variant != null) {
        for (candidate in assembly.resolved) {
          if (candidate.variantId == variant.id) {
            occ = candidate;
            break;
          }
        }
      }
    }
    if (occ == null) return [];

    final params = switch blueprint.inspect(targetId) {
      case Ok(list): list;
      case Err(_): return [];
    };

    final assigned = selectAxisParameters(params);
    if (assigned[0] == null && assigned[1] == null && assigned[2] == null) return [];

    final boundsMm = solids.boundsMm(occ.id);
    final cx = (boundsMm.minX + boundsMm.maxX) * 0.5;
    final cy = (boundsMm.minY + boundsMm.maxY) * 0.5;
    final cz = (boundsMm.minZ + boundsMm.maxZ) * 0.5;
    final scale = CadSceneGeometry.METRES_PER_MILLIMETRE;
    final unitSystem = blueprint.displayUnitSystem;

    final out:Array<DimensionHandle3D> = [];
    for (axisIndex in 0...3) {
      final chosen = assigned[axisIndex];
      if (chosen == null) continue;

      final localAnchorX = axisIndex == 0 ? boundsMm.maxX : cx;
      final localAnchorY = axisIndex == 1 ? boundsMm.maxY : cy;
      final localAnchorZ = axisIndex == 2 ? boundsMm.maxZ : cz;
      final worldAnchorMm = occ.pose.transformPoint(localAnchorX, localAnchorY, localAnchorZ);
      final anchorWorldM = [worldAnchorMm.x * scale, worldAnchorMm.y * scale, worldAnchorMm.z * scale];

      final localAxisX = axisIndex == 0 ? 1.0 : 0.0;
      final localAxisY = axisIndex == 1 ? 1.0 : 0.0;
      final localAxisZ = axisIndex == 2 ? 1.0 : 0.0;
      final worldVec = occ.pose.transformVector(localAxisX, localAxisY, localAxisZ);
      final axisWorld = normalize3(worldVec.x, worldVec.y, worldVec.z);
      if (axisWorld == null) continue;

      final arrowLenM = handleLengthM(camera, anchorWorldM, height);
      final tipWorldM = [
        anchorWorldM[0] + axisWorld[0] * arrowLenM,
        anchorWorldM[1] + axisWorld[1] * arrowLenM,
        anchorWorldM[2] + axisWorld[2] * arrowLenM
      ];

      final range = chosen.max - chosen.min;
      final step = if (chosen.isInt) 1.0 else if (range >= 50.0) 1.0 else if (range >= 10.0) 0.5 else Math.max(0.1,
        range / 100.0);
      final handleKey = dimensionKey(occ.id, chosen.param.spec.name);
      final dimForFormat = chosen.dimension != "" ? chosen.dimension : "length";
      final formatted = BlueprintQuantityInput.formatQuantity(chosen.value, dimForFormat, unitSystem, "mm", true);

      out.push({
        key: handleKey,
        targetId: targetId,
        occurrenceId: occ.id,
        paramName: chosen.param.spec.name,
        axisIndex: axisIndex,
        axisWorld: axisWorld,
        anchorWorldM: anchorWorldM,
        tipWorldM: tipWorldM,
        value: chosen.value,
        min: chosen.min,
        max: chosen.max,
        step: step,
        dimension: chosen.dimension,
        isInt: chosen.isInt,
        formattedValue: formatted,
        isHovered: hoveredKey == handleKey,
        isActive: activeKey == handleKey
      });
    }
    return out;
  }

  /** The one of `handles` nearest the screen point, within reach. */
  public static function hit(handles:Array<DimensionHandle3D>, camera:PerspectiveCamera, width:Float, height:Float,
      x:Float, y:Float):Null<DimensionHandle3D> {
    var best:Null<DimensionHandle3D> = null;
    var bestDist = HIT_RADIUS_PX;
    for (handle in handles) {
      final p0 = camera.project(handle.anchorWorldM[0], handle.anchorWorldM[1], handle.anchorWorldM[2], width, height);
      final p1 = camera.project(handle.tipWorldM[0], handle.tipWorldM[1], handle.tipWorldM[2], width, height);
      if (p0 == null || p1 == null) continue;
      final segDist = pointToSegmentDistance(x, y, p0, p1);
      final tipDx = x - p1.x;
      final tipDy = y - p1.y;
      final tipDist = Math.sqrt(tipDx * tipDx + tipDy * tipDy) * 0.85;
      final score = Math.min(segDist, tipDist);
      if (score <= bestDist) {
        bestDist = score;
        best = handle;
      }
    }
    return best;
  }

  static function selectAxisParameters(params:Array<AssemblyParameterState>):Array<Null<DimensionCandidate>> {
    final candidates:Array<DimensionCandidate> = [];
    for (i in 0...params.length) {
      final param = params[i];
      if (!param.control.enabled || param.formula) continue;
      if (param.control.hints.choices.length > 0) continue;
      if (param.spec.type == "Bool" || param.value.match(Boolean(_))) continue;

      final currentNum:Null<Float> = switch param.value {
        case Number(n, _): n;
        default: null;
      };
      final min = param.control.hints.minimum;
      final max = param.control.hints.maximum;
      if (currentNum == null || min == null || max == null || !Math.isFinite(currentNum) || !Math.isFinite(min)
        || !Math.isFinite(max) || max <= min) {
        continue;
      }

      final dim = BlueprintQuantityInput.dimensionOfParam(param) ?? "";
      if (dim != "" && dim != "length") continue;

      final classified = classifyDimensionAxis(param.spec.name);
      if (classified == null) continue;
      final isInt = param.spec.type == "Int" || param.spec.type == "Null<Int>";
      candidates.push({
        param: param,
        value: currentNum,
        min: min,
        max: max,
        dimension: dim,
        isInt: isInt,
        axisIndex: classified.axisIndex,
        fallbackAxes: classified.fallbackAxes,
        priority: classified.priority,
        order: i
      });
    }

    final slots:Array<Null<DimensionCandidate>> = [null, null, null];
    // Pass 1: assign direct axis matches (priority 0 & 1), preferring higher priority then declaration order.
    for (cand in candidates) {
      if (cand.axisIndex < 0 || cand.axisIndex > 2) continue;
      final existing = slots[cand.axisIndex];
      if (existing == null || cand.priority < existing.priority
        || (cand.priority == existing.priority && cand.order < existing.order)) {
        slots[cand.axisIndex] = cand;
      }
    }
    // Pass 2: assign fallback dimension parameters (stroke / travel / radius / diameter) into remaining free slots.
    for (cand in candidates) {
      if (cand.axisIndex >= 0) continue;
      for (axis in cand.fallbackAxes) {
        if (slots[axis] == null) {
          slots[axis] = cand;
          break;
        }
      }
    }
    return slots;
  }

  static function classifyDimensionAxis(paramName:String):Null<{
    axisIndex:Int,
    fallbackAxes:Array<Int>,
    priority:Int
  }> {
    var name = paramName.trim().toLowerCase();
    if (name == "") return null;
    if (name != "_mm" && name.endsWith("_mm")) name = name.removeSuffix("_mm");
    else if (name != "mm" && name.endsWith("mm")) name = name.removeSuffix("mm");

    // Exact / strong suffix axis matches (priority 0).
    if (name == "width" || name == "length" || name == "span" || name == "x" || name == "len" || name == "w"
      || name == "size_x" || name == "sizex" || name == "travel_x" || name == "travelx"
      || name.endsWith("_width") || name.endsWith("_length") || name.endsWith("_span") || name.endsWith("_len")
      || name.endsWith("_w") || name.endsWith("_x")) {
      return {axisIndex: 0, fallbackAxes: [], priority: 0};
    }
    if (name == "depth" || name == "y" || name == "d" || name == "size_y" || name == "sizey"
      || name == "travel_y" || name == "travely"
      || name.endsWith("_depth") || name.endsWith("_d") || name.endsWith("_y")) {
      return {axisIndex: 1, fallbackAxes: [], priority: 0};
    }
    if (name == "height" || name == "thickness" || name == "z" || name == "h" || name == "t"
      || name == "size_z" || name == "sizez" || name == "travel_z" || name == "travelz"
      || name.endsWith("_height") || name.endsWith("_thickness") || name.endsWith("_h") || name.endsWith("_t")
      || name.endsWith("_z")) {
      return {axisIndex: 2, fallbackAxes: [], priority: 0};
    }

    // Substring axis matches (priority 1).
    if (name.contains("width") || name.contains("length")) {
      return {axisIndex: 0, fallbackAxes: [], priority: 1};
    }
    if (name.contains("depth")) {
      return {axisIndex: 1, fallbackAxes: [], priority: 1};
    }
    if (name.contains("height") || name.contains("thickness")) {
      return {axisIndex: 2, fallbackAxes: [], priority: 1};
    }

    // Fallback bounded linear/radial dimension parameters (priority 2).
    if (name == "stroke" || name == "travel" || name == "reach" || name == "extension"
      || name.contains("stroke") || name.contains("travel")) {
      return {axisIndex: -1, fallbackAxes: [0, 2, 1], priority: 2};
    }
    if (name == "radius" || name == "diameter" || name == "bore" || name == "od"
      || name.contains("radius") || name.contains("diameter")) {
      return {axisIndex: -1, fallbackAxes: [0, 1, 2], priority: 2};
    }
    return null;
  }

  static function handleLengthM(camera:PerspectiveCamera, anchorWorldM:Array<Float>, height:Float):Float {
    final eye = camera.eyePosition();
    final back = camera.viewDirection();
    final depth = (eye[0] - anchorWorldM[0]) * back[0] + (eye[1] - anchorWorldM[1]) * back[1]
      + (eye[2] - anchorWorldM[2]) * back[2];
    final effectiveDepth = camera.orthographic ? camera.distance : Math.max(0.05, depth);
    final pxSize = camera.pixelSizeAt(effectiveDepth, Math.max(1.0, height));
    final scaled = pxSize * HANDLE_SCREEN_PX;
    if (!Math.isFinite(scaled) || scaled <= 0.0) return Math.max(MIN_HANDLE_LENGTH_M, camera.distance * 0.08);
    return Math.max(MIN_HANDLE_LENGTH_M, Math.min(MAX_HANDLE_LENGTH_M, scaled));
  }

  /** Where along the axis through `anchorWorldM` the pointer is, in millimetres; null when it looks along the axis. */
  public static function projectPointerToAxisMm(camera:PerspectiveCamera, width:Float, height:Float,
      anchorWorldM:Array<Float>, axisWorld:Array<Float>, x:Float, y:Float):Null<Float> {
    final ray = camera.screenRay(x, y, width, height);
    final ox = ray.originX - anchorWorldM[0];
    final oy = ray.originY - anchorWorldM[1];
    final oz = ray.originZ - anchorWorldM[2];
    final slope = ray.directionX * axisWorld[0] + ray.directionY * axisWorld[1] + ray.directionZ * axisWorld[2];
    final denom = 1.0 - slope * slope;
    if (denom < 1e-4) return null;
    final oa = ox * axisWorld[0] + oy * axisWorld[1] + oz * axisWorld[2];
    final od = ox * ray.directionX + oy * ray.directionY + oz * ray.directionZ;
    final alongM = (oa - slope * od) / denom;
    final rayT = alongM * slope - od;
    if (rayT < 0.0 || !Math.isFinite(alongM)) return null;
    return alongM * 1000.0;
  }

  static function dimensionKey(occId:String, paramName:String):String return occId + ":" + paramName;

  public static function normalize3(x:Float, y:Float, z:Float):Null<Array<Float>> {
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) return null;
    final len = Math.sqrt(x * x + y * y + z * z);
    if (len <= 1e-12) return null;
    return [x / len, y / len, z / len];
  }

  static function pointToSegmentDistance(x:Float, y:Float, a:PerspectiveScreenPoint,
      b:PerspectiveScreenPoint):Float
    return ViewportHandleGizmo.pointToSegmentDistance(x, y, a.x, a.y, b.x, b.y);
}
