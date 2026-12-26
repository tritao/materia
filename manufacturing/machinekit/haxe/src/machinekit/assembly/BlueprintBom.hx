package machinekit.assembly;

import componentkit.ComponentRegistry;
import machinekit.assembly.BomDocument.BomAssemblyNode;
import machinekit.assembly.BomDocument.BomUseKind;
import machinekit.blueprints.MachineKitBlueprints;
import machinekit.catalog.RepositoryRoot;
import machinekit.component.BomItem;
import machinekit.component.BomReleases;
import machinekit.component.BomRevision;
import machinekit.component.Procurement;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import projectkit.authoring.ComponentProjectDiscovery;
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
    final registry = new ComponentRegistry();
    if (MachineKitBlueprints.registerAll(registry) is Err(error)) {
      throw 'Failed to register MachineKit blueprints: $error';
    }
    final parent = Path.of(resolved).parent();
    if (parent != null) {
      final rootDir = parent.toString();
      if (ComponentProjectDiscovery.registerProjectTree(registry, rootDir, resolved) is Err(error)) {
        throw 'Failed to register local parts for "$resolved": $error';
      }
      if (ComponentProjectDiscovery.registerReferencedSiblings(registry, rootDir, source) is Err(error)) {
        throw 'Failed to register sibling projects for "$resolved": $error';
      }
      // Re-run local sub-assemblies in case one depended on a sibling machine (e.g. machines.robot-arm).
      if (ComponentProjectDiscovery.registerProjectTree(registry, rootDir, resolved) is Err(error)) {
        throw 'Failed to resolve local sub-assemblies for "$resolved": $error';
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
    if (evaluated.hasErrors()) {
      final errors = [for (d in evaluated.diagnostics) if (d.severity == Error) d.describe()];
      throw 'Blueprint assembly "$machineId" has evaluation errors: ' + errors.join("; ");
    }
    if (evaluated.unresolved.length > 0) {
      final missing = [for (u in evaluated.unresolved) '${u.id}(${u.componentId ?? u.alias})'];
      throw 'Blueprint assembly "$machineId" has unresolved occurrences: ' + missing.join(", ");
    }
    final root = new BomAssemblyNode("");
    for (line in evaluated.billOfMaterials()) {
      final firstOcc = line.sources.length > 0 ? evaluated.occurrence(line.sources[0]) : null;
      final kind = firstOcc != null ? BomUseKind.Member : BomUseKind.Inventory;
      final usePath = firstOcc != null
        ? line.sources.join(",")
        : "@inventory/" + (line.sources.length > 0 ? line.sources[0] : line.partNumber);
      final typeId = firstOcc != null ? firstOcc.descriptor.id : null;
      final fallbackFingerprint = BomRevision.fingerprint([
        "blueprint",
        line.partNumber,
        line.description,
        line.unit,
        line.category,
        line.manufacturer ?? ""
      ].join("|"), 1);
      final fingerprint = (firstOcc != null && line.sources.length == 1 && firstOcc.hash != null)
        ? firstOcc.hash
        : fallbackFingerprint;
      final item:BomItem = {
        partNumber: line.partNumber,
        description: line.description,
        quantity: 1,
        material: null,
        typeId: typeId,
        fingerprint: fingerprint,
        procurement: Procurement.Buy(line.manufacturer, null, null),
        maturity: "Stated",
        measure: {value: line.quantity, unit: bomUnit(line.unit)}
      };
      root.lines.push(BomDocument.occurrence(item, kind, usePath, 1, null));
    }
    return new BomDocument(machineId, sourceCommit, generatedAt, root, releases);
  }

  static function resolvePath(assemblyPath:String):String {
    if (Files.metadata(assemblyPath).isOk()) return assemblyPath;
    if (!Path.of(assemblyPath).isAbsolute()) {
      final candidate = RepositoryRoot.path(assemblyPath);
      if (Files.metadata(candidate).isOk()) return candidate;
    }
    return assemblyPath;
  }

  static function bomUnit(unit:String):String {
    return switch unit.trim().toLowerCase() {
      case "m", "meter", "metre", "meters", "metres": "m";
      case "m2", "sqm": "m2";
      case "kg": "kg";
      case "l", "liter", "litre": "l";
      case "piece", "ea", "kit", "set", "pair", "box", "pack", "spool", "roll", "sheet", "jug", "pail", "cyl",
        "cylinder", "tube", "bottle", "bag", "":
        "piece";
      case other: throw 'Unsupported blueprint BOM unit "$other"';
    };
  }
}
