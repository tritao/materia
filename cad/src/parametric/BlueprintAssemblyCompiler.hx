package materia.cad.parametric;

import materia.assembly.AssemblyFrames;
import materia.cad.Shape;
import materia.cad.modeling.Part;
import materia.cad.parametric.BlueprintCompiler.CompileAssemblyOptions;
import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.cad.parametric.BlueprintCompiler.CompiledBlueprintAssembly;
import materia.cad.parametric.BlueprintCompiler.ResolvedPort;
import materia.component.Blueprint.BlueprintPose;
import materia.component.ComponentRegistry;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;

/** The two-stage compile of an `EvaluatedAssembly`; `BlueprintCompiler.compileAssembly` documents the stages. */
internal class BlueprintAssemblyCompiler {
  internal static function compile(assembly:EvaluatedAssembly, registry:ComponentRegistry,
      ?options:CompileAssemblyOptions):Result<CompiledBlueprintAssembly, String> {
    if (assembly.resolved.length == 0) {
      return Err('EvaluatedAssembly "${assembly.name}" has no resolved occurrences');
    }
    final assetStore = options?.assetStore;
    final maxDepth = options?.maxDepth ?? 16;
    final externalCache = options?.cache;

    final compiledChildren = Map<String, CompiledBlueprint>();
    final pass = BlueprintCompilePass(registry, assetStore, externalCache, options?.externalFeature);
    defer pass.close();
    final inPassPrototypes = pass.prototypes;
    final resolvedLocalPorts = Map<String, Map<String, BlueprintPose>>();
    final transformedShapes:Array<Shape> = [];

    function closeOwned():Void {
      for (child in compiledChildren) child.close();
    }

    defer {
      for (shape in transformedShapes) shape.close();
    }

    try {
      for (occ in assembly.resolved) {
        final bp = occ.blueprint;
        if (bp == null) {
          closeOwned();
          return Err('EvaluatedAssembly "${assembly.name}" occurrence "${occ.id}" has no blueprint');
        }
        final childHash = occ.hash ?? bp.hash();
        final proto = inPassPrototypes.get(childHash);
        final cachedChild = (proto == null || proto.part.shape.isClosed()) && externalCache != null
          ? externalCache.get(childHash) : null;
        final childCompiled:CompiledBlueprint = if (proto != null && !proto.part.shape.isClosed()) {
          CompiledBlueprintCache.cloneCompiled(proto);
        } else if (cachedChild != null && !cachedChild.isClosed()) {
          final cloned = cachedChild.cloneCompiled();
          externalCache?.recordHits(1);
          inPassPrototypes.set(childHash, cloned);
          cloned;
        } else {
          final compiled = switch BlueprintCompiler.compileInternal(bp, pass, maxDepth, []) {
            case Ok(c): c;
            case Err(e):
              closeOwned();
              return Err('Occurrence "${occ.id}" ("${occ.componentId}"): $e');
          };
          inPassPrototypes.set(childHash, compiled);
          compiled;
        };
        compiledChildren.set(occ.id, childCompiled);

        final localPorts = Map<String, BlueprintPose>();
        for (portName => rp in childCompiled.ports) localPorts.set(portName, rp.pose);
        resolvedLocalPorts.set(occ.id, localPorts);
      }

      final finalAssembly = if (assembly.pendingTopologyMates.length > 0) {
        if (BlueprintCompiler.addMateFacePorts(assembly, resolvedLocalPorts,
          id -> compiledChildren.get(id)?.part?.shape) is Err(reason)) {
          closeOwned();
          return Err('EvaluatedAssembly "${assembly.name}": $reason');
        }
        switch assembly.resolveWithPortFrames(resolvedLocalPorts) {
          case Ok(solved): solved;
          case Err(reason):
            closeOwned();
            return Err('EvaluatedAssembly "${assembly.name}" Stage-2 topology mate solve failed: $reason');
        }
      } else {
        assembly;
      };

      final worldPorts = Map<String, ResolvedPort>();
      for (occ in finalAssembly.resolved) {
        final childCompiled = compiledChildren.get(occ.id);
        if (childCompiled == null) continue;
        if (!occ.pose.isValid()) {
          closeOwned();
          return Err('EvaluatedAssembly "${assembly.name}" occurrence "${occ.id}" has an invalid solved pose');
        }
        final occFrame = BlueprintCompiler.poseToFrame(occ.pose);
        final placedShape = PlacementFrames.fromAssemblyFrame(occFrame).location.apply(childCompiled.part.shape);
        transformedShapes.push(placedShape);

        for (portName => childPort in childCompiled.ports) {
          final worldFrame = AssemblyFrames.compose(occFrame, childPort.frame);
          final worldPose = BlueprintCompiler.frameToPose(worldFrame);
          final qualifiedName = occ.id + "." + portName;
          worldPorts.set(qualifiedName,
            ResolvedPort(qualifiedName, childPort.kind, worldPose, worldFrame, childPort.metadata,
            childPort.resolution));
        }
      }

      for (promoted in finalAssembly.ports) {
        final targetPort = worldPorts.get(promoted.target);
        if (targetPort != null) {
          worldPorts.set(promoted.name,
            ResolvedPort(promoted.name, targetPort.kind, targetPort.pose, targetPort.frame, targetPort.metadata,
            targetPort.resolution));
        }
      }

      final compoundPart = Part(Shape.compound(transformedShapes));
      return Ok(CompiledBlueprintAssembly(finalAssembly, compoundPart, compiledChildren, worldPorts));
    } catch (error:Exception) {
      closeOwned();
      return Err('EvaluatedAssembly "${assembly.name}" compile failed: ${error.message}');
    }
  }
}
