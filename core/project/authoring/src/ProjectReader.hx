package materia.project.authoring;

import materia.project.authoring.ProjectModel.DocumentKind;
import materia.project.authoring.ProjectModel.ProjectEntry;
import materia.project.authoring.ProjectModel.ProjectFamily;
import materia.project.authoring.ProjectModel.ProjectGenerator;
import materia.project.authoring.ProjectModel.ProjectLink;
import materia.project.authoring.ProjectModel.ProjectUiExtension;
import materia.project.authoring.ProjectModel.ProjectVariant;
import std.document.Block as DocumentBlock;
import std.document.Document;
import std.expression.Context;
import std.schema.BlockHeader;
import std.schema.Hxon;
import std.schema.Schema;
import std.schema.meta.Block;
import std.schema.meta.Choice;
import std.schema.meta.Doc;
import std.schema.meta.Labels;
import std.schema.meta.Reference;

@:Labels(1)
struct ProjectInputParamSchema {
  public final header:BlockHeader;
  @:Doc("The hex ID of a param block in the part.")
  public final param:String;
}

@:Labels(0)
struct ProjectFamilySchema {
  public final header:BlockHeader;
  public final base:Bool = false;
  public final input:Array<ProjectInputParamSchema>;
}

@:Labels(1)
struct ProjectDocumentSchema {
  public final header:BlockHeader;
  public final kind:String;
  public final source:String;
  public final family:Array<ProjectFamilySchema>;
}

@:Labels(1)
struct ProjectEntrypointSchema {
  public final header:BlockHeader;
  public final module:String;
  @:rename("function")
  public final method:String;
  public final cache:Bool = false;
  public final documentInput:Bool = false;
  public final reconcilesSavedRecipe:Bool = false;
}

@:Labels(1)
struct ProjectVariantSchema {
  public final header:BlockHeader;
  public final label:String;
  @:Doc("The label of an entrypoint block.")
  public final entrypoint:Null<String>;
  @:Reference("document")
  public final root:Null<String>;
  @:Reference("document")
  public final documents:Null<Array<String>>;
  @:Choice("configuration,study")
  public final kind:String = "configuration";
  public final summary:String;
}

