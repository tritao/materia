package machinekit.authoring;

import machinekit.document.MachineKitDocuments;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinitionCodec;
import std.bytes.Bytes;
import std.document.Block;
import std.expression.Value;
import std.json.Json;

/** A field as authored: formulas and references keep their source text. */
typedef CopiedField = {
  var name:String;
  var expression:String;
}

/** One recipe source block. A field that is absent here was inherited or defaulted, not overridden. */
typedef CopiedBlock = {
  var id:String;
  var kind:String;
  var labels:Array<String>;
  var fields:Array<CopiedField>;
}

/** Where an authored ID or reference leads in the copy. */
typedef CopiedReference = {
  /** Source block ID. */
  var source:String;
  /** Referencing field, or "" for the block's own identity. */
  var field:String;
  var target:CopiedTarget;
}

enum CopiedTarget {
  Occurrence(id:String);
  Component(id:String);
  Joint(id:String);
  /** A recipe alias, type block or suppressed part, which has no ProjectKit counterpart. */
  Binding(id:String);
  ProjectDocument(id:String);
}

typedef CopyCheck = {
  var name:String;
  var ok:Bool;
  /** Empty when the check passed. */
  var detail:String;
}

/**
 * Prototype of a recipe assembly expressed as ProjectKit structure plus domain bindings. It is an opt-in,
 * in-memory copy: nothing is written, the recipe source stays the only editable owner, and there is no file
 * format or version for the copy.
 *
 * `definition` and `state` are the evaluated structure. Face and concentric mates have no structural
 * equivalent and stay in the bindings, so the structure alone is not the assembly. Comments and layout stay
 * only in the original.
 */
class RecipeStructureCopy {
  public final definition:AssemblyDefinition;
  public final state:AssemblyStateRecord;
  public final header:CopiedBlock;
  public final blocks:Array<CopiedBlock>;
  public final references:Array<CopiedReference>;
  /** Equivalence report: the recipe rebuilt from `header` and `blocks`, compared with the original. */
  public final report:Array<CopyCheck> = [];

  static final referenceFields = ["type", "member", "parent", "child", "document", "seed"];

  function new(definition:AssemblyDefinition, state:AssemblyStateRecord, header:CopiedBlock, blocks:Array<CopiedBlock>,
      references:Array<CopiedReference>) {
    this.definition = definition;
    this.state = state;
    this.header = header;
    this.blocks = blocks;
    this.references = references;
  }

  public function equivalent():Bool return report.length > 0 && !report.exists(check -> !check.ok);

  /** Copy an accepted recipe assembly. `source` is only read. */
  public static function of(source:RecipeDocument):Result<RecipeStructureCopy, String> {
    if (source.document.roots[0].kind != "assembly") return Err("Only assembly recipes have a structural copy");
    final built = try source.projectAssembly();
    defer built.cad.close();
    final view = built.assembly;
    if (view == null) return Err("The recipe has no assembly view");
    final bytes = Bytes.ofString(source.document.source);
    final header = copyBlock(bytes, source.document.roots[0]);
    final blocks = [for (block in source.document.roots[0].children) copyBlock(bytes, block)];
    final definition = view.definition();
    final copy = new RecipeStructureCopy(definition, view.state(), header, blocks, map(source, definition, blocks));
    copy.verify(source, purchases(built.cad));
    return Ok(copy);
  }

  /** The recipe HXON that the bindings describe. Loading it needs the original recipe contract. */
  public function recipeSource():String {
    function fields(block:CopiedBlock):String return [for (field in block.fields)
      '${field.name} = ${field.expression}'].join(" ");
    function head(block:CopiedBlock):String {
      final labels = [for (label in block.labels) " " + Json.print(Text(label))].join("");
      return block.kind + labels + (block.id == "" ? "" : " #" + block.id);
    }
    final lines = [head(header) + " {"];
    for (field in header.fields) lines.push('  ${field.name} = ${field.expression}');
    for (block in blocks) lines.push('  ${head(block)} { ${fields(block)} }');
    lines.push("}");
    return lines.join("\n") + "\n";
  }

  static function copyBlock(bytes:Bytes, block:Block):CopiedBlock {
    return {
      id: block.id ?? "",
      kind: block.kind,
      labels: block.labels.copy(),
      fields: [for (field in block.fields) {
        name: field.name,
        expression: bytes.getString(field.start, field.end - field.start)
      }]
    };
  }

  static function literal(block:CopiedBlock, name:String):Null<String> {
    final field = block.fields.find(candidate -> candidate.name == name);
    if (field == null) return null;
    final parsed = Json.parse(field.expression);
    return switch parsed {
      case Ok(Text(value)): value;
      default: null;
    };
  }

