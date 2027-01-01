package materia.sim.blueprint.ui;

import materia.cad.parametric.BlueprintCompiler;
import materia.cad.parametric.GeometricConnectors;
import materia.cad.scene.CadSceneGeometry;
import materia.component.Blueprint.BlueprintPose;
import materia.component.Blueprint.TopologyKind;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import materia.sim.blueprint.ui.BlueprintMateTool.MateSurfaceKind;
import materia.sim.blueprint.ui.BlueprintMateTool.PortMarkerRole;
import materia.sim.blueprint.ui.BlueprintMateTypes.MatePickTarget;
import materia.sim.blueprint.ui.BlueprintMateTypes.PortMarker3D;

/** Every datum and topology port in world space, with roles relative to the picked source. */
internal function portMarkers(session:BlueprintAssemblySession, sourceRef:Null<String>,
    sourcePick:Null<MatePickTarget>):Array<PortMarker3D> {
  final assembly = session.evaluated();
  if (session.closed || assembly == null) return [];

  final raw:Array<PortMarker3D> = [];
  for (occ in assembly.resolved) {
    collectOccurrenceMarkers(session, occ, raw);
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
    } else if (BlueprintMateTool.isCompatibleTarget(sourceMarker, marker)) {
      CompatibleTarget;
    } else {
      Incompatible;
    };
    out.push(withRole(marker, role));
  }
  return out;
}

/** Closest of `markers` to the ray within `maxDistanceM`, preferring compatible targets when colocated. */
internal function pickMarker(markers:Array<PortMarker3D>, rayOrigin:Array<Float>, rayDir:Array<Float>,
    maxDistanceM:Float):Null<PortMarker3D> {
  if (rayOrigin.length < 3 || rayDir.length < 3 || !Math.isFinite(maxDistanceM) || maxDistanceM <= 0.0) {
    return null;
  }
  final dir = normalize3(rayDir[0], rayDir[1], rayDir[2]);
  if (dir == null) return null;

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

/** World-space pick target for one raw B-Rep face of `#occurrenceId`. */
internal function pickBrepFace(session:BlueprintAssemblySession, occurrenceId:String,
    faceIndex:Int):Result<MatePickTarget, String> {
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
  final topoKind:TopologyKind = BlueprintMateTool.isAxialSurfaceKind(surfaceKind)
    ? TopologyKind.Axis : TopologyKind.Face;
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

/** Pick target for the named port `portRef`, or null when no marker carries that reference. */
internal function resolvePortPick(session:BlueprintAssemblySession, markers:Array<PortMarker3D>,
    portRef:String):Null<MatePickTarget> {
  final assembly = session.evaluated();
  if (session.closed || assembly == null) return null;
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

function collectOccurrenceMarkers(session:BlueprintAssemblySession, occ:ResolvedOccurrence,
    out:Array<PortMarker3D>):Void {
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

function buildMarker(occ:ResolvedOccurrence, portName:String, portKind:String, localPose:BlueprintPose,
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

function withRole(marker:PortMarker3D, role:PortMarkerRole):PortMarker3D {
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

function classifySurfaceKind(kind:CadKit.SurfaceKind):MateSurfaceKind {
  return switch kind {
    case Plane: Plane;
    case Cylinder: Cylinder;
    case Cone: Cone;
    case Torus: Torus;
    case Sphere: Sphere;
    default: Other;
  };
}

function markerPickPriority(marker:PortMarker3D):Int {
  return switch marker.role {
    case CompatibleTarget: 3;
    case Available: 2;
    case Source: 1;
    case Incompatible: 0;
  };
}

function findMarker(markers:Array<PortMarker3D>, ref:String):Null<PortMarker3D> {
  for (marker in markers) {
    if (marker.ref == ref) return marker;
  }
  return null;
}

internal function dot(a:Array<Float>, b:Array<Float>):Float
  return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];

function normalize3(x:Float, y:Float, z:Float):Null<Array<Float>> {
  if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) return null;
  final len = Math.sqrt(x * x + y * y + z * z);
  if (len <= 1e-12) return null;
  return [x / len, y / len, z / len];
}

function normalizeOr(x:Float, y:Float, z:Float, fallback:Array<Float>):Array<Float> {
  return normalize3(x, y, z) ?? fallback;
}
