package projectkit.authoring;

import projectkit.authoring.ProjectModel.DocumentKind;
import projectkit.authoring.ProjectModel.ProjectEntry;
import projectkit.authoring.ProjectModel.ProjectFamily;
import projectkit.authoring.ProjectModel.ProjectGenerator;
import projectkit.authoring.ProjectModel.ProjectLink;
import projectkit.authoring.ProjectModel.ProjectUiExtension;
import projectkit.authoring.ProjectModel.ProjectVariant;
import std.document.Block as DocumentBlock;
import std.document.Document;
import std.expression.Context;
import std.expression.Evaluator;
import std.schema.BlockHeader;
import std.schema.Schema;
import std.schema.meta.Block;
import std.schema.meta.Choice;
import std.schema.meta.Doc;
import std.schema.meta.Labels;
import std.schema.meta.Reference;

@:Labels(1)
struct ProjectInputParamSchema {
  @:Labels(1)
  public final header:BlockHeader;
  @:Doc("The hex ID of a param block in the part.")
  public final param:String;
}

@:Labels(0)
struct ProjectFamilySchema {
  @:Labels(0)
  public final header:BlockHeader;
  public final base:Bool = false;
  public final input:Array<ProjectInputParamSchema>;
}

@:Labels(1)
struct ProjectDocumentSchema {
  @:Labels(1)
  public final header:BlockHeader;
  @:Choice("building,assembly,part")
  public final kind:String;
  public final source:String;
  public final family:Array<ProjectFamilySchema>;
}

@:Labels(1)
struct ProjectEntrypointSchema {
  @:Labels(1)
  public final header:BlockHeader;
  public final module:String;
  public final method:String;
  public final cache:Bool = false;
  public final documentInput:Bool = false;
  public final reconcilesSavedRecipe:Bool = false;
}

@:Labels(1)
struct ProjectVariantSchema {
  @:Labels(1)
  public final header:BlockHeader;
  public final label:String;
  @:Doc("The label of an entrypoint block.")
  public final entrypoint:String;
  @:Choice("configuration,study")
  public final kind:String = "configuration";
  public final summary:String;
}

@:Labels(0)
struct ProjectUiExtensionSchema {
  @:Labels(0)
  public final header:BlockHeader;
  public final kind:String;
  public final protocol:String;
  public final manifest:String;
  public final command:String;
}

/** Root typed schema contract for `.project.hxon` manifests (`project.schema.hxon`). */
@:Block("project")
@:Labels(1)
struct ProjectSchemaInput {
  @:Labels(1)
  public final header:BlockHeader;
  public final version:Int;
  @:Reference("document")
  public final root:Null<String>;
  public final manifest:Null<String>;
  @:Doc("The label of an entrypoint block.")
  public final defaultEntrypoint:Null<String>;
  @:Doc("The label of a variant block.")
  public final defaultVariant:Null<String>;
  public final dynamicParts:Null<Array<String>>;
  public final robotMotions:Null<String>;
  public final document:Array<ProjectDocumentSchema>;
  public final entrypoint:Array<ProjectEntrypointSchema>;
  public final variant:Array<ProjectVariantSchema>;
  public final uiExtension:Array<ProjectUiExtensionSchema>;
}

/** Only literal project metadata is accepted. No file reads, evaluation of user code or generator launch. */
class ProjectReader {
  /** A recipe referencing a project document still requires explicit host approval. */
  public static inline final PROJECT_PART = "project:";

  public static function projectPartId(block:DocumentBlock):Null<String> {
    if (block.kind != "recipe" || block.labels.length != 2) return null;
    final id = block.labels[1];
    final cursor = new std.text.TextCursor(id);
    return cursor.skipText(PROJECT_PART) ? id.slice(cursor.index()) : null;
  }

  static final inputName = ProjectModel.pattern("[A-Za-z_][A-Za-z0-9_]*");
  static final paramId = ProjectModel.pattern("[a-fA-F0-9]+");

