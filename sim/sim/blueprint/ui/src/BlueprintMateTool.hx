package materia.sim.blueprint.ui;

import app.core.editor.viewport.ActiveViewportTool.ViewportToolHandle;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.parametric.GeometricConnectors;
import materia.cad.scene.CadSceneGeometry;
import materia.component.Blueprint.BlueprintPort;
import materia.component.Blueprint.BlueprintPose;
import materia.component.Blueprint.TopologyKind;
import materia.component.ComponentRegistry;
import materia.kinematics.AssemblyConstraintSolver;
import materia.kinematics.AssemblyConstraintSolver.ConstraintBody;
import materia.kinematics.AssemblyConstraintSolver.ConstraintMate;
import materia.kinematics.AssemblyConstraintSolver.ConstraintMateKind;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import materia.sim.blueprint.ui.BlueprintIntegrityOverlay.MateHealthKind;
import materia.sim.blueprint.ui.BlueprintIntegrityOverlay.MateHealthVisual;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;

/** Alignment policy for 3D mating. */
enum PortSnapAlignMode {
  Auto;
  Coincident;
  FaceToFace;
}

/** Visual and interaction role of a projected 3D port marker. */
enum PortMarkerRole {
  Available;
  Source;
  CompatibleTarget;
  Incompatible;
}

/** Underlying geometric surface classification of a picked port or raw B-Rep face/axis. */
enum MateSurfaceKind {
  NamedPort;
  Plane;
  Cylinder;
  Axis;
  Cone;
  Torus;
  Sphere;
  Other;
}

/** Canonical mate/joint kinds exposed as 1-click pills in `BlueprintContextBar`. */
enum MateKindOption {
  Fixed;
  Coaxial;
  Planar;
  Parallel;
  Perpendicular;
  Distance;
  Angle;
  Revolute;
  Prismatic;
}

/** Pre-commit solver diagnostic status shown before confirming a mate. */
enum MatePreviewStatus {
  Valid;
  Implied;
  Conflicting;
}

/** Origin of a picked mate anchor: an existing named port or a raw B-Rep face/axis. */
enum MatePickSource {
  Port(ref:String, occurrenceId:String, portName:String, portKind:String, isTopologyResolved:Bool);
  BrepFace(occurrenceId:String, faceIndex:Int, surfaceKind:MateSurfaceKind, topoKind:TopologyKind, selector:String);
}

/** World-space 3D descriptor for one blueprint port (origin in metres, orthonormal world basis). */
typedef PortMarker3D = {
  final ref:String;
  final occurrenceId:String;
  final portName:String;
  final portKind:String;
  final origin:Array<Float>;
  final axisX:Array<Float>;
  final axisY:Array<Float>;
  final axisZ:Array<Float>;
  final worldPoseMm:BlueprintPose;
  final role:PortMarkerRole;
  final isTopologyResolved:Bool;
  final surfaceKind:MateSurfaceKind;
}

/** World-space and part-local descriptor of a picked named port or raw B-Rep face/axis. */
typedef MatePickTarget = {
  final occurrenceId:String;
  final source:MatePickSource;
  final surfaceKind:MateSurfaceKind;
  final displayLabel:String;
  final origin:Array<Float>;
  final axisX:Array<Float>;
  final axisY:Array<Float>;
  final axisZ:Array<Float>;
  final localPoseMm:BlueprintPose;
  final worldPoseMm:BlueprintPose;
}

/** Pure-data live pre-commit dry-run solve diagnosis and resulting preview poses. */
typedef MatePreviewDiagnosis = {
  final status:MatePreviewStatus;
  final statusLabel:String;
  final summary:String;
  final effectiveKind:MateKindOption;
  final effectiveAlign:String;
  final freeDofs:Int;
  final impliedMates:Array<String>;
  final conflictingMates:Array<String>;
  final previewPoses:Map<String, BlueprintPose>;
}

/** Structured outcome of a single click, stage, or confirm action in `BlueprintMateTool`. */
typedef MateClickResult = {
  final accepted:Bool;
  final completed:Bool;
  final mateId:Null<String>;
  final mateKind:Null<String>;
  final fromRef:Null<String>;
  final toRef:Null<String>;
  final align:Null<String>;
  final rollDeg:Float;
  final synthesizedPorts:Array<String>;
  final reusedPorts:Array<String>;
  final preview:Null<MatePreviewDiagnosis>;
  final message:String;
}

private typedef ResolvedPickPort = {
  final occurrenceId:String;
  final portName:String;
  final registry:ComponentRegistry;
  final synthesizedPartSources:Map<String, String>;
  final synthesizedRef:Null<String>;
  final reusedRef:Null<String>;
}

/**
 * Unified 3D Click-to-Mate controller for ADR-006 `BlueprintAssemblySession`.
 *
 * Supports:
 * - Geometry-aware 2-click smart defaults across named ports AND raw B-Rep faces/axes
 *   (`Cylinder/Axis -> Cylinder/Axis = Coaxial`, `Plane -> Plane = Planar`, `Port -> Port = Fixed`)
 * - 1-click mate-kind pill switching (`Fixed | Coaxial | Planar | Parallel | Perp | Distance | Angle | Revolute | Prismatic`),
 *   alignment `Flip`, `90° Roll`, and numeric Distance/Angle parameters
 * - Automatic `TopologyAnchor` port reuse or AST synthesis when picking raw B-Rep faces/axes
 * - Live pre-commit dry-run solve via `materia.kinematics.AssemblyConstraintSolver` with `Valid`,
 *   `Implied / Redundant`, and `Conflicting` diagnostics + 3D preview poses before commit
 */
class BlueprintMateTool implements ViewportToolHandle {
  public static inline final ID:String = "materia.sim.blueprint-mate";

  public static inline final DEFAULT_PICK_RADIUS_M:Float = 0.05;
  static final ROLL_STEPS:ReadonlyArray<Float> = [0.0, 90.0, 180.0, -90.0];

  public static final ALL_MATE_KINDS:ReadonlyArray<MateKindOption> = [
    Fixed,
    Coaxial,
    Planar,
    Parallel,
    Perpendicular,
    Distance,
    Angle,
    Revolute,
    Prismatic
  ];

  public private(set) var active:Bool = false;
  public private(set) var stagedMode:Bool = false;
  public private(set) var sourceRef:Null<String> = null;
  public private(set) var targetRef:Null<String> = null;
  public private(set) var hoveredRef:Null<String> = null;
  public private(set) var sourcePick:Null<MatePickTarget> = null;
  public private(set) var targetPick:Null<MatePickTarget> = null;
  public private(set) var hoveredPick:Null<MatePickTarget> = null;
  public private(set) var selectedKind:Null<MateKindOption> = null;
  public private(set) var alignMode:PortSnapAlignMode = Auto;
  public private(set) var rollDeg:Float = 0.0;
  public private(set) var distanceMm:Float = 10.0;
  public private(set) var angleDeg:Float = 45.0;
  public private(set) var lastMateId:Null<String> = null;
  public private(set) var lastSynthesizedPorts:Array<String> = [];
  public private(set) var lastReusedPorts:Array<String> = [];
  public private(set) var currentPreview:Null<MatePreviewDiagnosis> = null;
  public private(set) var statusMessage:String = "";
  public private(set) var revision:Int = 0;

