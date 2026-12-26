package app;

import componentkit.Blueprint.BlueprintPose;
import projectkit.authoring.ComponentAssembly.ResolvedOccurrence;

/** Alignment policy for 3D port-to-port snap mating. */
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
}

/** Structured outcome of a single port-snap click or ray pick. */
typedef PortSnapResult = {
  final accepted:Bool;
  final completed:Bool;
  final mateId:Null<String>;
  final fromRef:Null<String>;
  final toRef:Null<String>;
  final align:Null<String>;
  final rollDeg:Float;
  final message:String;
}

/**
 * Interactive 3D port-to-port snap mating controller for ADR-006 `BlueprintAssemblySession`.
 *
 * Projects every evaluated datum port and OCCT-resolved topology port into 3D world metres,
 * supports two-click ray picking, automatically chooses `face_to_face` when outward `+Z` normals
 * oppose (`zDot < -0.5`) or `coincident` otherwise (with manual alignment override and 90° roll
 * stepping), and commits an atomic undoable `BlueprintAssemblySession.snapMate(...)`.
 */
class BlueprintPortSnapTool {
  public static inline final DEFAULT_PICK_RADIUS_M:Float = 0.05;
  static final ROLL_STEPS:Array<Float> = [0.0, 90.0, 180.0, -90.0];

  final session:BlueprintAssemblySession;

  public private(set) var active:Bool = false;
  public private(set) var sourceRef:Null<String> = null;
  public private(set) var hoveredRef:Null<String> = null;
  public private(set) var alignMode:PortSnapAlignMode = Auto;
  public private(set) var rollDeg:Float = 0.0;
  public private(set) var lastMateId:Null<String> = null;
  public private(set) var statusMessage:String = "";
  public private(set) var revision:Int = 0;

  public function new(session:BlueprintAssemblySession) {
    this.session = session;
  }

  /** Enter interactive 3D port-snap mode, clearing any prior draft pick. */
  public function activate():Void {
    active = true;
    sourceRef = null;
    hoveredRef = null;
    lastMateId = null;
    statusMessage = "Pick source anchor port in 3D (Esc cancels)";
    touch();
  }

  /** Exit interactive 3D port-snap mode and clear pending pick state. */
  public function cancel():Void {
    if (!active && sourceRef == null && hoveredRef == null && statusMessage == "") return;
    active = false;
    sourceRef = null;
    hoveredRef = null;
    statusMessage = "";
    touch();
  }

  /** Toggle 3D port-snap mode on or off and return the new active state. */
  public function toggle():Bool {
    if (active) cancel();
    else activate();
    return active;
  }

  /** Explicitly set the alignment mode (`Auto`, `Coincident`, or `FaceToFace`). */
  public function setAlignMode(mode:PortSnapAlignMode):Void {
    if (alignMode == mode) return;
    alignMode = mode;
    touch();
  }

  /** Cycle alignment mode `Auto -> Coincident -> FaceToFace -> Auto`. */
  public function cycleAlignMode():PortSnapAlignMode {
    alignMode = switch alignMode {
      case Auto: Coincident;
      case Coincident: FaceToFace;
      case FaceToFace: Auto;
    };
    touch();
    return alignMode;
  }

  /** Toggle explicit override between `Coincident` and `FaceToFace`. */
  public function toggleAlignOverride():PortSnapAlignMode {
    alignMode = switch alignMode {
      case FaceToFace: Coincident;
      case Auto | Coincident: FaceToFace;
    };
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
    touch();
    return rollDeg;
  }

  /** Set an explicit roll angle in degrees (normalized to finite value). */
  public function setRollDeg(deg:Float):Void {
    if (!Math.isFinite(deg) || Math.abs(rollDeg - deg) <= 1e-9) return;
    rollDeg = deg;
    touch();
  }

  /** Update the currently hovered port reference for viewport highlighting. */
  public function setHoveredRef(ref:Null<String>):Void {
    if (hoveredRef == ref) return;
    hoveredRef = ref;
    touch();
  }

  /** Whether a port kind denotes a non-mechanical utility/service connection rather than a mount frame. */
  public static function isServicePortKind(kind:String):Bool {
    final k = kind.trim().toLowerCase();
    return k.startsWith("electrical.") || k.startsWith("fluid.") || k.startsWith("pneumatic.")
      || k.startsWith("hydraulic.") || k.startsWith("signal.") || k.startsWith("network.")
      || k.startsWith("data.");
  }

  /** Whether `target` is a compatible second-click snap target for `source`. */
  public static function isCompatibleTarget(source:PortMarker3D, target:PortMarker3D):Bool {
    if (source.occurrenceId == target.occurrenceId) return false;
    return isServicePortKind(source.portKind) == isServicePortKind(target.portKind);
  }