  static final parsedSchema = switch AuthoringStructSchema.derive(typeInfo<ProjectSchemaInput>(), "project",
    ["method" => "function"]) {
      case Ok(parsed): parsed;
      case Err(error): throw new Exception('Invalid ProjectSchemaInput: $error');
    };

  public static function schema():Schema return parsedSchema;

  public static function parse(path:String, source:String):Result<ProjectModel, String> {
    if (!path.endsWith(".project.hxon")) return Err("Expected .project.hxon: " + path);
    return parseHxon(source).mapErr(e -> path + ": " + e);
  }

  public static function parseHxon(source:String):Result<ProjectModel, String> {
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    return fromDocument(doc);
  }

  public static function fromDocument(doc:Document):Result<ProjectModel, String> {
    if (doc.roots.length != 1 || doc.roots[0].kind != "project") return Err("Expected one project block");
    final project = doc.roots[0];
    final blocks = [project];
    var next = 0;
    while (next < blocks.length) {
      final block = blocks[next++];
      for (child in block.children) blocks.push(child);
      for (label in block.labels) if (label.trim() == "") return Err('Empty label at byte ${block.start}');
      for (field in block.fields) switch field.expression {
        case Text(_), Reference(_), Boolean(_), Decimal(_, ""):
        case Items(values):
          for (item in values) if (!item.match(Text(_))) return Err('Expected literal strings in ${field.name}');
        default: return Err('Expected literal ${field.name} at byte ${field.start}');
      }
    }
    final model = try parsedSchema.validate(doc, new Context(), path);
    if (!(try model.resolve("project.version")).match(Number(1, ""))) return Err("Unsupported project version");
    if (project.field("root") == null && !project.children.exists(child -> child.kind == "document"))
      return generator(project, model);
    if (project.field("root") == null) return Err("Missing root document ID");
    if (project.children.length == 0) return Err("Expected at least one document");
    for (field in project.fields) if (field.name != "version" && field.name != "root")
      return Err('Unexpected ${field.name} in a document project');
    for (child in project.children) if (child.kind != "document")
      return Err('Unexpected ${child.kind} in a document project');
    final rootId = try literal(project, "root");
    final paths = new Map<String, String>();
    final documents:Array<ProjectLink> = [];
    for (block in project.children) {
      final id = block.id;
      if (id == null) return Err('Missing document #ID at byte ${block.start}');
      final source = try literal(block, "source");
      final kind = try literal(block, "kind");
      final linkKind:DocumentKind = switch kind {
        case "building": Building;
        case "assembly": Assembly;
        case "part": Part;
        default: return Err('Document #$id has unknown kind "$kind"');
      };
      _ = try checkSource(source).mapErr(e -> 'Document #$id $e');
      if (source.endsWith(".part.hxon") != (linkKind == Part))
        return Err('Document #$id has an invalid $kind filename: $source');
      if (paths.exists(source)) return Err('Duplicate source "$source" for #${paths.get(source)} and #$id');
      paths.set(source, id);
      final declared = block.children.filter(child -> child.kind == "family");
      if (declared.length > 1) return Err('Document #$id has a duplicate family');
      if (declared.length == 1 && linkKind != Part) return Err('Document #$id: only a part can declare a family');
      final declaredFamily:Null<ProjectFamily> = declared.length == 0 ? null
        : try family(declared[0]).mapErr(e -> 'Document #$id family: $e');
      documents.push({id: id, label: block.labels[0], source: source, kind: linkKind, family: declaredFamily});
    }
    final root = documents.find(link -> link.id == rootId);
    if (root == null) return Err('Unknown root document "$rootId"');
    return Ok(new ProjectModel(project.labels[0], Documents(root, documents)));
  }

  static function family(block:DocumentBlock):Result<ProjectFamily, String> {
    final inputs:Map<String, String> = [], bound:Map<String, String> = [];
    for (input in block.children) {
      final name = input.labels[0];
      if (!inputName.matchesWhole(name) || name == "type" || name == "material") return Err('Invalid input "$name"');
      if (inputs.exists(name)) return Err('Duplicate input "$name"');
      final param = try literal(input, "param");
      if (!paramId.matchesWhole(param)) return Err('Invalid parameter ID "$param" for input "$name"');
      if (bound.exists(param)) return Err('Duplicate binding for #$param');
      inputs.set(name, param);
      bound.set(param, name);
    }
    final base = block.field("base") ?? block.inherited("base");
    return Ok({inputs: inputs, base: base != null && base.expression.match(Boolean(true))});
  }