  public function new(final session:BlueprintAssemblySession) {}

  /** Short 1-click pill label for `kind` in `BlueprintContextBar`. */
  public static function kindPillLabel(kind:MateKindOption):String {
    return switch kind {
      case Fixed: "Fixed";
      case Coaxial: "Coaxial";
      case Planar: "Planar";
      case Parallel: "Parallel";
      case Perpendicular: "Perp";
      case Distance: "Distance";
      case Angle: "Angle";
      case Revolute: "Revolute";
      case Prismatic: "Prismatic";
    };
  }

  /** Canonical HXON `mate.kind` string for `kind`. */
  public static function kindValue(kind:MateKindOption):String {
    return switch kind {
      case Fixed: "fixed";
      case Coaxial: "coaxial";
      case Planar: "planar";
      case Parallel: "parallel";
      case Perpendicular: "perpendicular";
      case Distance: "distance";
      case Angle: "angle";
      case Revolute: "revolute";
      case Prismatic: "prismatic";
    };
  }

  /** Convert a `MateKindOption` into its canonical `ConstraintMateKind` for `AssemblyConstraintSolver`. */
  public static function toConstraintKind(kind:MateKindOption):ConstraintMateKind {
    return switch kind {
      case Fixed: ConstraintMateKind.Fixed;
      case Coaxial: ConstraintMateKind.Coaxial;
      case Planar: ConstraintMateKind.Planar;
      case Parallel: ConstraintMateKind.Parallel;
      case Perpendicular: ConstraintMateKind.Perpendicular;
      case Distance: ConstraintMateKind.Distance;
      case Angle: ConstraintMateKind.Angle;
      case Revolute: ConstraintMateKind.Revolute;
      case Prismatic: ConstraintMateKind.Prismatic;
    };
  }

  /**
   * Geometry-aware default mate kind for two picked surfaces/ports:
   * - `Cylinder / Axis / Cone / Torus` + `Cylinder / Axis / Cone / Torus` -> `Coaxial`
   * - `Plane` + `Plane` -> `Planar`
   * - `NamedPort` + `NamedPort` -> `Fixed`
   */
  public static function defaultMateKindFor(fromKind:MateSurfaceKind, toKind:MateSurfaceKind):MateKindOption {
    if (isAxialSurfaceKind(fromKind) && isAxialSurfaceKind(toKind)) return Coaxial;
    if (fromKind == Plane && toKind == Plane) return Planar;
    if (fromKind == NamedPort && toKind == NamedPort) return Fixed;
    if ((fromKind == NamedPort && toKind == Plane) || (fromKind == Plane && toKind == NamedPort)) return Planar;
    if ((fromKind == NamedPort && isAxialSurfaceKind(toKind))
      || (isAxialSurfaceKind(fromKind) && toKind == NamedPort)) {
      return Coaxial;
    }
    return Fixed;
  }

  /** Whether `kind` represents a cylindrical/conical/toroidal/axial surface. */
  public static function isAxialSurfaceKind(kind:MateSurfaceKind):Bool {
    return switch kind {
      case Cylinder | Axis | Cone | Torus: true;
      case NamedPort | Plane | Sphere | Other: false;
    };
  }

  /** Currently effective mate kind (user pill override if set, else geometry-aware default for active picks). */
  public function activeKind():MateKindOption {
    if (selectedKind != null) return selectedKind;
    final from = sourcePick;
    final to = targetPick ?? hoveredPick;
    if (from != null && to != null && from.occurrenceId != to.occurrenceId) {
      return defaultMateKindFor(from.surfaceKind, to.surfaceKind);
    }
    return Fixed;
  }

  /** Whether both source and staged target picks are ready for `confirm()`. */
  public function canConfirm():Bool {
    final from = sourcePick;
    final to = targetPick;
    return active && from != null && to != null && from.occurrenceId != to.occurrenceId;
  }

  /** Enter interactive 3D mate mode, clearing any prior draft pick. */
  public function activate(staged:Bool = false):Void {
    session.claimViewportForMate();
    active = true;
    stagedMode = staged;
    sourceRef = null;
    targetRef = null;
    hoveredRef = null;
    sourcePick = null;
    targetPick = null;
    hoveredPick = null;
    selectedKind = null;
    lastMateId = null;
    currentPreview = null;
    session.integrityOverlay.clearPreCommitPreview();
    statusMessage = "Pick source port or surface in 3D (Esc cancels)";
    touch();
  }

  /** Exit interactive 3D mate mode and clear pending pick & preview state. */
  public function cancel():Void {
    final hadPreview = currentPreview != null || session.integrityOverlay.previewMateVisuals.length > 0;
    if (!active && sourceRef == null && targetRef == null && hoveredRef == null && statusMessage == "" && !hadPreview) {
      return;
    }
    active = false;
    stagedMode = false;
    sourceRef = null;
    targetRef = null;
    hoveredRef = null;
    sourcePick = null;
    targetPick = null;
    hoveredPick = null;
    selectedKind = null;
    currentPreview = null;
    session.integrityOverlay.clearPreCommitPreview();
    statusMessage = "";
    touch();
  }

  public function id():String return ID;

  public function isActive():Bool return active;

  /** A half-picked mate cannot be written, so it is dropped either way. */
  public function deactivate(_commit:Bool):Void cancel();

  public function statusSummary():Null<String> {
    final preview = currentPreview;
    if (preview != null) return preview.summary;
    return statusMessage == "" ? null : statusMessage;
  }

  /** Toggle 3D mate mode on or off and return the new active state. */
  public function toggle(staged:Bool = false):Bool {
    if (active) cancel();
    else activate(staged);
    return active;
  }

  /** Select a canonical mate kind pill (pass `null` to restore geometry-aware auto default). */
  public function setMateKind(kind:Null<MateKindOption>):Void {
    if (selectedKind == kind) return;
    selectedKind = kind;
    refreshPreview();
    touch();
  }

  /** Explicitly set the alignment mode (`Auto`, `Coincident`, or `FaceToFace`). */
  public function setAlignMode(mode:PortSnapAlignMode):Void {
    if (alignMode == mode) return;
    alignMode = mode;
    refreshPreview();
    touch();
  }

  /** Cycle alignment mode `Auto -> Coincident -> FaceToFace -> Auto`. */
  public function cycleAlignMode():PortSnapAlignMode {
    alignMode = switch alignMode {
      case Auto: Coincident;
      case Coincident: FaceToFace;
      case FaceToFace: Auto;
    };
    refreshPreview();
    touch();
    return alignMode;
  }

  /** Toggle explicit override between `Coincident` and `FaceToFace` (respecting current auto-resolved alignment). */
  public function flipAlignment():PortSnapAlignMode {
    final resolved = if (alignMode == Auto) {
      final from = sourcePick;
      final to = targetPick ?? hoveredPick;
      if (from != null && to != null) computeAlignVectors(from.axisZ, to.axisZ) else "coincident";
    } else if (alignMode == FaceToFace) {
      "face_to_face";
    } else {
      "coincident";
    };
    alignMode = resolved == "face_to_face" ? Coincident : FaceToFace;
    refreshPreview();
    touch();
    return alignMode;
  }