@:Labels(0)
struct ProjectUiExtensionSchema {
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
    final cursor = std.text.TextCursor(id);
    return cursor.skipText(PROJECT_PART) ? id.slice(cursor.index()) : null;
  }

  @:processWide("compiled regexes, which threads may share: their lazily built automata guard their own state")
  static final patterns = InputPatterns();

  static final parsedSchema = switch Schema.fromType<ProjectSchemaInput>("project") {
    case Ok(parsed): parsed;
    case Err(error): throw Exception('Invalid ProjectSchemaInput: $error');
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
      for (label in block.labels) {
        if (label.trim() == "") return Err('Empty label at byte ${block.start}');
      }
      for (field in block.fields) {
        switch field.expression {
          case Text(_), Reference(_), Boolean(_), Decimal(_, ""):
          case Items(values):
            for (item in values) {
              if (!item.match(Text(_)) && !item.match(Reference(_)))
                return Err('Expected literal strings or references in ${field.name}');
            }
          default: return Err('Expected literal ${field.name} at byte ${field.start}');
        }
      }
    }
    final bound = try Hxon.bindDocument<ProjectSchemaInput>(doc, parsedSchema, Context(), path);
    final input = bound.value;
    if (input.version != 1) return Err("Unsupported project version");
    if (input.root == null && input.document.length == 0) return generator(input);
    if (input.root == null) return Err("Missing root document ID");
    if (input.document.length == 0) return Err("Expected at least one document");
    if (input.manifest != null) return Err("Unexpected manifest in a document project");
    if (input.defaultEntrypoint != null) return Err("Unexpected defaultEntrypoint in a document project");
    if (input.dynamicParts != null) return Err("Unexpected dynamicParts in a document project");
    if (input.robotMotions != null) return Err("Unexpected robotMotions in a document project");
    if (input.entrypoint.length > 0) return Err("Unexpected entrypoint in a document project");
    if (input.uiExtension.length > 0) return Err("Unexpected uiExtension in a document project");
    final rootId = try nonEmpty(input.root, "root");
    final paths = Map<String, String>();
    final docsById = Map<String, ProjectLink>();
    final documents:Array<ProjectLink> = [];
    for (entry in input.document) {
      final id = entry.header.id;
      if (id == null) return Err('Missing document #ID for "${entry.header.labels[0]}"');
      final source = try nonEmpty(entry.source, 'Document #$id source');
      final rawKind = try nonEmpty(entry.kind, 'Document #$id kind');
      final kindName = rawKind.trim();
      if (!ProjectModel.isValidKind(kindName)) return Err('Document #$id has invalid kind "$rawKind"');
      final linkKind:Null<DocumentKind> = switch kindName {
        case "building": Building;
        case "assembly": Assembly;
        case "part": Part;
        default: null;
      };
      _ = try checkSource(source).mapErr(e -> 'Document #$id $e');
      if (source.endsWith(".part.hxon") != (linkKind == Part))
        return Err('Document #$id has an invalid $kindName filename: $source');
      final existingId = paths.get(source);
      if (existingId != null) return Err('Duplicate source "$source" for #$existingId and #$id');
      paths.set(source, id);
      if (entry.family.length > 1) return Err('Document #$id has a duplicate family');
      if (entry.family.length == 1 && linkKind != Part) return Err('Document #$id: only a part can declare a family');
      final declaredFamily:Null<ProjectFamily> = entry.family.length == 0 ? null
        : try family(entry.family[0]).mapErr(e -> 'Document #$id family: $e');
      final link:ProjectLink = {
        id: id,
        label: entry.header.labels[0],
        source: source,
        kind: linkKind,
        kindName: kindName,
        family: declaredFamily
      };
      docsById.set(id, link);
      documents.push(link);
    }
    final root = docsById.get(rootId);
    if (root == null) return Err('Unknown root document "$rootId"');
    final variantIds = Map<String, Bool>();
    final variants:Array<ProjectVariant> = [];
    for (variant in input.variant) {
      final id = variant.header.labels[0];
      if (!ProjectModel.isValidId(id) || variantIds.exists(id)) {
        return Err("Invalid or duplicate variant " + id);
      }
      if (variant.entrypoint != null) {
        return Err('Variant "$id": entrypoint is only valid in a generator project');
      }
      if (variant.kind != "configuration" && variant.kind != "study") {
        return Err("Unknown variant kind " + variant.kind);
      }
      final variantRoot:Null<String> = variant.root == null ? null : try nonEmpty(variant.root, 'variant "$id" root');
      if (variantRoot != null && !docsById.exists(variantRoot)) {
        return Err('Variant "$id" references unknown root document #$variantRoot');
      }
      final attachedDocs:Array<String> = [];
      final seenDocs = Map<String, Bool>();
      if (variant.documents != null) {
        for (docId in variant.documents) {
          final trimmed = try nonEmpty(docId, 'variant "$id" document reference');
          if (!docsById.exists(trimmed)) {
            return Err('Variant "$id" references unknown document #$trimmed');
          }
          if (seenDocs.exists(trimmed)) {
            return Err('Variant "$id" lists duplicate document #$trimmed');
          }
          seenDocs.set(trimmed, true);
          attachedDocs.push(trimmed);
        }
      }
      variantIds.set(id, true);
      variants.push({
        id: id,
        label: try nonEmpty(variant.label, 'variant "$id" label'),
        entrypoint: null,
        root: variantRoot,
        documents: attachedDocs,
        kind: variant.kind,
        summary: try nonEmpty(variant.summary, 'variant "$id" summary')
      });
    }
    final defaultVariant = input.defaultVariant == null ? null : try nonEmpty(input.defaultVariant, "defaultVariant");
    if (defaultVariant != null && !variantIds.exists(defaultVariant)) {
      return Err("Unknown defaultVariant " + defaultVariant);
    }
    return Ok(ProjectModel(input.header.labels[0], Documents(root, documents), defaultVariant, variants));
  }

  static function family(decl:ProjectFamilySchema):Result<ProjectFamily, String> {
    final inputs:Map<String, String> = [];
    final bound:Map<String, String> = [];
    for (item in decl.input) {
      final name = item.header.labels[0];
      if (!patterns.inputName.matchesWhole(name) || name == "type" || name == "material")
        return Err('Invalid input "$name"');
      if (inputs.exists(name)) return Err('Duplicate input "$name"');
      final param = try nonEmpty(item.param, 'input "$name" param');
      if (!patterns.paramId.matchesWhole(param)) return Err('Invalid parameter ID "$param" for input "$name"');
      if (bound.exists(param)) return Err('Duplicate binding for #$param');
      inputs.set(name, param);
      bound.set(param, name);
    }
    return Ok({inputs: inputs, base: decl.base});
  }

  internal static function checkSource(source:String):Result<Void, String> {
    if (source.contains("\\") || source.contains(":")
      || source.split("/").exists(p -> p == "" || p == "." || p == "..")) {
      return Err('requires a project-relative source: $source');
    }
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

  static function generator(input:ProjectSchemaInput):Result<ProjectModel, String> {
    final entries:Array<ProjectEntry> = [];
    for (entry in input.entrypoint) {
      final id = entry.header.labels[0];
      entries.push({
        id: id,
        module: try nonEmpty(entry.module, 'entrypoint "$id" module'),
        method: try nonEmpty(entry.method, 'entrypoint "$id" function'),
        cache: entry.cache,
        documentInput: entry.documentInput,
        reconcilesSavedRecipe: entry.reconcilesSavedRecipe
      });
    }
    final variants:Array<ProjectVariant> = [];
    for (variant in input.variant) {
      final id = variant.header.labels[0];
      if (variant.root != null || variant.documents != null) {
        return Err('Variant "$id": root and documents are only valid in a document project');
      }
      variants.push({
        id: id,
        label: try nonEmpty(variant.label, 'variant "$id" label'),
        entrypoint: try nonEmpty(variant.entrypoint, 'variant "$id" entrypoint'),
        root: null,
        documents: [],
        kind: variant.kind,
        summary: try nonEmpty(variant.summary, 'variant "$id" summary')
      });
    }
    var extension:Null<ProjectUiExtension> = null;
    for (ext in input.uiExtension) {
      extension = {
        kind: try nonEmpty(ext.kind, "uiExtension kind"),
        protocol: try nonEmpty(ext.protocol, "uiExtension protocol"),
        manifest: try nonEmpty(ext.manifest, "uiExtension manifest"),
        command: try nonEmpty(ext.command, "uiExtension command")
      };
    }
    final dynamicParts:Array<String> = [];
    if (input.dynamicParts != null) {
      for (item in input.dynamicParts) {
        if (item.trim() == "") return Err("Invalid string in dynamicParts");
        dynamicParts.push(item);
      }
    }
    return ProjectModel.generator(input.header.labels[0], {
      manifest: try nonEmpty(input.manifest, "manifest"),
      defaultEntrypoint: try nonEmpty(input.defaultEntrypoint, "defaultEntrypoint"),
      defaultVariant: input.defaultVariant == null ? null : try nonEmpty(input.defaultVariant, "defaultVariant"),
      entrypoints: entries,
      variants: variants,
      dynamicParts: dynamicParts,
      robotMotions: input.robotMotions == null ? null : try nonEmpty(input.robotMotions, "robotMotions"),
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

  static function nonEmpty(value:Null<String>, key:String):Result<String, String> {
    return value != null && value.trim() != "" ? Ok(value) : Err('Expected non-empty "$key"');
  }
}

/** The compiled patterns of an input. */
private class InputPatterns {
  public final inputName = ProjectModel.pattern("[A-Za-z_][A-Za-z0-9_]*");
  public final paramId = ProjectModel.pattern("[a-fA-F0-9]+");

  public function new() {}
}
