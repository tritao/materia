package projectkit.authoring;

import projectkit.authoring.ProjectModel.ProjectEntry;
import projectkit.authoring.ProjectModel.ProjectVariant;
import std.document.Block;
import std.document.Document;
import std.expression.Context;
import std.schema.Schema;
import std.toml.TomlField;
import std.toml.TomlTable;
import std.toml.TomlValue;

/** Data-only preflight for Haxeon CAD preview projects. No file or generator access. */
class ProjectManifest {
  static final schema = Schema.parse(Embed.text("../project.schema.hxd")).unwrap();
  public final document:Document;

  public final project:ProjectModel;

  function new(document:Document, project:ProjectModel) {
    this.document = document;
    this.project = project;
  }

  static function path(block:Block):String
    return block.kind == "project" ? "project" : block.kind + "." + block.labels[0];

  static function text(block:Block, key:String):String return switch block.field(key)?.expression {
    case Text(value): value;
    default: throw new Exception("Expected validated literal " + key);
  };

  public static function parse(source:String):Result<ProjectManifest, String> {
    final doc = switch Document.parse(source) {
      case Ok(value): value;
      case Err(problem): return Err(problem.describe(source));
    };
    return fromDocument(doc);
  }

  public static function fromDocument(doc:Document):Result<ProjectManifest, String> {
    if (doc.roots.length != 1 || doc.roots[0].kind != "project") return Err("Expected one project");
    final root = doc.roots[0];
    for (block in [root].concat(root.children)) {
      for (label in block.labels) if (label.trim() == "") return Err("Invalid " + block.kind + " label");
      for (field in block.fields) switch field.expression {
        case Text(s) if (s.trim() == ""): return Err("Invalid text for " + field.name);
        case Text(_), Boolean(_), Decimal(_, ""):
        default: return Err("Expected a literal for " + field.name);
      }
    }
    final model = try schema.validate(doc, new Context(), path);
    if (!(try model.resolve("project.version")).match(Number(1, ""))) return Err("Unsupported project version");
    final entries:Array<ProjectEntry> = [];
    final variants:Array<ProjectVariant> = [];
    for (block in root.children) {
      final id = block.labels[0];
      if (block.kind == "entrypoint") {
        final cache = (try model.resolve(path(block) + ".cache")).match(Boolean(true));
        entries.push({
          id: id,
          module: text(block, "module"),
          method: text(block, "function"),
          cacheInputs: cache ? [] : null,
          documentInput: false,
          reconcilesSavedRecipe: false
        });
      } else {
        final kind = switch try model.resolve(path(block) + ".kind") {
          case Text(value): value;
          default: return Err("Expected variant kind for " + id);
        };
        variants.push({
          id: id,
          label: text(block, "label"),
          summary: text(block, "summary"),
          entrypoint: text(block, "entrypoint"),
          kind: kind
        });
      }
    }
    final project = try ProjectModel.generator(root.labels[0], {
      manifest: text(root, "manifest"), defaultEntrypoint: text(root, "defaultEntrypoint"), entrypoints: entries,
      defaultVariant: root.field("defaultVariant") == null ? null : text(root, "defaultVariant"),
      variants: variants, dynamicParts: [], robotMotions: null, uiExtension: null
    });
    return Ok(new ProjectManifest(doc, project));
  }

  /** Compatibility projection for callers of the original HXD generator reader. */
  public function toTable():TomlTable {
    final build = switch project.content {
      case Generator(data): data;
      case Documents(_, _): throw new Exception("Expected a generator manifest");
    };
    function string(key:String, value:String):TomlField return new TomlField(key, TomlValue.String(value));
    final entries:Array<TomlField> = [];
    for (entry in build.entrypoints) {
      final fields = [string("kind", "cad-preview"), string("module", entry.module), string("function", entry.method)];
      if (entry.cacheInputs != null) fields.push(new TomlField("cache", TomlValue.Table(TomlTable.of([]))));
      entries.push(new TomlField(entry.id, TomlValue.Table(TomlTable.of(fields))));
    }
    final variants = [for (variant in build.variants) TomlValue.Table(TomlTable.of([
      string("id", variant.id), string("label", variant.label), string("summary", variant.summary),
      string("kind", variant.kind), string("entrypoint", variant.entrypoint)
    ]))];
    final result = [
      string("format", "materia.project"),
      new TomlField("version", TomlValue.Integer(1)),
      string("name", project.name),
      string("defaultEntrypoint", build.defaultEntrypoint)
    ];
    if (build.defaultVariant != null) result.push(string("defaultVariant", build.defaultVariant));
    result.push(new TomlField("build", TomlValue.Table(TomlTable.of([
      string("system", "haxeon"), string("manifest", build.manifest)
    ]))));
    result.push(new TomlField("entrypoints", TomlValue.Table(TomlTable.of(entries))));
    if (variants.length > 0) result.push(new TomlField("variants", TomlValue.Array(variants)));
    return TomlTable.of(result);
  }
}