  /**
   * Compute the mate `align` mode (`"face_to_face"` or `"coincident"`) between `from` and `to`.
   * In `Auto` mode, opposing outward `+Z` normals (`zDot < -0.5`) select `"face_to_face"`.
   */
  public function computeAlign(from:PortMarker3D, to:PortMarker3D):String {
    return switch alignMode {
      case Coincident: "coincident";
      case FaceToFace: "face_to_face";
      case Auto:
        final zDot = dot(from.axisZ, to.axisZ);
        zDot < -0.5 ? "face_to_face" : "coincident";
    };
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
    if (sourceMarker == null) return raw;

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
    if (rayOrigin.length < 3 || rayDir.length < 3 || !Math.isFinite(maxDistanceM) || maxDistanceM <= 0.0)
      return null;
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
      maxDistanceM:Float = DEFAULT_PICK_RADIUS_M):PortSnapResult {
    final picked = pickPort(rayOrigin, rayDir, maxDistanceM);
    if (picked == null) {
      statusMessage = sourceRef == null
        ? "No port near cursor — click a port marker (Esc cancels)"
        : 'Source: $sourceRef — no target port near cursor (Esc cancels)';
      touch();
      return {
        accepted: false,
        completed: false,
        mateId: null,
        fromRef: sourceRef,
        toRef: null,
        align: null,
        rollDeg: rollDeg,
        message: statusMessage
      };
    }
    return clickPort(picked.ref);
  }

  /** Drive one interactive click directly on a resolved `"occId.portName"` port reference. */
  public function clickPort(portRef:String):PortSnapResult {
    if (session.closed || session.evaluated() == null) {
      return rejectedResult(null, portRef, "No open blueprint assembly");
    }
    final markers = portMarkers();
    final clicked = findMarker(markers, portRef);
    if (clicked == null) {
      return rejectedResult(sourceRef, portRef, 'Unknown port "$portRef"');
    }

    if (!active) active = true;

    final currentSourceRef = sourceRef;
    if (currentSourceRef == null) {
      sourceRef = clicked.ref;
      lastMateId = null;
      statusMessage = 'Source: ${clicked.ref} — pick target port on another component (Esc cancels)';
      touch();
      return {
        accepted: true,
        completed: false,
        mateId: null,
        fromRef: clicked.ref,
        toRef: null,
        align: null,
        rollDeg: rollDeg,
        message: statusMessage
      };
    }

    final sourceMarker = findMarker(markers, currentSourceRef);
    if (sourceMarker == null) {
      sourceRef = clicked.ref;
      statusMessage = 'Source: ${clicked.ref} — pick target port on another component (Esc cancels)';
      touch();
      return {
        accepted: true,
        completed: false,
        mateId: null,
        fromRef: clicked.ref,
        toRef: null,
        align: null,
        rollDeg: rollDeg,
        message: statusMessage
      };
    }

    if (clicked.occurrenceId == sourceMarker.occurrenceId) {
      final msg = 'Cannot snap #${sourceMarker.occurrenceId} to itself — pick a port on another component';
      statusMessage = msg;
      touch();
      return rejectedResult(sourceMarker.ref, clicked.ref, msg);
    }

    final resolvedAlign = computeAlign(sourceMarker, clicked);
    final appliedRoll = rollDeg;
    return switch session.snapMate(sourceMarker.occurrenceId, sourceMarker.portName, clicked.occurrenceId,
      clicked.portName, null, null, true, resolvedAlign, appliedRoll) {
        case Ok(mateId):
          sourceRef = null;
          hoveredRef = null;
          active = false;
          lastMateId = mateId;
          final rollNote = Math.abs(appliedRoll) > 1e-6 ? ', roll ${Math.round(appliedRoll)}deg' : "";
          statusMessage = 'Snapped ${sourceMarker.ref} -> ${clicked.ref} ($resolvedAlign$rollNote)';
          touch();
          {
            accepted: true,
            completed: true,
            mateId: mateId,
            fromRef: sourceMarker.ref,
            toRef: clicked.ref,
            align: resolvedAlign,
            rollDeg: appliedRoll,
            message: statusMessage
          };
        case Err(reason):
          statusMessage = reason;
          touch();
          rejectedResult(sourceMarker.ref, clicked.ref, reason);
      };
  }

  function collectOccurrenceMarkers(occ:ResolvedOccurrence, out:Array<PortMarker3D>):Void {
    final bp = occ.blueprint;
    if (bp == null) return;
    final compiled = session.compiled(occ.id);
    final seen = new Map<String, Bool>();

    for (port in bp.ports) {
      final resolvedLocal:Null<{pose:BlueprintPose, topology:Bool}> = switch port.anchor {
        case DatumFrame(pose): {pose: pose, topology: false};
        case TopologyAnchor(_):
          final compPort = compiled?.port(port.name);
          compPort == null ? null : {pose: compPort.pose, topology: true};
      };
      if (resolvedLocal == null) continue;
      seen.set(port.name, true);
      out.push(buildMarker(occ, port.name, port.kind, resolvedLocal.pose, resolvedLocal.topology));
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
      isTopologyResolved: isTopologyResolved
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
      isTopologyResolved: marker.isTopologyResolved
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
    for (marker in markers) if (marker.ref == ref) return marker;
    return null;
  }

  function rejectedResult(fromRef:Null<String>, toRef:Null<String>, message:String):PortSnapResult {
    return {
      accepted: false,
      completed: false,
      mateId: null,
      fromRef: fromRef,
      toRef: toRef,
      align: null,
      rollDeg: rollDeg,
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