  /** Toggle explicit override between `Coincident` and `FaceToFace`. */
  public function toggleAlignOverride():PortSnapAlignMode {
    alignMode = switch alignMode {
      case FaceToFace: Coincident;
      case Auto | Coincident: FaceToFace;
    };
    refreshPreview();
    touch();
    return alignMode;
  }

  /** Human-readable label for the current alignment mode. */
  public function alignModeLabel():String {
    return switch alignMode {
      case Auto: "Auto";
      case Coincident: "Coincident";
      case FaceToFace: "Face-to-Face";
    };
  }

  /** Step roll angle through `0 / 90 / 180 / -90` degrees and return the new angle. */
  public function stepRoll():Float {
    var nextIndex = 1;
    for (i in 0...ROLL_STEPS.length) {
      if (Math.abs(rollDeg - ROLL_STEPS[i]) <= 1e-6) {
        nextIndex = (i + 1) % ROLL_STEPS.length;
        break;
      }
    }
    rollDeg = ROLL_STEPS[nextIndex];
    refreshPreview();
    touch();
    return rollDeg;
  }

  /** Set an explicit roll angle in degrees (normalized to finite value). */
  public function setRollDeg(deg:Float):Void {
    if (!Math.isFinite(deg) || Math.abs(rollDeg - deg) <= 1e-9) return;
    rollDeg = deg;
    refreshPreview();
    touch();
  }

  /** Set numeric distance/offset (mm) for `Distance` or `Planar` mates and refresh live preview. */
  public function setDistanceMm(mm:Float):Void {
    if (!Math.isFinite(mm) || Math.abs(distanceMm - mm) <= 1e-9) return;
    distanceMm = mm;
    refreshPreview();
    touch();
  }

  /** Parse raw numeric distance text (in mm or quantity suffix) for `Distance`/`Planar` mates. */
  public function setDistanceFromText(raw:String):Result<Float, String> {
    final trimmed = raw.trim();
    if (trimmed == "") return Err("Distance must not be empty");
    final parsed = switch BlueprintQuantityInput.parseTypedText(trimmed, "quantity:length", null,
      session.displayUnitSystem) {
        case Ok(Number(n, _)) if (Math.isFinite(n)): n;
        case Ok(_): return Err('Invalid distance "$raw"');
        case Err(reason): return Err(reason);
      };
    setDistanceMm(parsed);
    return Ok(parsed);
  }

  /** Set numeric target angle (deg) for `Angle` mates and refresh live preview. */
  public function setAngleDeg(deg:Float):Void {
    if (!Math.isFinite(deg) || Math.abs(angleDeg - deg) <= 1e-9) return;
    angleDeg = deg;
    refreshPreview();
    touch();
  }

  /** Parse raw numeric angle text (in deg or rad) for `Angle` mates. */
  public function setAngleFromText(raw:String):Result<Float, String> {
    final trimmed = raw.trim();
    if (trimmed == "") return Err("Angle must not be empty");
    final parsed = switch BlueprintQuantityInput.parseTypedText(trimmed, "quantity:angle", null,
      session.displayUnitSystem) {
        case Ok(Number(n, _)) if (Math.isFinite(n)): n;
        case Ok(_): return Err('Invalid angle "$raw"');
        case Err(reason): return Err(reason);
      };
    setAngleDeg(parsed);
    return Ok(parsed);
  }

  /** Update the currently hovered named port reference and live pre-commit preview when a source is picked. */
  public function setHoveredRef(ref:Null<String>):Void {
    if (hoveredRef == ref) return;
    hoveredRef = ref;
    hoveredPick = ref == null ? null : resolvePortPick(ref);
    refreshPreview();
    touch();
  }

  /** Update the currently hovered raw B-Rep face/axis and live pre-commit preview when a source is picked. */
  public function setHoveredBrepFace(occurrenceId:Null<String>, faceIndex:Int):Void {
    if (occurrenceId == null || faceIndex < 0) {
      if (hoveredPick == null && hoveredRef == null) return;
      hoveredRef = null;
      hoveredPick = null;
      refreshPreview();
      touch();
      return;
    }
    final picked = switch pickBrepFace(occurrenceId, faceIndex) {
      case Ok(target): target;
      case Err(_): null;
    };
    hoveredRef = picked?.displayLabel;
    hoveredPick = picked;
    refreshPreview();
    touch();
  }

  /** Whether a port kind denotes a non-mechanical utility/service connection rather than a mount frame. */
  public static function isServicePortKind(kind:String):Bool {
    final k = kind.trim().toLowerCase();
    return k.startsWith("electrical.") || k.startsWith("fluid.") || k.startsWith("pneumatic.")
      || k.startsWith("hydraulic.") || k.startsWith("signal.") || k.startsWith("network.")
      || k.startsWith("data.");
  }

  /** Whether `target` is a compatible second-click target for `source`. */
  public static function isCompatibleTarget(source:PortMarker3D, target:PortMarker3D):Bool {
    if (source.occurrenceId == target.occurrenceId) return false;
    return isServicePortKind(source.portKind) == isServicePortKind(target.portKind);
  }

  /**
   * Compute the mate `align` mode (`"face_to_face"` or `"coincident"`) between `from` and `to`.
   * In `Auto` mode, opposing outward `+Z` normals (`zDot < -0.5`) select `"face_to_face"`.
   */
  public function computeAlign(from:PortMarker3D, to:PortMarker3D):String {
    return computeAlignVectors(from.axisZ, to.axisZ);
  }

  /**
   * Inspect a raw OCCT B-Rep face on `#occurrenceId` by 0-based `faceIndex` and build a world-space
   * `MatePickTarget` with surface kind (`Plane`, `Cylinder`, `Cone`, `Torus`, `Sphere`, `Other`)
   * and exact local/world 3D frame.
   */
  public function pickBrepFace(occurrenceId:String, faceIndex:Int):Result<MatePickTarget, String> {
    final assembly = session.evaluated();
    if (session.closed || assembly == null) return Err("No open blueprint assembly");
    final occ = assembly.occurrence(occurrenceId);
    if (occ == null) return Err('Unknown occurrence "#$occurrenceId"');
    final compiled = session.compiled(occurrenceId);
    if (compiled == null) return Err('Occurrence "#$occurrenceId" has no compiled B-Rep solid');
    final shape = compiled.part.shape;
    final faceCount = shape.subshapeCount(CadKit.ShapeKind.Face);
    if (faceIndex < 0 || faceIndex >= faceCount) {
      return Err('Face index $faceIndex out of range for #$occurrenceId (0..$faceCount)');
    }

    final face = shape.subshape(CadKit.ShapeKind.Face, faceIndex);
    defer face.close();

    final surfaceKind = classifySurfaceKind(face.surfaceKind());
    final topoKind:TopologyKind = isAxialSurfaceKind(surfaceKind) ? TopologyKind.Axis : TopologyKind.Face;
    final frame = try {
      GeometricConnectors.frameOf(face);
    } catch (error:Exception) {
      return Err('Could not frame face $faceIndex on #$occurrenceId: ${error.message}');
    };
    final localPose = BlueprintCompiler.frameToPose(frame);
    if (!localPose.isValid()) return Err('Invalid frame on face $faceIndex of #$occurrenceId');

    final worldPose = occ.pose.compose(localPose);
    final scale = CadSceneGeometry.METRES_PER_MILLIMETRE;
    final selector = 'index:$faceIndex';
    final displayKind = switch surfaceKind {
      case Cylinder: "cyl";
      case Cone: "cone";
      case Torus: "torus";
      case Plane: "plane";
      case Sphere: "sphere";
      case Axis: "axis";
      case NamedPort: "port";
      case Other: "face";
    };
    return Ok({
      occurrenceId: occurrenceId,
      source: BrepFace(occurrenceId, faceIndex, surfaceKind, topoKind, selector),
      surfaceKind: surfaceKind,
      displayLabel: '$occurrenceId.$displayKind#$faceIndex',
      origin: [worldPose.ox * scale, worldPose.oy * scale, worldPose.oz * scale],
      axisX: normalizeOr(worldPose.xx, worldPose.xy, worldPose.xz, [1.0, 0.0, 0.0]),
      axisY: normalizeOr(worldPose.yx, worldPose.yy, worldPose.yz, [0.0, 1.0, 0.0]),
      axisZ: normalizeOr(worldPose.zx, worldPose.zy, worldPose.zz, [0.0, 0.0, 1.0]),
      localPoseMm: localPose,
      worldPoseMm: worldPose
    });
  }

