package materia.machine.assembly;

import materia.cad.authoring.CadPartFormatProvider;
import materia.component.ComponentRegistry;
import materia.machine.assembly.BomDocument.BomAssemblyNode;
import materia.machine.assembly.BomDocument.BomUseKind;
import materia.machine.blueprints.MachineKitBlueprints;
import materia.machine.catalog.RepositoryRoot;
import materia.machine.component.BomItem;
import materia.machine.component.BomReleases;
import materia.machine.component.Procurement;
import materia.project.authoring.BlueprintBomDocument;
import materia.project.authoring.ComponentAssembly;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentProjectDiscovery;
import std.fs.Files;
import std.fs.Path;

/** Exports a schema-v1 `BomDocument` directly from a `.assembly.hxon` blueprint file. */
class BlueprintBom {
  /** Evaluates `assemblyPath` (relative to the repository root or direct) and builds its BOM document. */
  public static function fromAssemblyFile(machineId:String, assemblyPath:String, sourceCommit:String,
      generatedAt:String, ?releases:BomReleases):BomDocument {
    final resolved = resolvePath(assemblyPath);
    final source = switch Files.readText(resolved) {
      case Ok(text): text;
      case Err(error): throw 'Failed to read blueprint assembly "$resolved": $error';
    };
    final registry = ComponentRegistry(CadPartFormatProvider());
    if (MachineKitBlueprints.registerAll(registry) is Err(error)) {
      throw 'Failed to register MachineKit blueprints: $error';
    }
    final parent = Path.of(resolved).parent();
    if (parent != null) {
      final rootDir = parent.toString();
      if (ComponentProjectDiscovery.registerProjectContext(registry, rootDir, source, resolved) is Err(error)) {
        throw 'Failed to register project context for "$resolved": $error';
      }
    }
    final evaluated = switch ComponentAssembly.open(source, registry) {
      case Ok(result): result;
      case Err(error): throw 'Failed to evaluate blueprint assembly "$resolved": $error';
    };
    return fromEvaluated(machineId, evaluated, sourceCommit, generatedAt, releases);
  }

  /** Converts an already-evaluated blueprint assembly into a schema-v1 `BomDocument`. */
  public static function fromEvaluated(machineId:String, evaluated:EvaluatedAssembly, sourceCommit:String,
      generatedAt:String, ?releases:BomReleases):BomDocument {
    final entries = switch BlueprintBomDocument.extractEntries(machineId, evaluated) {
      case Ok(list): list;
      case Err(reason): throw reason;
    };
    final root = BomAssemblyNode("");
    for (entry in entries) {
      final kind = entry.kind == "member" ? BomUseKind.Member : BomUseKind.Inventory;
      final item:BomItem = {
        partNumber: entry.partNumber,
        description: entry.description,
        quantity: 1,
        material: null,
        typeId: entry.typeId,
        fingerprint: entry.fingerprint,
        procurement: Procurement.Buy(entry.manufacturer, null, null),
        maturity: "Stated",
        measure: {value: entry.quantity, unit: entry.unit}
      };
      root.lines.push(BomDocument.occurrence(item, kind, entry.usePath, 1, null));
    }
    return BomDocument(machineId, sourceCommit, generatedAt, root, releases);
  }

  static function resolvePath(assemblyPath:String):String {
    if (Files.metadata(assemblyPath).isOk()) return assemblyPath;
    if (!Path.of(assemblyPath).isAbsolute()) {
      final candidate = RepositoryRoot.path(assemblyPath);
      if (Files.metadata(candidate).isOk()) return candidate;
    }
    return assemblyPath;
  }
}