  static function map(source:RecipeDocument, definition:AssemblyDefinition,
      blocks:Array<CopiedBlock>):Array<CopiedReference> {
    final occurrences = [for (entry in definition.occurrences) entry.id => entry.definition];
    final joints = [for (joint in definition.joints) joint.id => true];
    final result:Array<CopiedReference> = [];
    for (block in blocks) {
      final component = occurrences.get(block.id);
      if (component != null) {
        result.push({source: block.id, field: "", target: Occurrence(block.id)});
        result.push({source: block.id, field: "definition", target: Component(component)});
      } else if (joints.exists(block.id)) result.push({source: block.id, field: "", target: Joint(block.id)});
      else result.push({source: block.id, field: "", target: Binding(block.id)});
      for (name in referenceFields) {
        final value = literal(block, name);
        if (value == null) continue;
        final target = switch name {
          case "type": Binding(value);
          case "document": ProjectDocument(value);
          // Only the placement of a suppressed part can still name it.
          default: LinkedPartSuppression.suppressed(source, value) ? Binding(value) : Occurrence(value);
        };
        result.push({source: block.id, field: name, target: target});
      }
    }
    return result;
  }

  static function purchases(cad:cadkit.parametric.Document):String return [for (line in MachineKitDocuments.bom(cad)
    .lines()) line.partNumber + " x" + line.quantity].join(", ");

  function check(name:String, ok:Bool, detail:String):Void report.push({name: name, ok: ok, detail: ok ? "" : detail});

  function verify(source:RecipeDocument, bom:String):Void {
    final dangling:Array<String> = [];
    for (reference in references) {
      final found = switch reference.target {
        case Occurrence(id): definition.occurrences.exists(entry -> entry.id == id);
        case Component(id): definition.definitions.exists(entry -> entry.id == id);
        case Joint(id): definition.joints.exists(joint -> joint.id == id);
        case Binding(id): blocks.exists(block -> block.id == id);
        case ProjectDocument(id): source.referencesPart(id);
      };
      if (!found) dangling.push('#${reference.source} ${reference.field}');
    }
    check("references", dangling.length == 0, "Unresolved: " + dangling.join(", "));

    final rebuilt = switch RecipeDocument.load(source.binding, recipeSource()) {
      case Ok(value): value;
      case Err(reason):
        check("reload", false, reason);
        return;
    };
    final rebuiltRoot = rebuilt.document.roots[0];
    final bytes = Bytes.ofString(rebuilt.document.source);
    final rebuiltBlocks = [for (block in rebuiltRoot.children) copyBlock(bytes, block)];
    check("source blocks",
      signature(copyBlock(bytes, rebuiltRoot)) == signature(header)
      && rebuiltBlocks.map(signature).join("\n") == blocks.map(signature).join("\n"),
      "Aliases, overrides, IDs or references differ");

    final differing:Array<String> = [];
    for (block in source.document.roots[0].children) {
      if (source.binding.family(block.kind) == null) continue;
      final id = block.id ?? "";
      if (parameters(source, id) != parameters(rebuilt, id)) differing.push("#" + id);
    }
    check("parameters", differing.length == 0, "Inherited or overridden values differ: " + differing.join(", "));

    final built = switch rebuilt.projectAssembly() {
      case Ok(value): value;
      case Err(reason):
        check("projection", false, reason);
        return;
    };
    defer built.cad.close();
    final view = built.assembly;
    if (view == null) {
      check("projection", false, "No assembly view");
      return;
    }
    final other = view.definition();
    check("definition", AssemblyDefinitionCodec.encode(other) == AssemblyDefinitionCodec.encode(definition),
      "Structural definitions differ");
    check("state", AssemblyDefinitionCodec.encodeState(other, view.state())
      == AssemblyDefinitionCodec.encodeState(definition, state), "Evaluated poses differ");
    check("purchases", purchases(built.cad) == bom, "Purchase quantities differ");
  }

  static function signature(block:CopiedBlock):String return block.kind + " " + block.labels.join("|") + " #"
    + block.id + " " + [for (field in block.fields) field.name + "=" + field.expression].join(";");

  static function parameters(source:RecipeDocument, id:String):String {
    final entry = switch source.family(id) {
      case Ok(value): value;
      case Err(reason): return reason;
    };
    return [for (parameter in entry.contract.parameters) switch source.inspect(id, parameter.key) {
      case Ok(found): parameter.key + "=" + describe(found.value) + (found.formula ? " formula" : "");
      case Err(reason): reason;
    }].join(";");
  }

  static function describe(value:Value):String return switch value {
    case Nil: "null";
    case Boolean(flag): 'b:$flag';
    case Number(number, dimension): 'n:$number:$dimension';
    case Text(text): "t:" + text;
    default: "other";
  };
}
