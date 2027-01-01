package materia.sim.blueprint.ui;

import app.core.editor.viewport.ActiveViewportTool.ViewportToolHandle;
import materia.component.Blueprint.TopologyKind;
import materia.kinematics.AssemblyConstraintSolver.ConstraintMateKind;
import materia.sim.blueprint.ui.BlueprintMateCommit;
import materia.sim.blueprint.ui.BlueprintMatePicking;
import materia.sim.blueprint.ui.BlueprintMatePreview;
import materia.sim.blueprint.ui.BlueprintMatePreview.MateOptions;
import materia.sim.blueprint.ui.BlueprintMateTypes.MateClickResult;
import materia.sim.blueprint.ui.BlueprintMateTypes.MatePickTarget;
import materia.sim.blueprint.ui.BlueprintMateTypes.MatePreviewDiagnosis;
import materia.sim.blueprint.ui.BlueprintMateTypes.PortMarker3D;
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
    clearDraft();
    active = true;
    stagedMode = staged;
    lastMateId = null;
    statusMessage = "Pick source port or surface in 3D (Esc cancels)";
    touch();
  }

  /** Exit interactive 3D mate mode and clear pending pick & preview state. */
  public function cancel():Void {
    final hadPreview = currentPreview != null || session.integrityOverlay.previewMateVisuals.length > 0;
    if (!active && sourceRef == null && targetRef == null && hoveredRef == null && statusMessage == "" && !hadPreview) {
      return;
    }
    clearDraft();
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
      if (from != null && to != null) BlueprintMatePreview.alignFor(Auto, from.axisZ, to.axisZ) else "coincident";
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
    return BlueprintMatePreview.alignFor(alignMode, from.axisZ, to.axisZ);
  }

  /**
   * Inspect a raw OCCT B-Rep face on `#occurrenceId` by 0-based `faceIndex` and build a world-space
   * `MatePickTarget` with surface kind (`Plane`, `Cylinder`, `Cone`, `Torus`, `Sphere`, `Other`)
   * and exact local/world 3D frame.
   */
  public function pickBrepFace(occurrenceId:String, faceIndex:Int):Result<MatePickTarget, String> {
    return BlueprintMatePicking.pickBrepFace(session, occurrenceId, faceIndex);
  }

  /**
   * Project every evaluated datum port and OCCT-resolved topology port on the active assembly
   * into 3D world space (metres, with origin, basis axes, and `occId.portName` reference).
   */
  public function portMarkers():Array<PortMarker3D> {
    return BlueprintMatePicking.portMarkers(session, sourceRef, sourcePick);
  }

  /**
   * Ray-pick the closest 3D port marker within `maxDistanceM` perpendicular distance of `(rayOrigin, rayDir)`.
   * Prefers compatible targets when a source port is already selected and markers are colocated.
   */
  public function pickPort(rayOrigin:Array<Float>, rayDir:Array<Float>,
      maxDistanceM:Float = DEFAULT_PICK_RADIUS_M):Null<PortMarker3D> {
    return BlueprintMatePicking.pickMarker(portMarkers(), rayOrigin, rayDir, maxDistanceM);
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
    return brepPick(occurrenceId, faceIndex, true);
  }

  /** Stage a raw B-Rep face/axis pick for pre-commit preview + pill switching before calling `confirm()`. */
  public function stageBrepFace(occurrenceId:String, faceIndex:Int):MateClickResult {
    return brepPick(occurrenceId, faceIndex, false);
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
    return BlueprintMatePreview.previewPair(session, fromPick, toPick, options(fromPick, toPick));
  }

  function options(fromPick:MatePickTarget, toPick:MatePickTarget):MateOptions {
    return {
      kind: selectedKind ?? defaultMateKindFor(fromPick.surfaceKind, toPick.surfaceKind),
      selectedKind: selectedKind,
      alignMode: alignMode,
      rollDeg: rollDeg,
      distanceMm: distanceMm,
      angleDeg: angleDeg
    };
  }

  function brepPick(occurrenceId:String, faceIndex:Int, autoCommit:Bool):MateClickResult {
    return switch pickBrepFace(occurrenceId, faceIndex) {
      case Ok(target): handleTargetPick(target, target.displayLabel, autoCommit);
      case Err(reason):
        statusMessage = reason;
        touch();
        rejectedResult(sourceRef, '$occurrenceId.face#$faceIndex', reason);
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
        align: BlueprintMatePreview.alignFor(alignMode, existingSource.axisZ, clicked.axisZ),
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
    BlueprintMatePreview.syncOverlay(session, fromPick, toPick, preview);

    final result = BlueprintMateCommit.commit(session, assembly, fromPick, toPick, options(fromPick, toPick), preview);
    if (result.completed) {
      clearDraft();
      lastMateId = result.mateId;
      lastSynthesizedPorts = result.synthesizedPorts;
      lastReusedPorts = result.reusedPorts;
    }
    statusMessage = result.message;
    touch();
    return result;
  }

  /** Drop the picks, kind override and preview, and leave mate mode. */
  function clearDraft():Void {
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
    BlueprintMatePreview.syncOverlay(session, from, to, currentPreview);
  }

  function resolvePortPick(portRef:String):Null<MatePickTarget> {
    return BlueprintMatePicking.resolvePortPick(session, portMarkers(), portRef);
  }

  function rejectedResult(fromRef:Null<String>, toRef:Null<String>, message:String):MateClickResult {
    return BlueprintMateCommit.rejected(fromRef, toRef, message, rollDeg);
  }

  function touch():Void {
    revision++;
    session.notifyAuthoringToolChanged();
  }
}