  internal static function checkSource(source:String):Result<Void, String> {
    if (source.contains("\\") || source.contains(":")
      || source.split("/").exists(p -> p == "" || p == "." || p == ".."))
      return Err('requires a project-relative source: $source');
    if (!source.endsWith(".hxon") || source.endsWith(".project.hxon") || source.endsWith(".schema.hxon"))
      return Err('has an invalid filename: $source');
    return Ok();
  }

  internal static function path(block:DocumentBlock):String {
    return switch block.kind {
      case "project", "uiExtension", "family": block.kind;
      case "document": "document.id_" + (block.id ?? "missing_" + block.start);
      default: block.kind + "." + block.labels[0];
    };
  }

  static function strings(block:DocumentBlock, key:String):Result<Array<String>, String> {
    final result:Array<String> = [];
    if (block.field(key) == null) return Ok(result);
    switch block.field(key)?.expression {
      case Items(values):
        for (item in values) switch item {
          case Text(value) if (value.trim() != ""): result.push(value);
          default: return Err("Invalid string in " + key);
        }
      default: return Err("Expected a list for " + key);
    }
    return Ok(result);
  }

  static function generator(root:DocumentBlock, model:Evaluator):Result<ProjectModel, String> {
    final entries:Array<ProjectEntry> = [];
    final variants:Array<ProjectVariant> = [];
    var extension:Null<ProjectUiExtension> = null;
    for (block in root.children) {
      final prefix = path(block) + ".";
      switch block.kind {
        case "entrypoint":
          final cache = (try model.resolve(prefix + "cache")).match(Boolean(true));
          entries.push({
            id: block.labels[0],
            module: try literal(block, "module"),
            method: try literal(block, "function"),
            cache: cache,
            documentInput: (try model.resolve(prefix + "documentInput")).match(Boolean(true)),
            reconcilesSavedRecipe: (try model.resolve(prefix + "reconcilesSavedRecipe")).match(Boolean(true))
          });
        case "variant":
          final kind = switch try model.resolve(prefix + "kind") {
            case Text(value): value;
            default: return Err("Invalid variant kind");
          };
          variants.push({
            id: block.labels[0],
            label: try literal(block, "label"),
            entrypoint: try literal(block, "entrypoint"),
            kind: kind,
            summary: try literal(block, "summary")
          });
        case "uiExtension":
          extension = {
            kind: try literal(block, "kind"),
            protocol: try literal(block, "protocol"),
            manifest: try literal(block, "manifest"),
            command: try literal(block, "command")
          };
        default: return Err("Unexpected " + block.kind);
      }
    }
    return ProjectModel.generator(root.labels[0], {
      manifest: try literal(root, "manifest"), defaultEntrypoint: try literal(root, "defaultEntrypoint"),
      defaultVariant: root.field("defaultVariant") == null ? null : try literal(root, "defaultVariant"),
      entrypoints: entries, variants: variants, dynamicParts: try strings(root, "dynamicParts"),
      robotMotions: root.field("robotMotions") == null ? null : try literal(root, "robotMotions"),
      uiExtension: extension
    });
  }

  public static function parseGenerator(source:String):Result<ProjectGenerator, String> {
    final project = try parseHxon(source);
    return switch project.content {
      case Generator(build): Ok(build);
      case Documents(_, _): Err("Expected a generator project, found a document project");
    };
  }

  static function literal(block:DocumentBlock, key:String):Result<String, String> {
    return switch block.field(key)?.expression {
      case Text(value) if (value.trim() != ""): Ok(value);
      case Reference(id): Ok(id);
      default: Err('Expected non-empty "$key" at byte ${block.start}');
    };
  }
}
