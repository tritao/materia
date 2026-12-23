package projectkit.authoring;

import std.document.Block;
import std.document.Document;
import std.expression.Context;
import std.expression.Evaluator;
import std.schema.Schema;
import std.toml.TomlField;
import std.toml.TomlTable;
import std.toml.TomlValue;

/** Data-only preflight for Haxeon CAD preview projects. No file or generator access. */
class ProjectManifest {
  static final validId = std.regex.Regex.compile("[A-Za-z0-9_][A-Za-z0-9_-]*").unwrap();
  static final identifier = std.regex.Regex.compile("[A-Za-z_][A-Za-z0-9_]*").unwrap();
  static final schema = Schema.parse(Embed.text("../project.schema.hxd")).unwrap();
  public final document:Document;

  final model:Evaluator;

  function new(document:Document, model:Evaluator) {
    this.document = document;
    this.model = model;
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
    final entries = new Map<String, Bool>();
    final variants = new Map<String, Bool>();
    for (block in root.children) {
      final id = block.labels[0];
      if (!validId.matchesWhole(id)) return Err("Invalid " + block.kind + " ID " + id);
      if (block.kind == "entrypoint") {
        if (entries.exists(id)) return Err("Duplicate entrypoint " + id);
        for (part in text(block, "module").split(".")) if (!identifier.matchesWhole(part))
          return Err("Invalid module for " + id);
        if (!identifier.matchesWhole(text(block, "function"))) return Err("Invalid function for " + id);
        entries.set(id, true);
      } else {
        if (variants.exists(id)) return Err("Duplicate variant " + id);
        variants.set(id, true);
      }
    }
    if (!entries.exists(text(root, "defaultEntrypoint"))) return Err("Unknown default entrypoint");
    for (block in root.children) if (block.kind == "variant") {
      if (!entries.exists(text(block, "entrypoint"))) return Err("Unknown entrypoint for " + block.labels[0]);
      switch try model.resolve(path(block) + ".kind") {
        case Text("configuration"), Text("study"):
        default: return Err("Unknown variant kind for " + block.labels[0]);
      }
    }
    if (root.field("defaultVariant") != null) {
      if (!variants.exists(text(root, "defaultVariant"))) return Err("Unknown default variant");
    } else if (variants.keys().hasNext()) return Err("Missing default variant");
    return Ok(new ProjectManifest(doc, model));
  }

  /** Normalize at the project loader boundary without executing the declared generator. */
  public function toTable():TomlTable {
    final root = document.roots[0];
    final entries:Array<TomlField> = [];
    final variants:Array<TomlValue> = [];
    function string(key:String, value:String):TomlField return new TomlField(key, TomlValue.String(value));
    for (block in root.children) {
      final id = block.labels[0];
      if (block.kind == "entrypoint") {
        final fields = [
          string("kind", "cad-preview"),
          string("module", text(block, "module")),
          string("function", text(block, "function"))
        ];
        if (model.resolve(path(block) + ".cache").unwrap().match(Boolean(true)))
          fields.push(new TomlField("cache", TomlValue.Table(TomlTable.of([]))));
        entries.push(new TomlField(id, TomlValue.Table(TomlTable.of(fields))));
      } else {
        final kind = switch model.resolve(path(block) + ".kind").unwrap() {
          case Text(value): value;
          default: throw new Exception("Expected a validated variant kind");
        };
        variants.push(TomlValue.Table(TomlTable.of([
          string("id", id), string("label", text(block, "label")), string("summary", text(block, "summary")),
          string("kind", kind), string("entrypoint", text(block, "entrypoint"))
        ])));
      }
    }
    final result = [
      string("format", "materia.project"),
      new TomlField("version", TomlValue.Integer(1)),
      string("name", root.labels[0]),
      string("defaultEntrypoint", text(root, "defaultEntrypoint"))
    ];
    if (variants.length > 0) result.push(string("defaultVariant", text(root, "defaultVariant")));
    result.push(new TomlField("build", TomlValue.Table(TomlTable.of([
      string("system", "haxeon"), string("manifest", text(root, "manifest"))
    ]))));
    result.push(new TomlField("entrypoints", TomlValue.Table(TomlTable.of(entries))));
    if (variants.length > 0) result.push(new TomlField("variants", TomlValue.Array(variants)));
    return TomlTable.of(result);
  }
}