  /**
   * Project every evaluated datum port and OCCT-resolved topology port on the active assembly
   * into 3D world space (metres, with origin, basis axes, and `occId.portName` reference).
   */
  public function portMarkers():Array<PortMarker3D> {
    final assembly = session.evaluated();
    if (session.closed || assembly == null) return [];

    final raw:Array<PortMarker3D> = [];
    for (occ in assembly.resolved) {
      collectOccurrenceMarkers(occ, raw);
    }

    final srcRef = sourceRef;
    if (srcRef == null) return raw;

    var sourceMarker:Null<PortMarker3D> = null;
    for (marker in raw) {
      if (marker.ref == srcRef) {
        sourceMarker = marker;
        break;
      }
    }
    if (sourceMarker == null) {
      final srcOcc = sourcePick?.occurrenceId;
      if (srcOcc == null) return raw;
      return [
        for (marker in raw)
          withRole(marker, marker.occurrenceId == srcOcc ? Incompatible : CompatibleTarget)
      ];
    }

    final out:Array<PortMarker3D> = [];
    for (marker in raw) {
      final role:PortMarkerRole = if (marker.ref == sourceMarker.ref) {
        Source;
      } else if (isCompatibleTarget(sourceMarker, marker)) {
        CompatibleTarget;
      } else {
        Incompatible;
      };
      out.push(withRole(marker, role));
    }
    return out;
  }

  /**
   * Ray-pick the closest 3D port marker within `maxDistanceM` perpendicular distance of `(rayOrigin, rayDir)`.
   * Prefers compatible targets when a source port is already selected and markers are colocated.
   */
  public function pickPort(rayOrigin:Array<Float>, rayDir:Array<Float>,
      maxDistanceM:Float = DEFAULT_PICK_RADIUS_M):Null<PortMarker3D> {
    if (rayOrigin.length < 3 || rayDir.length < 3 || !Math.isFinite(maxDistanceM) || maxDistanceM <= 0.0) {
      return null;
    }
    final dir = normalize3(rayDir[0], rayDir[1], rayDir[2]);
    if (dir == null) return null;

    final markers = portMarkers();
    var best:Null<PortMarker3D> = null;
    var bestPerp = maxDistanceM;
    var bestRayT = Math.POSITIVE_INFINITY;
    var bestPriority = -1;

    for (marker in markers) {
      final rx = marker.origin[0] - rayOrigin[0];
      final ry = marker.origin[1] - rayOrigin[1];
      final rz = marker.origin[2] - rayOrigin[2];
      final t = rx * dir[0] + ry * dir[1] + rz * dir[2];
      if (t < 0.0) continue;

      final px = rx - dir[0] * t;
      final py = ry - dir[1] * t;
      final pz = rz - dir[2] * t;
      final perp = Math.sqrt(px * px + py * py + pz * pz);
      if (perp > maxDistanceM) continue;

      final priority = markerPickPriority(marker);
      final isBetter = if (best == null) {
        true;
      } else if (Math.abs(perp - bestPerp) <= 1e-4) {
        priority != bestPriority ? priority > bestPriority : t < bestRayT;
      } else {
        perp < bestPerp;
      };
      if (isBetter) {
        best = marker;
        bestPerp = perp;
        bestRayT = t;
        bestPriority = priority;
      }
    }
    return best;
  }

  /** Drive one interactive click from a 3D world ray (metres). */
  public function clickRay(rayOrigin:Array<Float>, rayDir:Array<Float>,
      maxDistanceM:Float = DEFAULT_PICK_RADIUS_M):MateClickResult {
    final picked = pickPort(rayOrigin, rayDir, maxDistanceM);
    if (picked == null) {
      statusMessage = sourceRef == null
        ? "No port near cursor — click a port marker or surface (Esc cancels)"
        : 'Source: $sourceRef — no target port near cursor (Esc cancels)';
      touch();
      return rejectedResult(sourceRef, null, statusMessage);
    }
    return clickPort(picked.ref);
  }

  /** Drive one interactive click directly on a resolved `"occId.portName"` port reference. */
  public function clickPort(portRef:String):MateClickResult {
    if (stagedMode) return stagePort(portRef);
    return handleTargetPick(resolvePortPick(portRef), portRef, true);
  }

  /** Stage a named port pick for pre-commit preview + pill switching before calling `confirm()`. */
  public function stagePort(portRef:String):MateClickResult {
    return handleTargetPick(resolvePortPick(portRef), portRef, false);
  }

  /** Drive one interactive click directly on a raw OCCT B-Rep face/axis `(occurrenceId, faceIndex)`. */
  public function clickBrepFace(occurrenceId:String, faceIndex:Int):MateClickResult {
    if (stagedMode) return stageBrepFace(occurrenceId, faceIndex);
    return switch pickBrepFace(occurrenceId, faceIndex) {
      case Ok(target): handleTargetPick(target, target.displayLabel, true);
      case Err(reason):
        statusMessage = reason;
        touch();
        rejectedResult(sourceRef, '$occurrenceId.face#$faceIndex', reason);
    };
  }

  /** Stage a raw B-Rep face/axis pick for pre-commit preview + pill switching before calling `confirm()`. */
  public function stageBrepFace(occurrenceId:String, faceIndex:Int):MateClickResult {
    return switch pickBrepFace(occurrenceId, faceIndex) {
      case Ok(target): handleTargetPick(target, target.displayLabel, false);
      case Err(reason):
        statusMessage = reason;
        touch();
        rejectedResult(sourceRef, '$occurrenceId.face#$faceIndex', reason);
    };
  }

  /** Commit the currently staged `(sourcePick, targetPick)` mate with active kind, alignment, and options. */
  public function confirm():MateClickResult {
    final from = sourcePick;
    final to = targetPick;
    if (from == null || to == null) {
      final msg = from == null ? "Pick source port or surface first" : "Pick target port or surface before confirming";
      statusMessage = msg;
      touch();
      return rejectedResult(sourceRef, targetRef, msg);
    }
    return commitPair(from, to);
  }

