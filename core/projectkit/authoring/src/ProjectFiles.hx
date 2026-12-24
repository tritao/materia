package projectkit.authoring;

import projectkit.authoring.ProjectModel.DocumentKind;
import projectkit.authoring.ProjectModel.ProjectLink;
import std.bytes.Bytes;
import std.document.Document;
import std.fs.Path;
import std.fs.Root;
import std.json.Json;
import std.random.Random;
import std.text.Format;

private typedef PendingDesign = {
  final source:String;
  final text:String;
}

typedef LinkedDocument = {
  final link:ProjectLink;
  /** The complete document. For a variant, the composed one. */
  final document:Document;
  /** The files behind a composed document, or null for an ordinary one. */
  final variant:Null<DocumentVariant>;
}

private typedef Design = {
  final document:Document;
  final variant:Null<DocumentVariant>;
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

  /** Read a design inside the project directory, with the files that a variant builds on. */
  static function readDesign(root:Root, directory:Path, source:String, ?template:String):Result<Design, String> {
    final path = directory.join(source).toString(), prefix = path.substr(0, path.length - source.length);
    final variant = try DocumentVariant.load(path, file -> {
      if (file == path && template != null) return Ok(template);
      final name = file.startsWith(prefix) ? file.substr(prefix.length) : file;
      return readFile(root, name).mapErr(e -> file == path ? e : '$name: $e');
    });
    final text = variant != null ? variant.source : template == null ? (try readFile(root, source)) : template;
    return Ok({document: try Document.parse(text).mapErr(e -> e.describe(text)), variant: variant});
  }

  static function readLink(root:Root, directory:Path, link:ProjectLink,
      ?template:String):Result<LinkedDocument, String> {
    final prefix = 'Document #${link.id} (${link.source}): ';
    final design = try readDesign(root, directory, link.source, template).mapErr(e -> prefix + e),
      doc = design.document;
    final expected = switch link.kind {
      case Building: "Building";
      case Assembly: "assembly";
      case Part: "part";
    };
    if (doc.roots.length != 1 || doc.roots[0].kind != expected)
      return Err(prefix + "expected one " + expected + " block");
    return Ok({link: link, document: doc, variant: design.variant});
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
        if (link == null) Err("Unknown project document #" + id) else readLink(root, directory, link);
      case Generator(_): Err("Expected a document project");
    };
  }

  public static function open(path:Path):Result<ProjectFiles, String> {
    final directory = path.parent();
    if (directory == null) return Err("Expected a project file");
    scoped var root = try Root.open(directory).mapErr(e -> path.toString() + ": " + e.describe());
    final source = try readFile(root, path.name()).mapErr(e -> path.toString() + ": " + e);
    return stage(root, path, source);
  }

  public static function setRoot(path:Path, expectedSource:String, id:String):Result<String, String> {
    return edit(path, expectedSource, SetStartup(id)).map(files -> files.source);
  }

  /** Validate all links before publishing a source-preserving change to the reviewed manifest. */
  public static function edit(path:Path, expectedSource:String, change:ProjectEdit):Result<ProjectFiles, String> {
    final directory = path.parent();
    if (directory == null) return Err("Expected a project file");
    scoped var root = try Root.open(directory).mapErr(e -> path.toString() + ": " + e.describe());
    final doc = try Document.parse(expectedSource).mapErr(e -> e.describe(expectedSource));
    final model = try ProjectReader.fromDocument(doc);
    final edited = switch model.content {
      case Generator(_): return Err("Expected a document project");
      case Documents(startup, _): try revise(root, directory, doc, startup.id, change);
    };
    final pending:Null<PendingDesign> = switch change {
      case CreateLink(_, source, template): {source: source, text: template};
      default: null;
    };
    final files = try stage(root, path, edited.source, pending);
    return publish(root, path, files, expectedSource, pending);
  }

  /** Link an existing design or create it from template text. Both writes use exclusive creation. */
  public static function create(path:Path, name:String, label:String, source:String,
      ?template:String):Result<ProjectFiles, String> {
    final directory = path.parent();
    if (directory == null || !path.name().endsWith(".project.hxon")) return Err("Expected a .project.hxon file");
    scoped var root = try Root.open(directory).mapErr(e -> path.toString() + ": " + e.describe());
    final id = freshId(null);
    final design = try designDocument(root, directory, source, template);
    final link = try declaration(design.document, id, label, source);
    final text = 'project ${Json.print(Text(name))} {\n  version = 1\n  root = "$id"\n\n  '
      + link.replace("\n", "\n  ") + "\n}\n";
    final model = try ProjectReader.parse(path.toString(), text);
    final startup = switch model.content {
      case Documents(first, _): first;
      case Generator(_): return Err("Expected a design project");
    };
    final files = new ProjectFiles(model, text, [{link: startup, document: design.document, variant: design.variant}]);
    return publish(root, path, files, null, template == null ? null : {source: source, text: template});
  }

  /** Publish the manifest last. Never replace a design or remove a changed file during rollback. */
  static function publish(root:Root, path:Path, files:ProjectFiles, expected:Null<String>,
      pending:Null<PendingDesign>):Result<ProjectFiles, String> {
    if (expected != null) {
      final current = try readFile(root, path.name()).mapErr(e -> path.toString() + ": " + e);
      if (current != expected) return Err("Project manifest changed. Reopen the project to refresh its documents.");
      if (files.source == current) return Ok(files);
    }
    if (pending != null) {
      final design:PendingDesign = pending;
      _ = try root.create(design.source, Bytes.ofString(design.text)).mapErr(e -> design.source + ": " + e.describe());
    }
    final result = expected == null ? root.create(path.name(), Bytes.ofString(files.source))
      : root.writeAtomicText(path.name(), files.source);
    switch result {
      case Ok(_): return Ok(files);
      case Err(error):
        final reason = path.toString() + ": " + error.describe();
        if (pending != null) {
          final source = pending.source;
          switch root.readText(source) {
            case Ok(current) if (current == pending.text):
              _ = try root.delete(source).mapErr(e -> reason + "; could not remove " + source + ": " + e.describe());
            default: return Err(reason + "; left changed or unreadable design " + source);
          }
        }
        return Err(reason);
    }
  }

  static function freshId(doc:Null<Document>):String {
    final random = Random.fromEntropy();
    function half():String return Format.hex(random.int(1 << 30), 8).toLowerCase();
    var id:String;
    do id = half() + half() while (doc != null && doc.byId(id) != null);
    return id;
  }

  static function designDocument(root:Root, directory:Path, source:String, ?template:String):Result<Design, String> {
    _ = try ProjectReader.checkSource(source).mapErr(e -> "Document " + e);
    return readDesign(root, directory, source, template).mapErr(e -> template == null ? '$source: $e' : e);
  }

  static function declaration(design:Document, id:String, label:String, source:String):Result<String, String> {
    if (design.roots.length != 1) return Err("Expected one design block");
    final kind = switch design.roots[0].kind {
      case "Building": "building";
      case "assembly": "assembly";
      case "part": "part";
      default: return Err("Expected a building, assembly or part");
    };
    return Ok('document ${Json.print(Text(label))} #$id {\n  kind = "$kind"\n  source = ${Json.print(Text(source))}\n}');
  }

  static function revise(root:Root, directory:Path, doc:Document, startup:String,
      change:ProjectEdit):Result<Document, String> {
    final project = doc.roots[0];
    final action:std.document.StructureEdit = switch change {
      case AddLink(label, source):
        final id = freshId(doc);
        Insert(project, try declaration((try designDocument(root, directory, source)).document, id, label, source));
      case CreateLink(label, source, template):
        final design = try designDocument(root, directory, source, template);
        Insert(project, try declaration(design.document, freshId(doc), label, source));
      case SetStartup(id):
        if (doc.byId(id) == null) return Err("Unknown project document #" + id);
        final field = project.field("root");
        if (field == null) return Err("Missing root document ID");
        return doc.edit([{field: field, text: Json.print(Text(id))}]).mapErr(e -> e.describe(doc.source));
      case RenameLink(id, label):
        final block = doc.byId(id);
        if (block == null || block.kind != "document") return Err("Unknown project document #" + id);
        Rename(block, 0, label);
      case RemoveLink(id):
        if (startup == id) return Err("Choose another startup document before removing this link");
        final block = doc.byId(id);
        if (block == null || block.kind != "document") return Err("Unknown project document #" + id);
        Delete(block);
    };
    return doc.restructure([action], ProjectReader.path).mapErr(e -> e.describe(doc.source));
  }

  static function stage(root:Root, path:Path, source:String, ?pending:PendingDesign):Result<ProjectFiles, String> {
    final model = try ProjectReader.parse(path.toString(), source);
    final docs:Array<LinkedDocument> = [], directory = path.parent() ?? Path.of(".");
    switch model.content {
      case Documents(_, links):
        for (link in links) {
          final template = pending != null && pending.source == link.source ? pending.text : null;
          docs.push(try readLink(root, directory, link, template));
        }
      case Generator(_):
        // Generator metadata is inspectable even when the SDK and generator are absent.
    }
    return Ok(new ProjectFiles(model, source, docs));
  }
}
