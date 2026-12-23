package projectkit.authoring;

import projectkit.authoring.ProjectModel.DocumentKind;
import projectkit.authoring.ProjectModel.ProjectLink;
import std.document.Document;
import std.fs.Path;
import std.fs.Root;

typedef LinkedDocument = {
  final link:ProjectLink;
  final document:Document;
}

/** All linked syntax trees are staged before a project is returned. Domain validation belongs to the consuming kit. */
class ProjectFiles {
  public final model:ProjectModel;
  public final source:String;
  public final documents:Array<LinkedDocument>;

  function new(model:ProjectModel, source:String, documents:Array<LinkedDocument>) {
    this.model = model;
    this.source = source;
    this.documents = documents;
  }

  public function byId(id:String):Null<LinkedDocument> return documents.find(item -> item.link.id == id);

  static function readFile(root:Root, path:String):Result<String, String> {
    final metadata = try root.metadata(path).mapErr(e -> e.describe());
    if (!metadata.isFile()) return Err("Expected a regular file");
    return root.readText(path).mapErr(e -> e.describe());
  }

  static function readLink(root:Root, link:ProjectLink):Result<LinkedDocument, String> {
    final prefix = 'Document #${link.id} (${link.source}): ';
    final text = try readFile(root, link.source).mapErr(e -> prefix + e);
    final doc = try Document.parse(text).mapErr(e -> prefix + e.describe(text));
    final expected = switch link.kind {
      case Building: "Building";
      case Assembly: "assembly";
      case Part: "part";
    };
    if (doc.roots.length != 1 || doc.roots[0].kind != expected)
      return Err(prefix + "expected one " + expected + " block");
    return Ok({link: link, document: doc});
  }

  /** Refresh one closed document without reading the rest of the project again. */
  public static function reopen(path:Path, expectedSource:String, id:String):Result<LinkedDocument, String> {
    final directory = path.parent();
    if (directory == null) return Err("Expected a project file");
    scoped var root = try Root.open(directory).mapErr(e -> path.toString() + ": " + e.describe());
    final source = try readFile(root, path.name()).mapErr(e -> path.toString() + ": " + e);
    if (source != expectedSource) return Err("Project manifest changed. Reopen the project to refresh its documents.");
    final model = try ProjectReader.parse(path.toString(), source);
    return switch model.content {
      case Documents(_, links):
        final link = links.find(candidate -> candidate.id == id);
        if (link == null) Err("Unknown project document #" + id) else readLink(root, link);
      case Generator(_): Err("Expected a document project");
    };
  }

  public static function open(path:Path):Result<ProjectFiles, String> {
    final directory = path.parent();
    if (directory == null) return Err("Expected a project file");
    scoped var root = try Root.open(directory).mapErr(e -> path.toString() + ": " + e.describe());
    final source = try readFile(root, path.name()).mapErr(e -> path.toString() + ": " + e);
    final model = try ProjectReader.parse(path.toString(), source);
    final docs:Array<LinkedDocument> = [];
    switch model.content {
      case Documents(_, links):
        for (link in links) docs.push(try readLink(root, link));
      case Generator(_):
        // Generator metadata is inspectable even when the SDK and generator are absent.
    }
    return Ok(new ProjectFiles(model, source, docs));
  }
}
