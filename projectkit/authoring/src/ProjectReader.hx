package projectkit.authoring;

import projectkit.authoring.ProjectModel.DocumentKind;
import projectkit.authoring.ProjectModel.ProjectLink;
import std.document.Block;
import std.document.Document;
import std.expression.Context;
import std.schema.Schema;

/** Only literal project metadata is accepted. No file reads, evaluation of user code or generator launch. */
class ProjectReader {
  static final schema = Schema.parse(Embed.text("../documents.schema.hxd")).unwrap();

  public static function parse(path:String, source:String):Result<ProjectModel, String> {
    if (path.endsWith(".project.toml")) return ProjectToml.parse(source).mapErr(e -> path + ": " + e);
    if (!path.endsWith(".project.hxd")) return Err("Expected .project.hxd or .project.toml: " + path);
    return parseHxd(source).mapErr(e -> path + ": " + e);
  }

  public static function parseHxd(source:String):Result<ProjectModel, String> {
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    return fromDocument(doc);
  }

  public static function fromDocument(doc:Document):Result<ProjectModel, String> {
    if (doc.roots.length != 1 || doc.roots[0].kind != "project") return Err("Expected one project block");
    final project = doc.roots[0];
    if (project.field("root") == null && !project.children.exists(child -> child.kind == "document")) {
      final generator = try ProjectManifest.fromDocument(doc);
      return Ok(generator.project);
    }
    if (project.field("root") == null) return Err("Missing root document ID");
    if (project.children.length == 0) return Err("Expected at least one document");
    for (block in [project].concat(project.children)) {
      for (label in block.labels) if (label.trim() == "") return Err('Empty label at byte ${block.start}');
      for (field in block.fields) switch field.expression {
        case Text(_), Decimal(_, ""):
        default: return Err('Expected literal ${field.name} at byte ${field.start}');
      }
    }
    final model = try schema.validate(doc, new Context(),
      block -> block == project ? "project" : "document.id_" + (block.id ?? "missing_" + block.start));
    if (!(try model.resolve("project.version")).match(Number(1, ""))) return Err("Unsupported project version");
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
      if (source.contains("\\") || source.contains(":")
        || source.split("/").exists(p -> p == "" || p == "." || p == ".."))
        return Err('Document #$id requires a project-relative source: $source');
      if (!source.endsWith(".hxd") || source.endsWith(".project.hxd") || source.endsWith(".schema.hxd")
        || source.endsWith(".part.hxd") != (linkKind == Part))
        return Err('Document #$id has an invalid $kind filename: $source');
      if (paths.exists(source)) return Err('Duplicate source "$source" for #${paths.get(source)} and #$id');
      paths.set(source, id);
      documents.push({id: id, label: block.labels[0], source: source, kind: linkKind});
    }
    final root = documents.find(link -> link.id == rootId);
    if (root == null) return Err('Unknown root document "$rootId"');
    return Ok(new ProjectModel(project.labels[0], Documents(root, documents)));
  }

  static function literal(block:Block, key:String):Result<String, String> {
    return switch block.field(key)?.expression {
      case Text(value) if (value.trim() != ""): Ok(value);
      default: Err('Expected non-empty "$key" at byte ${block.start}');
    };
  }
}
