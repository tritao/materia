package materia.sim.blueprint.ui;

import materia.cad.parametric.BlueprintCompiler;
import materia.component.Blueprint.BlueprintPort;
import materia.component.Blueprint.BlueprintPose;
import materia.component.Blueprint.TopologyKind;
import materia.component.ComponentRegistry;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import materia.sim.blueprint.ui.BlueprintMatePreview;
import materia.sim.blueprint.ui.BlueprintMatePreview.MateOptions;
import materia.sim.blueprint.ui.BlueprintMateTool.MateKindOption;
import materia.sim.blueprint.ui.BlueprintMateTool.MateSurfaceKind;
import materia.sim.blueprint.ui.BlueprintMateTool.PortSnapAlignMode;
import materia.sim.blueprint.ui.BlueprintMateTypes.MateClickResult;
import materia.sim.blueprint.ui.BlueprintMateTypes.MatePickTarget;
import materia.sim.blueprint.ui.BlueprintMateTypes.MatePreviewDiagnosis;

private typedef ResolvedPickPort = {
  final occurrenceId:String;
  final portName:String;
  final registry:ComponentRegistry;
  final synthesizedPartSources:Map<String, String>;
  final synthesizedRef:Null<String>;
  final reusedRef:Null<String>;
}

/** Synthesize or reuse both ports, then commit the mate to the session as one edit. */
internal function commit(session:BlueprintAssemblySession, assembly:EvaluatedAssembly, fromPick:MatePickTarget,
    toPick:MatePickTarget, options:MateOptions, preview:Null<MatePreviewDiagnosis>):MateClickResult {
  final effKind = options.kind;
  final effKindStr = BlueprintMateTool.kindValue(effKind);
  final resolvedAlign = BlueprintMatePreview.alignFor(options.alignMode, fromPick.axisZ, toPick.axisZ);
  final appliedRoll = options.rollDeg;
  var workingRegistry = session.registry.fork();
  final synthesizedPartSources = Map<String, String>();
  final synthesizedPorts:Array<String> = [];
  final reusedPorts:Array<String> = [];

  final resolvedFrom = switch ensurePortForPick(session, assembly, workingRegistry, synthesizedPartSources, fromPick) {
    case Ok(r): r;
    case Err(reason):
      return rejected(fromPick.displayLabel, toPick.displayLabel, reason, appliedRoll, preview);
  };
  workingRegistry = resolvedFrom.registry;
  if (resolvedFrom.synthesizedRef != null) synthesizedPorts.push(resolvedFrom.synthesizedRef);
  if (resolvedFrom.reusedRef != null) reusedPorts.push(resolvedFrom.reusedRef);

  final resolvedTo = switch ensurePortForPick(session, assembly, workingRegistry, synthesizedPartSources, toPick) {
    case Ok(r): r;
    case Err(reason):
      return rejected(fromPick.displayLabel, toPick.displayLabel, reason, appliedRoll, preview);
  };
  workingRegistry = resolvedTo.registry;
  if (resolvedTo.synthesizedRef != null) synthesizedPorts.push(resolvedTo.synthesizedRef);
  if (resolvedTo.reusedRef != null) reusedPorts.push(resolvedTo.reusedRef);

  final explicitAlign = options.alignMode != Auto
    || (effKind == Planar || effKind == Coaxial || effKind == Parallel);
  final mateDistance:Null<Float> = if (effKind == Distance) {
    Math.abs(options.distanceMm);
  } else if (effKind == Planar && Math.abs(options.distanceMm) > 1e-9 && options.selectedKind == Planar) {
    options.distanceMm;
  } else {
    null;
  };
  final mateAngle:Null<Float> = effKind == Angle ? options.angleDeg : null;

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
      final rollNote = Math.abs(appliedRoll) > 1e-6 ? ', roll ${Math.round(appliedRoll)}deg' : "";
      final label = BlueprintMateTool.kindPillLabel(effKind);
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
        message: 'Mated $finalFromRef -> $finalToRef ($label, $resolvedAlign$rollNote)'
      };
    case Err(reason):
      rejected(finalFromRef, finalToRef, reason, appliedRoll, preview);
  };
}

/** A click, stage or confirm that changed no assembly state. */
internal function rejected(fromRef:Null<String>, toRef:Null<String>, message:String, rollDeg:Float,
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

function ensurePortForPick(session:BlueprintAssemblySession, assembly:EvaluatedAssembly,
    workingRegistry:ComponentRegistry,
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
      final reused = findMatchingTopologyPort(session, occ, faceIndex, surfaceKind, topoKind, pick.localPoseMm);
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
      final basePrefix = BlueprintMateTool.isAxialSurfaceKind(surfaceKind) ? "axis" : "face";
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

function findMatchingTopologyPort(session:BlueprintAssemblySession, occ:ResolvedOccurrence, faceIndex:Int,
    surfaceKind:MateSurfaceKind,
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
  final isAxial = BlueprintMateTool.isAxialSurfaceKind(surfaceKind);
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

function freshTopologyPortName(occ:ResolvedOccurrence, baseName:String):String {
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
