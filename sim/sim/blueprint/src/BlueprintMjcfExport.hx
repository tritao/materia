package materia.sim.blueprint;

import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.component.Blueprint.BlueprintPose;
import materia.component.ComponentRegistry;
import materia.component.MassBudget.BodyMassProps;
import materia.cad.blueprint.commands.BlueprintAssemblyExport;
import materia.cad.blueprint.commands.BlueprintAssemblyExport.BlueprintMjcfExportCapability;
import materia.cad.blueprint.commands.BlueprintAssemblyExport.BlueprintMjcfExportSummary;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.sim.assembly.AssemblyArticulationCompiler;
import materia.sim.assembly.AssemblyMjcf;
import materia.sim.assembly.AssemblySimModel;
import materia.sim.assembly.AssemblySimModel.AssemblyProxyBox;
import std.fs.Files;
import std.units.Length;

/** OCCT-measured collision bounds, solid mass properties and resolved port frames for Layer 3 articulation compilation. */
typedef BlueprintSimInputs = {
  final compiledBoundsByOccId:Map<String, AssemblyProxyBox>;
  final resolvedPortPoses:Map<String, BlueprintPose>;
  final portsByBodyId:Map<String, Map<String, BlueprintPose>>;
  final exactSolids:Map<String, BodyMassProps>;
}

/**
 * SimKit-backed articulation compilation and MuJoCo MJCF export for evaluated ADR-006
 * blueprint assemblies. Lives in `materia-sim-blueprint` so `cad/blueprint/commands`
 * stays completely free of `simkit` dependencies.
 */
class BlueprintMjcfExport {
  public static inline final DEFAULT_DENSITY_KG_M3:Float = 2700.0;
  public static inline final MIN_PROXY_THICKNESS_MM:Float = 1.0;

  @:borrowed static function lookupCompiled(compiledOf:(String) -> Null<CompiledBlueprint>,
      id:String):Null<CompiledBlueprint> return compiledOf(id);

  /** Measure OCCT collision proxy boxes (hash-deduplicated) and resolved port frames for articulation. */
  public static function collectOcctSimInputs(assembly:EvaluatedAssembly,
      compiledOf:(String) -> Null<CompiledBlueprint>):BlueprintSimInputs {
    final proxyBoxByHash = Map<String, AssemblyProxyBox>();
    final compiledBoundsByOccId = Map<String, AssemblyProxyBox>();
    final resolvedPortPoses = Map<String, BlueprintPose>();
    final portsByBodyId = Map<String, Map<String, BlueprintPose>>();

    for (occ in assembly.resolved) {
      final compiled = lookupCompiled(compiledOf, occ.id);
      if (compiled == null) continue;
      var proxyBox = proxyBoxByHash.get(compiled.blueprintHash);
      if (proxyBox == null) {
        final bounds = compiled.part.shape.bounds();
        final low = bounds.get_min();
        final high = bounds.get_max();
        final cx = (low.get_x() + high.get_x()) * 0.5;
        final cy = (low.get_y() + high.get_y()) * 0.5;
        final cz = (low.get_z() + high.get_z()) * 0.5;
        final dx = Math.max(MIN_PROXY_THICKNESS_MM, high.get_x() - low.get_x());
        final dy = Math.max(MIN_PROXY_THICKNESS_MM, high.get_y() - low.get_y());
        final dz = Math.max(MIN_PROXY_THICKNESS_MM, high.get_z() - low.get_z());
        proxyBox = AssemblyProxyBox(Length.mm(cx).toM(), Length.mm(cy).toM(), Length.mm(cz).toM(),
          Length.mm(dx * 0.5).toM(), Length.mm(dy * 0.5).toM(), Length.mm(dz * 0.5).toM());
        proxyBoxByHash.set(compiled.blueprintHash, proxyBox);
      }
      compiledBoundsByOccId.set(occ.id, proxyBox);

      final bodyPorts = Map<String, BlueprintPose>();
      for (portName => resolvedPort in compiled.ports) {
        resolvedPortPoses.set('${occ.id}.$portName', resolvedPort.pose);
        bodyPorts.set(portName, resolvedPort.pose);
      }
      portsByBodyId.set(occ.id, bodyPorts);
    }

    return {
      compiledBoundsByOccId: compiledBoundsByOccId,
      resolvedPortPoses: resolvedPortPoses,
      portsByBodyId: portsByBodyId,
      exactSolids: BlueprintSolidMass().collect(assembly, compiledOf)
    };
  }

  /** Compile rigid-body rest poses, exact masses, OCCT-measured proxy bounds, and kinematic joints via Layer 3 `materia-sim-assembly`. */
  public static function compileArticulation(assembly:EvaluatedAssembly, registry:ComponentRegistry,
      compiledBoundsByOccId:Map<String, AssemblyProxyBox>,
      resolvedPortPoses:Map<String, BlueprintPose>,
      exactSolids:Map<String, BodyMassProps>):Result<AssemblySimModel, String> {
    return AssemblyArticulationCompiler.compile(assembly, registry, {
      expandSubAssemblies: false,
      defaultDensityKgM3: DEFAULT_DENSITY_KG_M3,
      minMassKg: 1e-3,
      maxMassKg: 1e6,
      resolvedPortPoses: resolvedPortPoses
    }, compiledBoundsByOccId, exactSolids);
  }

  /** Export a MuJoCo MJCF `.xml` simulation model (reusing `precompiledSimModel` when supplied). */
  public static function exportMjcf(assembly:EvaluatedAssembly, registry:ComponentRegistry,
      compiledOf:(String) -> Null<CompiledBlueprint>, slug:String, outputPath:String,
      ?precompiledSimModel:AssemblySimModel):Result<BlueprintMjcfExportSummary, String> {
    _ = try BlueprintAssemblyExport.ensureParentDirectory(outputPath);

    final resolved = if (precompiledSimModel != null) {
      {simModel: precompiledSimModel, portsByBodyId: BlueprintAssemblyExport.collectBodyPorts(assembly, compiledOf)};
    } else {
      final prepared = collectOcctSimInputs(assembly, compiledOf);
      final compiledSim = try compileArticulation(assembly, registry, prepared.compiledBoundsByOccId,
        prepared.resolvedPortPoses, prepared.exactSolids);
      {simModel: compiledSim, portsByBodyId: prepared.portsByBodyId};
    };
    final simModel = resolved.simModel;
    final xml = try AssemblyMjcf.emit(simModel, {
      modelName: slug,
      portsByBodyId: resolved.portsByBodyId
    });
    _ = try AssemblyMjcf.validate(simModel, xml);

    if (Files.writeAtomicText(outputPath, xml) is Err(error)) {
      return Err('Could not write MuJoCo MJCF "$outputPath": ${error.describe()}');
    }
    return Ok({
      byteSize: xml.byteLength(),
      bodyCount: simModel.bodies.length,
      jointCount: simModel.joints.length
    });
  }
}

/** Extension capability wiring `BlueprintMjcfExport` into `ExtensionCatalog` for headless CLI/MCP export. */
class SimkitMjcfExportCapability implements BlueprintMjcfExportCapability {
  public function new() {}

  public function exportMjcf(assembly:EvaluatedAssembly, registry:ComponentRegistry,
      compiledOf:(String) -> Null<CompiledBlueprint>, slug:String,
      outputPath:String):Result<BlueprintMjcfExportSummary, String> {
    return BlueprintMjcfExport.exportMjcf(assembly, registry, compiledOf, slug, outputPath);
  }
}