  /**
   * Run a pure-data pre-commit dry-run solve via `materia.kinematics.AssemblyConstraintSolver` for
   * `(fromPick, toPick)` using the current active mate kind, alignment, roll, and distance/angle.
   */
  public function previewPair(fromPick:MatePickTarget, toPick:MatePickTarget):Null<MatePreviewDiagnosis> {
    final assembly = session.evaluated();
    if (session.closed || assembly == null) return null;
    if (fromPick.occurrenceId == toPick.occurrenceId) return null;

    final effKind = selectedKind ?? defaultMateKindFor(fromPick.surfaceKind, toPick.surfaceKind);
    final effAlign = computeAlignVectors(fromPick.axisZ, toPick.axisZ);
    final kindLabel = kindPillLabel(effKind);
    final constraintKind = toConstraintKind(effKind);

    final fromOccId = fromPick.occurrenceId;
    final toOccId = toPick.occurrenceId;

    var alreadyConstrainedTo = false;
    var hasOppositeMate = false;
    for (m in assembly.mates) {
      final f = BlueprintJointPreview.splitPortRef(m.from);
      final t = BlueprintJointPreview.splitPortRef(m.to);
      if (t != null && t.occId == toOccId) alreadyConstrainedTo = true;
      if (f != null && t != null && f.occId == toOccId && t.occId == fromOccId) hasOppositeMate = true;
    }

    final existingSystem = buildSolverBodiesAndMates(assembly, fromPick, toPick, alreadyConstrainedTo, hasOppositeMate);
    final existingSolved = AssemblyConstraintSolver.solve(existingSystem.bodies, existingSystem.existingMates, {
      lengthUnit: assembly.lengthUnit
    });

    final alignForSolver:Null<String> = effAlign;
    final previewMateId = "__preview_mate";
    final candidateMate:ConstraintMate = {
      id: previewMateId,
      fromBody: fromOccId,
      fromPort: existingSystem.fromPortName,
      toBody: toOccId,
      toPort: existingSystem.toPortName,
      kind: constraintKind,
      align: alignForSolver,
      rollDeg: rollDeg,
      offsetX: 0.0,
      offsetY: 0.0,
      offsetZ: 0.0,
      distance: effKind == Distance ? Math.abs(distanceMm) : null,
      angleDeg: effKind == Angle ? angleDeg : null,
      axis: Vec3(0.0, 0.0, 1.0),
      value: 0.0,
      driven: false
    };

    final allMates = existingSystem.existingMates.copy();
    allMates.push(candidateMate);
    final solved = AssemblyConstraintSolver.solve(existingSystem.bodies, allMates, {
      lengthUnit: assembly.lengthUnit
    });

    final previewPoses = Map<String, BlueprintPose>();
    for (occ in assembly.resolved) {
      final t = solved.poses.get(occ.id);
      previewPoses.set(occ.id, t != null ? BlueprintPose.fromTransform3(t) : occ.pose);
    }

    final conflicting = [for (id in solved.conflictingMates) id == previewMateId ? "new mate" : id];
    for (id in solved.unsatisfiedMates) {
      final mapped = id == previewMateId ? "new mate" : id;
      if (!conflicting.contains(mapped)) conflicting.push(mapped);
    }
    final implied = [for (id in solved.impliedMates) id == previewMateId ? "new mate" : id];

    final isConflicting = !solved.converged || conflicting.length > 0;
    final isImplied = !isConflicting
      && (solved.impliedMates.contains(previewMateId)
      || solved.impliedMates.length > existingSolved.impliedMates.length);

    final status:MatePreviewStatus = if (isConflicting) Conflicting else if (isImplied) Implied else Valid;
    final statusLabel = switch status {
      case Valid: "Valid";
      case Implied: "Implied / Redundant";
      case Conflicting: "Conflicting";
    };
    final summary = switch status {
      case Valid:
        'Valid ($kindLabel, ${solved.freeDofs} free DOF)';
      case Implied:
        'Implied / Redundant ($kindLabel): already enforced by existing mates';
      case Conflicting:
        final list = conflicting.length > 0 ? conflicting.join(", ") : solved.status;
        'Conflicting ($kindLabel): cannot satisfy with [$list]';
    };

    return {
      status: status,
      statusLabel: statusLabel,
      summary: summary,
      effectiveKind: effKind,
      effectiveAlign: effAlign,
      freeDofs: solved.freeDofs,
      impliedMates: implied,
      conflictingMates: conflicting,
      previewPoses: previewPoses
    };
  }

  function handleTargetPick(clicked:Null<MatePickTarget>, rawLabel:String, autoCommit:Bool):MateClickResult {
    if (session.closed || session.evaluated() == null) {
      return rejectedResult(null, rawLabel, "No open blueprint assembly");
    }
    if (clicked == null) {
      return rejectedResult(sourceRef, rawLabel, 'Unknown port "$rawLabel"');
    }

    if (!active) {
      session.claimViewportForMate();
      active = true;
    }

    final existingSource = sourcePick;
    if (existingSource == null) {
      sourcePick = clicked;
      sourceRef = clicked.displayLabel;
      targetPick = null;
      targetRef = null;
      lastMateId = null;
      currentPreview = null;
      session.integrityOverlay.clearPreCommitPreview();
      statusMessage =
        'Source: ${clicked.displayLabel} — pick target port or surface on another component (Esc cancels)';
      touch();
      return {
        accepted: true,
        completed: false,
        mateId: null,
        mateKind: kindValue(activeKind()),
        fromRef: clicked.displayLabel,
        toRef: null,
        align: null,
        rollDeg: rollDeg,
        synthesizedPorts: [],
        reusedPorts: [],
        preview: null,
        message: statusMessage
      };
    }

    if (clicked.occurrenceId == existingSource.occurrenceId) {
      final msg = 'Cannot mate #${existingSource.occurrenceId} to itself — pick a port or surface on another component';
      statusMessage = msg;
      touch();
      return rejectedResult(existingSource.displayLabel, clicked.displayLabel, msg);
    }

    if (!autoCommit) {
      targetPick = clicked;
      targetRef = clicked.displayLabel;
      refreshPreview();
      final diag = currentPreview;
      final kindText = kindPillLabel(activeKind());
      statusMessage = diag != null
        ? '${existingSource.displayLabel} -> ${clicked.displayLabel}: ${diag.summary}'
        : 'Staged $kindText: ${existingSource.displayLabel} -> ${clicked.displayLabel} (Confirm or switch pill)';
      touch();
      return {
        accepted: true,
        completed: false,
        mateId: null,
        mateKind: kindValue(activeKind()),
        fromRef: existingSource.displayLabel,
        toRef: clicked.displayLabel,
        align: computeAlignVectors(existingSource.axisZ, clicked.axisZ),
        rollDeg: rollDeg,
        synthesizedPorts: [],
        reusedPorts: [],
        preview: diag,
        message: statusMessage
      };
    }

    return commitPair(existingSource, clicked);
  }

