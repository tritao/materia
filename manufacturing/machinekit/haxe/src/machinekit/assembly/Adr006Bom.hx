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
import projectkit.authoring.PurePartComponent;
import std.fs.Files;
import std.fs.Path;

/** Exports a schema-v1 `BomDocument` directly from an ADR-006 `.assembly.hxon` file. */
class Adr006Bom {
  /** Evaluates `assemblyPath` (relative to the repository root or direct) and builds its BOM document. */
  public static function fromAssemblyFile(machineId:String, assemblyPath:String, sourceCommit:String,
      generatedAt:String, ?releases:BomReleases):BomDocument {
    final resolved = resolvePath(assemblyPath);
    final source = switch Files.readText(resolved) {
      case Ok(text): text;
      case Err(error): throw 'Failed to read ADR-006 assembly "$resolved": $error';
    };
    final registry = new ComponentRegistry();
    if (MachineKitBlueprints.registerAll(registry) is Err(error)) {
      throw 'Failed to register MachineKit blueprints: $error';
    }
    registerLocalParts(registry, resolved);
    final evaluated = switch ComponentAssembly.open(source, registry) {
      case Ok(result): result;
      case Err(error): throw 'Failed to evaluate ADR-006 assembly "$resolved": $error';
    };
    return fromEvaluated(machineId, evaluated, sourceCommit, generatedAt, releases);
  }

  /** Converts an already-evaluated ADR-006 assembly into a schema-v1 `BomDocument`. */
  public static function fromEvaluated(machineId:String, evaluated:EvaluatedAssembly, sourceCommit:String,
      generatedAt:String, ?releases:BomReleases):BomDocument {
    if (evaluated.hasErrors()) {
      final errors = [for (d in evaluated.diagnostics) if (d.severity == Error) d.describe()];
      throw 'ADR-006 assembly "$machineId" has evaluation errors: ' + errors.join("; ");
    }
    if (evaluated.unresolved.length > 0) {
      final missing = [for (u in evaluated.unresolved) '${u.id}(${u.componentId ?? u.alias})'];
      throw 'ADR-006 assembly "$machineId" has unresolved occurrences: ' + missing.join(", ");
    }
    final root = new BomAssemblyNode("");
    for (line in evaluated.billOfMaterials()) {
      final firstOcc = line.sources.length > 0 ? evaluated.occurrence(line.sources[0]) : null;
      final kind = firstOcc != null ? BomUseKind.Member : BomUseKind.Inventory;
      final usePath = firstOcc != null
        ? line.sources.join(",")
        : "@inventory/" + (line.sources.length > 0 ? line.sources[0] : line.partNumber);
      final typeId = firstOcc != null ? firstOcc.descriptor.id : null;
      final fingerprint = firstOcc != null && line.sources.length == 1
        ? firstOcc.hash
        : BomRevision.fingerprint([
          "adr006",
          line.partNumber,
          line.description,
          line.unit,
          line.category,
          line.manufacturer ?? ""
        ].join("|"), 1);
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

  static function registerLocalParts(registry:ComponentRegistry, assemblyPath:String):Void {
    final parent = Path.of(assemblyPath).parent();
    if (parent == null) return;
    final partsDir = parent.join("parts").toString();
    final names = switch Files.list(partsDir) {
      case Ok(entries): [for (entry in entries) if (entry.name.endsWith(".part.hxon")) entry.name];
      case Err(_): [];
    };
    std.Comparison.sort(names);
    for (name in names) {
      final stem = name.removeSuffix(".part.hxon");
      final partPath = Path.of(partsDir).join(name).toString();
      final source = switch Files.readText(partPath) {
        case Ok(text): text;
        case Err(error): throw 'Failed to read local part "$partPath": $error';
      };
      final descriptor = switch PurePartComponent.describe("parts/" + stem, source, "1.0.0") {
        case Ok(desc): desc;
        case Err(error): throw 'Failed to describe local part "$partPath": $error';
      };
      if (registry.register(descriptor) is Err(error)) {
        throw 'Failed to register local part "$partPath": $error';
      }
    }
  }

  static function bomUnit(unit:String):String {
    return switch unit.trim().toLowerCase() {
      case "m", "meter", "metre", "meters", "metres": "m";
      case "m2", "sqm": "m2";
      case "kg": "kg";
      case "l", "liter", "litre": "l";
      case "piece", "ea", "kit", "set", "": "piece";
      case other: throw 'Unsupported ADR-006 BOM unit "$other"';
    };
  }
}
