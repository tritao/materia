package materia.project.authoring;

import materia.component.Blueprint.BlueprintPort;
import materia.project.authoring.PartPorts.PartPortInput;
import std.document.Document;
import std.expression.Units;
import std.schema.BlockHeader;
import std.schema.Hxon;
import std.schema.HxonPath;
import std.schema.Schema;

private struct PartInterfaceParamInput {
  public final header:BlockHeader;
  public final export:Bool;
}

private struct PartInterfaceInput {
  public final header:BlockHeader;
  public final param:Array<PartInterfaceParamInput>;
  public final port:Array<PartPortInput>;
}

typedef PartInterfaceParam = {
  final id:Null<String>;
  final name:String;
  final label:String;
  final blockKey:String;
}

typedef PartInterface = {
  final exportedParams:Array<PartInterfaceParam>;
  final exportedParamIds:Array<String>;
  final hasBasePort:Bool;
  final ports:Array<BlueprintPort>;
}

/** Reads the parameters and ports a `.part.hxon` document publishes, without reading its geometry. */
class PartInterfaceReader {
  /** The schema of `.part.hxon` documents. */
  public static final schema = switch Schema.parse(Embed.text("../../../../cad/schemas/parametric.schema.hxon")) {
    case Ok(s): s;
    case Err(e): throw Exception('Invalid parametric.schema.hxon: $e');
  };

  /**
   * Read the self-describing component interface of a `.part.hxon` source string without a CAD kernel.
   *
   * Returns exported parameter descriptors/IDs, whether a `"base"` datum port exists, and all declared ports.
   */
  public static function read(source:String):Result<PartInterface, String> {
    final ctx = Units.metricMm();
    final baseDoc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (baseDoc.roots.length != 1 || baseDoc.roots[0].kind != "part")
      return Err("Expected one part root block");
    final baseBinding = try Hxon.bindDocument<PartInterfaceInput>(baseDoc, schema, ctx, HxonPath.blockPath);
    final basePart = baseBinding.value;

    final exportedParams:Array<PartInterfaceParam> = [];
    final exportedParamIds:Array<String> = [];
    final seenNames = Map<String, Bool>();

    for (p in basePart.param) {
      if (!p.export) continue;
      final label = PartPorts.headerLabel(p.header);
      final name = HxonPath.slug(label);
      if (seenNames.exists(name)) return Err('Part exports duplicate parameter "$name"');
      seenNames.set(name, true);
      final blockKey = p.header.id ?? ("param." + name);
      exportedParams.push({
        id: p.header.id,
        name: name,
        label: label,
        blockKey: blockKey
      });
      exportedParamIds.push(blockKey);
    }

    final ports = try PartPorts.extract(basePart.port);
    final hasBasePort = ports.exists(port -> port.name == "base" && port.anchor.match(DatumFrame(_)));
    return Ok({
      exportedParams: exportedParams,
      exportedParamIds: exportedParamIds,
      hasBasePort: hasBasePort,
      ports: ports
    });
  }
}