  function commitPair(fromPick:MatePickTarget, toPick:MatePickTarget):MateClickResult {
    final assembly = session.evaluated();
    if (session.closed || assembly == null) {
      return rejectedResult(fromPick.displayLabel, toPick.displayLabel, "No open blueprint assembly");
    }

    final preview = previewPair(fromPick, toPick);
    currentPreview = preview;
    syncOverlayFromPreview(fromPick, toPick, preview);

    final effKind = selectedKind ?? defaultMateKindFor(fromPick.surfaceKind, toPick.surfaceKind);
    final effKindStr = kindValue(effKind);
    final resolvedAlign = computeAlignVectors(fromPick.axisZ, toPick.axisZ);
    final appliedRoll = rollDeg;

    var workingRegistry = session.registry.fork();
    final synthesizedPartSources = Map<String, String>();
    final synthesizedPorts:Array<String> = [];
    final reusedPorts:Array<String> = [];

    final resolvedFrom = switch ensurePortForPick(assembly, workingRegistry, synthesizedPartSources, fromPick) {
      case Ok(r): r;
      case Err(reason):
        statusMessage = reason;
        touch();
        return rejectedResult(fromPick.displayLabel, toPick.displayLabel, reason, preview);
    };
    workingRegistry = resolvedFrom.registry;
    if (resolvedFrom.synthesizedRef != null) synthesizedPorts.push(resolvedFrom.synthesizedRef);
    if (resolvedFrom.reusedRef != null) reusedPorts.push(resolvedFrom.reusedRef);

    final resolvedTo = switch ensurePortForPick(assembly, workingRegistry, synthesizedPartSources, toPick) {
      case Ok(r): r;
      case Err(reason):
        statusMessage = reason;
        touch();
        return rejectedResult(fromPick.displayLabel, toPick.displayLabel, reason, preview);
    };
    workingRegistry = resolvedTo.registry;
    if (resolvedTo.synthesizedRef != null) synthesizedPorts.push(resolvedTo.synthesizedRef);
    if (resolvedTo.reusedRef != null) reusedPorts.push(resolvedTo.reusedRef);

    final explicitAlign = alignMode != Auto
      || (effKind == Planar || effKind == Coaxial || effKind == Parallel);
    final mateDistance:Null<Float> = if (effKind == Distance) {
      Math.abs(distanceMm);
    } else if (effKind == Planar && Math.abs(distanceMm) > 1e-9 && selectedKind == Planar) {
      distanceMm;
    } else {
      null;
    };
    final mateAngle:Null<Float> = effKind == Angle ? angleDeg : null;

    final editRes = session.commitMateWithRegistry({
      fromOccurrence: resolvedFrom.occurrenceId,
      fromPort: resolvedFrom.portName,
      toOccurrence: resolvedTo.occurrenceId,
      toPort: resolvedTo.portName,
      kind: effKindStr,
      align: resolvedAlign,
      explicitAlign: explicitAlign,
      roll: appliedRoll,
      distance: mateDistance,
      angle: mateAngle,
      autoClearPose: true
    }, synthesizedPorts.length > 0 ? workingRegistry : null, synthesizedPartSources);

    final finalFromRef = '${resolvedFrom.occurrenceId}.${resolvedFrom.portName}';
    final finalToRef = '${resolvedTo.occurrenceId}.${resolvedTo.portName}';
    return switch editRes {
      case Ok(mateId):
        sourceRef = null;
        targetRef = null;
        hoveredRef = null;
        sourcePick = null;
        targetPick = null;
        hoveredPick = null;
        selectedKind = null;
        active = false;
        stagedMode = false;
        currentPreview = null;
        session.integrityOverlay.clearPreCommitPreview();
        lastMateId = mateId;
        lastSynthesizedPorts = synthesizedPorts;
        lastReusedPorts = reusedPorts;
        final rollNote = Math.abs(appliedRoll) > 1e-6 ? ', roll ${Math.round(appliedRoll)}deg' : "";
        statusMessage = 'Mated $finalFromRef -> $finalToRef (${kindPillLabel(effKind)}, $resolvedAlign$rollNote)';
        touch();
        {
          accepted: true,
          completed: true,
          mateId: mateId,
          mateKind: effKindStr,
          fromRef: finalFromRef,
          toRef: finalToRef,
          align: resolvedAlign,
          rollDeg: appliedRoll,
          synthesizedPorts: synthesizedPorts,
          reusedPorts: reusedPorts,
          preview: preview,
          message: statusMessage
        };
      case Err(reason):
        statusMessage = reason;
        touch();
        rejectedResult(finalFromRef, finalToRef, reason, preview);
    };
  }

  function ensurePortForPick(assembly:EvaluatedAssembly, workingRegistry:ComponentRegistry,
      synthesizedPartSources:Map<String, String>, pick:MatePickTarget):Result<ResolvedPickPort, String> {
    return switch pick.source {
      case Port(_, occId, portName, _, _):
        Ok({
          occurrenceId: occId,
          portName: portName,
          registry: workingRegistry,
          synthesizedPartSources: synthesizedPartSources,
          synthesizedRef: null,
          reusedRef: null
        });

      case BrepFace(occId, faceIndex, surfaceKind, topoKind, _):
        final occ = assembly.occurrence(occId);
        if (occ == null) return Err('Unknown occurrence "#$occId"');

        // 1. Reuse any existing matching TopologyAnchor port on this occurrence!
        final reused = findMatchingTopologyPort(occ, faceIndex, surfaceKind, topoKind, pick.localPoseMm);
        if (reused != null) {
          return Ok({
            occurrenceId: occId,
            portName: reused,
            registry: workingRegistry,
            synthesizedPartSources: synthesizedPartSources,
            synthesizedRef: null,
            reusedRef: '$occId.$reused'
          });
        }

        // 2. Synthesize a clean TopologyAnchor port via AST edit (for .part.hxon) or descriptor wrapper (for Code).
        final basePrefix = isAxialSurfaceKind(surfaceKind) ? "axis" : "face";
        final portName = freshTopologyPortName(occ, '${basePrefix}_$faceIndex');
        final bp = occ.blueprint;
        if (bp == null) return Err('Occurrence "#$occId" has no blueprint');
        final compiled = session.compiled(occId);
        if (compiled == null) return Err('Occurrence "#$occId" has no compiled B-Rep solid');
        final shape = compiled.part.shape;

        final nextRegistry = switch bp.body {
          case Part(HxonSource(_, partSource, _)):
            final latestSource = synthesizedPartSources.get(occ.componentId)
              ?? session.editablePartSource(occ.componentId)
              ?? partSource;
            final synth = try BlueprintSessionEdits.synthesizeTopologyPortInPartAst(latestSource, occ.componentId,
              occ.version, portName, {
                blueprint: bp,
                shape: shape,
                kind: topoKind,
                index: faceIndex
              });
            synthesizedPartSources.set(occ.componentId, synth.source);
            try BlueprintSessionEdits.replaceComponentInRegistry(workingRegistry, synth.descriptor);

          default:
            final existingDesc = try workingRegistry.resolve(occ.componentId, occ.version);
            final selector = BlueprintCompiler.captureTopologySelector(bp, shape, topoKind, faceIndex, false);
            final newPort = BlueprintPort.topology(portName, "cadkit.frame", "", topoKind, selector);
            final wrapped = BlueprintSessionEdits.wrapDescriptorWithTopologyPort(existingDesc, newPort);
            try BlueprintSessionEdits.replaceComponentInRegistry(workingRegistry, wrapped);
        };

        Ok({
          occurrenceId: occId,
          portName: portName,
          registry: nextRegistry,
          synthesizedPartSources: synthesizedPartSources,
          synthesizedRef: '$occId.$portName',
          reusedRef: null
        });
    };
  }

  function findMatchingTopologyPort(occ:ResolvedOccurrence, faceIndex:Int, surfaceKind:MateSurfaceKind,
      topoKind:TopologyKind, localPose:BlueprintPose):Null<String> {
    final bp = occ.blueprint;
    if (bp == null) return null;
    final expectedSelector = 'index:$faceIndex';
    final compiled = session.compiled(occ.id);

    // Exact selector match first.
    for (port in bp.ports) {
      if (port.anchor is TopologyAnchor(sel)) {
        if (sel.selector.trim() == expectedSelector && sel.kind == topoKind) {
          return port.name;
        }
      }
    }

    // Geometric equivalence match against resolved TopologyAnchor frames of matching TopologyKind.
    final isAxial = isAxialSurfaceKind(surfaceKind);
    for (port in bp.ports) {
      final sel = switch port.anchor {
        case TopologyAnchor(target): target;
        case DatumFrame(_): null;
      };
      if (sel == null || sel.kind != topoKind) continue;
      final existingPose = compiled?.port(port.name)?.pose;
      if (existingPose == null) continue;
      final zDot = Math.abs(existingPose.zx * localPose.zx + existingPose.zy * localPose.zy
        + existingPose.zz * localPose.zz);
      if (zDot < 0.999) continue;
      final dx = existingPose.ox - localPose.ox;
      final dy = existingPose.oy - localPose.oy;
      final dz = existingPose.oz - localPose.oz;
      if (isAxial) {
        final along = dx * localPose.zx + dy * localPose.zy + dz * localPose.zz;
        final px = dx - localPose.zx * along;
        final py = dy - localPose.zy * along;
        final pz = dz - localPose.zz * along;
        if (Math.sqrt(px * px + py * py + pz * pz) <= 1e-2) return port.name;
      } else {
        if (Math.sqrt(dx * dx + dy * dy + dz * dz) <= 1e-2) return port.name;
      }
    }
    return null;
  }

  static function freshTopologyPortName(occ:ResolvedOccurrence, baseName:String):String {
    final taken = Map<String, Bool>();
    final bp = occ.blueprint;
    if (bp != null) {
      for (p in bp.ports) taken.set(p.name, true);
    }
    if (!taken.exists(baseName)) return baseName;
    var index = 2;
    while (taken.exists('${baseName}_$index')) index++;
    return '${baseName}_$index';
  }

  function refreshPreview():Void {
    final from = sourcePick;
    final to = targetPick ?? hoveredPick;
    if (from == null || to == null || from.occurrenceId == to.occurrenceId) {
      currentPreview = null;
      session.integrityOverlay.clearPreCommitPreview();
      return;
    }
    currentPreview = previewPair(from, to);
    syncOverlayFromPreview(from, to, currentPreview);
  }

  function syncOverlayFromPreview(from:MatePickTarget, to:MatePickTarget,
      preview:Null<MatePreviewDiagnosis>):Void {
    if (preview == null || preview.status == Valid) {
      session.integrityOverlay.clearPreCommitPreview();
      return;
    }
    final health:MateHealthKind = preview.status == Conflicting ? Conflicting : Implied;
    final rgb = health == Conflicting
      ? BlueprintIntegrityOverlay.RED_CONFLICT_RGB.copy()
      : BlueprintIntegrityOverlay.AMBER_IMPLIED_RGB.copy();
    final mid = [
      (from.origin[0] + to.origin[0]) * 0.5,
      (from.origin[1] + to.origin[1]) * 0.5,
      (from.origin[2] + to.origin[2]) * 0.5
    ];
    final visual:MateHealthVisual = {
      mateId: "preview_mate",
      health: health,
      fromOccurrence: from.occurrenceId,
      toOccurrence: to.occurrenceId,
      fromPointM: from.origin.copy(),
      toPointM: to.origin.copy(),
      midpointM: mid,
      label: 'Preview: ${preview.statusLabel}',
      isPreCommitPreview: true,
      colorRgb: rgb
    };
    session.integrityOverlay.setPreCommitPreview([visual]);
  }

  function buildSolverBodiesAndMates(assembly:EvaluatedAssembly, fromPick:MatePickTarget, toPick:MatePickTarget,
      alreadyConstrainedTo:Bool, hasOppositeMate:Bool):{
        bodies:Array<ConstraintBody>,
        existingMates:Array<ConstraintMate>,
        fromPortName:String,
        toPortName:String
      } {
    final fromPortName = switch fromPick.source {
      case Port(_, _, name, _, _): name;
      case BrepFace(_, _, _, _, _): "__preview_from";
    };
    final toPortName = switch toPick.source {
      case Port(_, _, name, _, _): name;
      case BrepFace(_, _, _, _, _): "__preview_to";
    };

    final willClearToPose = !alreadyConstrainedTo && !hasOppositeMate;
    final isGrounded = Map<String, Bool>();
    for (occ in assembly.resolved) {
      final g = if (occ.grounded == true) {
        true;
      } else if (occ.grounded == false) {
        false;
      } else if (occ.id == toPick.occurrenceId && willClearToPose) {
        false;
      } else {
        occ.hasExplicitPose;
      };
      isGrounded.set(occ.id, g);
    }

    // Ensure at least one grounded anchor exists if all occurrences are ungrounded.
    var anyGrounded = false;
    for (g in isGrounded) {
      if (g) {
        anyGrounded = true;
        break;
      }
    }
    if (!anyGrounded) {
      final fromOcc = assembly.occurrence(fromPick.occurrenceId);
      if (fromOcc != null && fromOcc.grounded == null) isGrounded.set(fromOcc.id, true);
    }

    final bodies:Array<ConstraintBody> = [];
    for (occ in assembly.resolved) {
      final ports = Map<String, Transform3>();
      final localPoses = session.resolvePortPosesForOccurrence(occ);
      for (name => pose in localPoses) {
        ports.set(name, pose.toTransform3());
      }
      if (occ.id == fromPick.occurrenceId && fromPortName == "__preview_from") {
        ports.set(fromPortName, fromPick.localPoseMm.toTransform3());
      }
      if (occ.id == toPick.occurrenceId && toPortName == "__preview_to") {
        ports.set(toPortName, toPick.localPoseMm.toTransform3());
      }
      bodies.push({
        id: occ.id,
        initialPose: occ.pose.toTransform3(),
        grounded: isGrounded.get(occ.id) == true,
        ports: ports
      });
    }

    final existingMates:Array<ConstraintMate> = [];
    final usedIds = Map<String, Bool>();
    for (i in 0...assembly.mates.length) {
      final m = assembly.mates[i];
      final kind = ConstraintMateKind.parse(m.kind);
      if (kind == null) continue;
      final f = BlueprintJointPreview.splitPortRef(m.from);
      final t = BlueprintJointPreview.splitPortRef(m.to);
      if (f == null || t == null || f.occId == t.occId) continue;
      final fallbackId = m.label.trim() != "" ? m.label.trim() : m.to;
      final baseId = m.id ?? fallbackId;
      final solverId = usedIds.exists(baseId) ? '$baseId#$i' : baseId;
      usedIds.set(solverId, true);
      final alignVal:Null<String> = if (kind == ConstraintMateKind.Planar || kind == ConstraintMateKind.Coaxial
        || kind == ConstraintMateKind.Parallel) {
          m.explicitAlign ? m.align : null;
        } else {
        m.align;
      };
      existingMates.push({
        id: solverId,
        fromBody: f.occId,
        fromPort: f.portName,
        toBody: t.occId,
        toPort: t.portName,
        kind: kind,
        align: alignVal,
        rollDeg: m.roll,
        offsetX: m.offsetX,
        offsetY: m.offsetY,
        offsetZ: m.offsetZ,
        distance: m.distance,
        angleDeg: m.angle,
        axis: Vec3(m.axisX, m.axisY, m.axisZ),
        min: m.min,
        max: m.max,
        value: m.value,
        driven: m.explicitValue
      });
    }

    return {
      bodies: bodies,
      existingMates: existingMates,
      fromPortName: fromPortName,
      toPortName: toPortName
    };
  }

  function resolvePortPick(portRef:String):Null<MatePickTarget> {
    final assembly = session.evaluated();
    if (session.closed || assembly == null) return null;
    final markers = portMarkers();
    final marker = findMarker(markers, portRef);
    if (marker == null) return null;
    final occ = assembly.occurrence(marker.occurrenceId);
    if (occ == null) return null;
    final localPose = session.resolvePortLocalPose(occ, marker.portName) ?? BlueprintPose.identity();
    return {
      occurrenceId: marker.occurrenceId,
      source: Port(marker.ref, marker.occurrenceId, marker.portName, marker.portKind, marker.isTopologyResolved),
      surfaceKind: marker.surfaceKind,
      displayLabel: marker.ref,
      origin: marker.origin.copy(),
      axisX: marker.axisX.copy(),
      axisY: marker.axisY.copy(),
      axisZ: marker.axisZ.copy(),
      localPoseMm: localPose,
      worldPoseMm: marker.worldPoseMm
    };
  }

  function computeAlignVectors(fromAxisZ:Array<Float>, toAxisZ:Array<Float>):String {
    return switch alignMode {
      case Coincident: "coincident";
      case FaceToFace: "face_to_face";
      case Auto:
        final zDot = dot(fromAxisZ, toAxisZ);
        zDot < -0.5 ? "face_to_face" : "coincident";
    };
  }

  function collectOccurrenceMarkers(occ:ResolvedOccurrence, out:Array<PortMarker3D>):Void {
    final bp = occ.blueprint;
    if (bp == null) return;
    final compiled = session.compiled(occ.id);
    final seen = Map<String, Bool>();

    for (port in bp.ports) {
      final localPose = session.resolvePortLocalPose(occ, port.name);
      if (localPose == null) continue;
      final isTopology = switch port.anchor {
        case DatumFrame(_): false;
        case TopologyAnchor(_): true;
      };
      seen.set(port.name, true);
      out.push(buildMarker(occ, port.name, port.kind, localPose, isTopology));
    }

    if (compiled != null) {
      final extraNames:Array<String> = [];
      for (portName in compiled.ports.keys()) {
        if (!seen.exists(portName)) extraNames.push(portName);
      }
      extraNames.sort((a, b) -> std.Comparison.compare(a, b));
      for (portName in extraNames) {
        final compPort = compiled.port(portName);
        if (compPort == null) continue;
        out.push(buildMarker(occ, compPort.name, compPort.kind, compPort.pose, true));
      }
    }
  }

  static function buildMarker(occ:ResolvedOccurrence, portName:String, portKind:String, localPose:BlueprintPose,
      isTopologyResolved:Bool):PortMarker3D {
    final world = occ.pose.compose(localPose);
    final scale = CadSceneGeometry.METRES_PER_MILLIMETRE;
    return {
      ref: '${occ.id}.$portName',
      occurrenceId: occ.id,
      portName: portName,
      portKind: portKind,
      origin: [world.ox * scale, world.oy * scale, world.oz * scale],
      axisX: normalizeOr(world.xx, world.xy, world.xz, [1.0, 0.0, 0.0]),
      axisY: normalizeOr(world.yx, world.yy, world.yz, [0.0, 1.0, 0.0]),
      axisZ: normalizeOr(world.zx, world.zy, world.zz, [0.0, 0.0, 1.0]),
      worldPoseMm: world,
      role: Available,
      isTopologyResolved: isTopologyResolved,
      surfaceKind: NamedPort
    };
  }

  static function withRole(marker:PortMarker3D, role:PortMarkerRole):PortMarker3D {
    return {
      ref: marker.ref,
      occurrenceId: marker.occurrenceId,
      portName: marker.portName,
      portKind: marker.portKind,
      origin: marker.origin,
      axisX: marker.axisX,
      axisY: marker.axisY,
      axisZ: marker.axisZ,
      worldPoseMm: marker.worldPoseMm,
      role: role,
      isTopologyResolved: marker.isTopologyResolved,
      surfaceKind: marker.surfaceKind
    };
  }

  static function classifySurfaceKind(kind:CadKit.SurfaceKind):MateSurfaceKind {
    return switch kind {
      case Plane: Plane;
      case Cylinder: Cylinder;
      case Cone: Cone;
      case Torus: Torus;
      case Sphere: Sphere;
      default: Other;
    };
  }

  static function markerPickPriority(marker:PortMarker3D):Int {
    return switch marker.role {
      case CompatibleTarget: 3;
      case Available: 2;
      case Source: 1;
      case Incompatible: 0;
    };
  }

  static function findMarker(markers:Array<PortMarker3D>, ref:String):Null<PortMarker3D> {
    for (marker in markers) {
      if (marker.ref == ref) return marker;
    }
    return null;
  }

  function rejectedResult(fromRef:Null<String>, toRef:Null<String>, message:String,
      ?preview:MatePreviewDiagnosis):MateClickResult {
    return {
      accepted: false,
      completed: false,
      mateId: null,
      mateKind: null,
      fromRef: fromRef,
      toRef: toRef,
      align: null,
      rollDeg: rollDeg,
      synthesizedPorts: [],
      reusedPorts: [],
      preview: preview,
      message: message
    };
  }

  function touch():Void {
    revision++;
    session.notifyAuthoringToolChanged();
  }

  static function dot(a:Array<Float>, b:Array<Float>):Float
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];

  static function normalize3(x:Float, y:Float, z:Float):Null<Array<Float>> {
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) return null;
    final len = Math.sqrt(x * x + y * y + z * z);
    if (len <= 1e-12) return null;
    return [x / len, y / len, z / len];
  }

  static function normalizeOr(x:Float, y:Float, z:Float, fallback:Array<Float>):Array<Float> {
    return normalize3(x, y, z) ?? fallback;
  }
}
