package projectkit.commands;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionError.AssemblyDefinitionErrors;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import projectkit.commands.ProjectCommandService;
import materia.hxon.AssemblyHxon;
import materia.presentation.AssemblyPresentation;
import materia.presentation.AssemblyPresentation.PartSelector;
import materia.presentation.AssemblyPresentation.PresentationSource;
import materia.presentation.AssemblyPresentation.PresentationView;
import materia.presentation.PresentationCodec;
import projectkit.presentation.Presentations;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import std.bytes.Bytes;
import std.fs.Files;

/** Where a document's assembly was read from, and so where a change to it is written. */
enum ProjectDocumentOrigin {
  Hxon(assembly:AssemblyHxon);
  Scene(scene:SceneArtifactData);
  /** Nowhere yet: it was made, or opened as a bare definition. */
  Definition;
}

/** One immutable state of an open project. A change makes another, which shares what it leaves alone. */
class ProjectDocument {
  public final origin:ProjectDocumentOrigin;
  /** The assembly as authored, with its nested assemblies. */
  public final definition:AssemblyDefinition;
  /** The assembly with its nested assemblies expanded. */
  public final flat:AssemblyDefinition;
  public final presentation:AssemblyPresentation;

  function new(origin:ProjectDocumentOrigin, definition:AssemblyDefinition, flat:AssemblyDefinition,
      presentation:AssemblyPresentation) {
    this.origin = origin;
    this.definition = definition;
    this.flat = flat;
    this.presentation = presentation;
  }

  /** The document of a scene, whose records the caller must not change afterwards. */
  public static function ofScene(scene:SceneArtifactData):Result<ProjectDocument, CommandError> {
    final definition = scene.assemblyDefinition;
    if (definition == null) return Err(CommandError("no_assembly", "The scene has no assembly"));
    return create(Scene(scene), definition, scene.presentation);
  }

  /** The document of a compiled HXON assembly, with the default view unless `presentation` gives others. */
  public static function ofAssembly(assembly:AssemblyHxon,
      ?presentation:AssemblyPresentation):Result<ProjectDocument, CommandError>
    return create(Hxon(assembly), assembly.definition, presentation);

  /** The document of a bare definition, which may still be empty and which the caller must not change afterwards. */
  public static function ofDefinition(definition:AssemblyDefinition,
      ?presentation:AssemblyPresentation):Result<ProjectDocument, CommandError>
    return create(Definition, definition, presentation);

  static function create(origin:ProjectDocumentOrigin, definition:AssemblyDefinition,
      presentation:Null<AssemblyPresentation>):Result<ProjectDocument, CommandError> {
    // One that was just made has nothing to validate or show, and cannot be saved.
    if (origin.match(Definition) && definition.occurrences.length == 0)
      return Ok(new ProjectDocument(origin, definition, definition, Presentations.assembled(definition)));
    try AssemblyDefinitionCodec.tryValidate(definition)
      .mapErr(error -> CommandError("invalid_assembly", AssemblyDefinitionErrors.format(error)));
    final shown = presentation ?? Presentations.assembled(definition);
    try PresentationCodec.validate(definition, shown) catch (error:Exception)
      return Err(CommandError("invalid_presentation", error.message));
    return Ok(new ProjectDocument(origin, definition, AssemblyDefinitionFlattener.flattenView(definition), shown));
  }

  public function withPresentation(next:AssemblyPresentation):Result<ProjectDocument, CommandError>
    return create(switch origin {
      case Hxon(_), Definition: origin;
      case Scene(scene): Scene(scene with {presentation: next});
    }, definition, next);

  /**
   * The document with its assembly changed to `next`: in its HXON source, or in the scene, which must have the geometry of
   * every component. Authored views stay.
   */
  public function withDefinition(next:AssemblyDefinition):Result<ProjectDocument, CommandError> return switch origin {
    case Hxon(assembly):
      final edited = try assembly.withDefinition(next).mapErr(message -> CommandError("edit_failed", message));
      ofAssembly(edited, presentationOf(next));
    case Definition: ofDefinition(next, presentationOf(next));
    case Scene(scene):
      for (component in next.definitions) {
        if (!definition.definitions.exists(item -> item.id == component.id)
          && !scene.parts.exists(part -> part.id == component.id)) {
          return Err(CommandError("no_geometry", 'The scene has no part for the component "${component.id}"'));
        }
      }
      final state = scene.assemblyState;
      create(Scene(scene with {
        assemblyDefinition: next, assemblyState: state == null ? null : state with {
          rootPoses: [for (root in state.rootPoses) root with {pose: movedPose(next, root.occurrence) ?? root.pose}]
        }
      }), next, presentation);
  }

  /** Where `next` puts an occurrence it moves, which the scene's saved state must follow. */
  function movedPose(next:AssemblyDefinition, id:String):Null<AssemblyFrame> {
    final pose = next.occurrences.find(item -> item.id == id)?.initialPose;
    return pose == definition.occurrences.find(item -> item.id == id)?.initialPose ? null : pose;
  }

  /** The presentation with its generated views made again for `next`, which may have other parts. */
  function presentationOf(next:AssemblyDefinition):AssemblyPresentation {
    final fresh = Presentations.assembled(next).views;
    return presentation with {views: [for (view in presentation.views) switch view.source {
      case Generated(_): fresh.find(item -> item.id == view.id) ?? view;
      case _: view;
    }]};
  }

  /** The HXON source of the assembly, written anew for one that was not opened from HXON. */
  public function hxon():Result<String, CommandError> return switch origin {
    case Hxon(assembly): Ok(assembly.source);
    case Definition:
      try hasContent();
      AssemblyHxon.ofDefinition(definition).map(assembly -> assembly.source)
        .mapErr(message -> CommandError("not_hxon", message));
    case Scene(_): Err(CommandError("not_hxon", "The open document is a scene, which has no HXON source"));
  }

  /** The bytes of the file `path`, in the format its name asks for. `written` gives the text to keep there for HXON source. */
  public function encode(path:String,
      ?written:(path:String, source:String) -> Result<String, String>):Result<Bytes, CommandError> {
    try hasContent();
    if (written != null && path.endsWith(".hxon"))
      return Ok(Bytes.ofString(try written(path, try hxon()).mapErr(message -> CommandError("save_refused", message))));
    if (path.endsWith(".assembly.hxon")) return Ok(Bytes.ofString(try hxon()));
    switch origin {
      case Scene(scene) if (path.endsWith(".mtrg")):
        try return Ok(SceneArtifact.encode(scene)) catch (error:Exception)
          return Err(CommandError("invalid_scene", error.message));
      case Hxon(_), Definition if (path.endsWith(".assembly.json")):
        return Ok(Bytes.ofString(AssemblyDefinitionCodec.encode(definition)));
      case Scene(_): return Err(CommandError("wrong_format", "A scene is saved as .mtrg"));
      case _: return Err(CommandError("wrong_format", "An assembly is saved as .assembly.hxon or .assembly.json"));
    }
  }

  function hasContent():Result<Void, CommandError> return definition.occurrences.length > 0 ? Ok()
    : Err(CommandError("empty_assembly", "The assembly has no occurrences"));

  /** The document with an occurrence shown or hidden by default: in its HXON source, or in the scene's assembly. */
  public function withVisibility(id:String, visible:Bool):Result<ProjectDocument, CommandError> {
    final current = try occurrence(id);
    if ((current.visible != false) == visible) return Ok(this);
    if (!definition.occurrences.exists(item -> item.id == id)) {
      return Err(CommandError("nested_occurrence", 'Occurrence "$id" belongs to a nested assembly',
        "Change the occurrence of that assembly instead"));
    }
    switch origin {
      case Hxon(assembly):
        final inputs = assembly.data.occurrence.copy();
        for (group in assembly.data.group) {
          for (item in group.occurrence) inputs.push(item);
        }
        final input = inputs.find(item -> (item.id ?? item.header.labels[0]) == id);
        final block = input?.header?.id;
        if (block == null)
          return Err(CommandError("unidentified_block", 'The source block of "$id" needs a #id to be edited'));
        final edited = try assembly.setField(block, "visible", visible ? "true" : "false")
          .mapErr(message -> CommandError("edit_failed", message));
        return ofAssembly(edited, presentation);
      case Scene(_), Definition:
        return withDefinition(definition with {
          occurrences: [for (item in definition.occurrences) item.id == id ? item with {visible: visible} : item]
        });
    }
  }

  public function occurrence(id:String):Result<AssemblyComponentOccurrence, CommandError> {
    final found = flat.occurrences.find(item -> item.id == id);
    return found == null ? Err(CommandError("unknown_occurrence", 'No occurrence "$id"')) : Ok(found);
  }

  public function summary():ProjectSummary return ProjectSummary(definition.id,
    lengthUnit: definition.lengthUnit ?? "mm",
    occurrences: flat.occurrences.length,
    hiddenOccurrences: flat.occurrences.count(item -> item.visible == false),
    components: flat.definitions.length,
    joints: flat.joints.length,
    mates: flat.mates?.length ?? 0,
    parts: switch origin {
      case Hxon(_), Definition: 0;
      case Scene(scene): scene.parts.length;
    },
      views: presentation.views.length,
      procedures: presentation.procedures.length);
}

/** What the session has open beside the project, which other kits' commands edit. Asked anew each time, so it is current. */
interface SessionDocuments {
  function part():Null<OpenPartSummary>;
  function plan():Null<OpenPlanSummary>;
  function program():Null<OpenProgramSummary>;
}

/** Holds the open document and its undo history, and carries out the project commands on it. */
class ProjectCommandHandler implements ProjectCommandService {
  static inline final HISTORY_LIMIT = 100;

  /** The open document, for a caller to show or save. */
  public private(set) var document:Null<ProjectDocument>;

  final undone:Array<ProjectDocument> = [];
  final done:Array<ProjectDocument> = [];

  final beside:Null<SessionDocuments>;
  /** The text to keep in the file `path` for the HXON source of the open document, or why it cannot be kept there. */
  final written:Null<(path:String, source:String) -> Result<String, String>>;

  /** A document composed from several files passes `written`, so that saving it does not merge them into one. */
  public function new(?document:ProjectDocument, ?beside:SessionDocuments,
      escaping ?written:(path:String, source:String) -> Result<String, String>) {
    this.document = document;
    this.beside = beside;
    this.written = written;
  }

  /** Makes `next` the open document, as a change that can be undone. */
  public function open(next:ProjectDocument):Void {
    final previous = document;
    if (previous == next) return;
    if (previous != null) done.push(previous);
    if (done.length > HISTORY_LIMIT) done.shift();
    undone.truncate(0);
    document = next;
  }

  function current():Result<ProjectDocument, CommandError> {
    final open = document;
    return open == null ? Err(CommandError("no_document", "No project document is open")) : Ok(open);
  }

  public function listOccurrences(request:ListOccurrencesRequest):Result<OccurrenceList, CommandError> {
    final open = try current();
    if (request.offset < 0 || request.limit < 0)
      return Err(CommandError("invalid_range", "offset and limit cannot be negative"));
    final under = request.under;
    if (under != null) _ = try open.occurrence(under);
    final matches = under == null ? open.flat.occurrences
      : open.flat.occurrences.filter(item -> item.id == under || item.id.startsWith('$under/'));
    return Ok(OccurrenceList(matches.length, [for (item in matches.slice(request.offset).slice(0, request.limit))
      summarize(item)]));
  }

  public function inspectOccurrence(request:InspectOccurrenceRequest):Result<OccurrenceDetails, CommandError> {
    final open = try current();
    final id = request.occurrence, flat = open.flat;
    final item = try open.occurrence(id);
    final part = switch open.origin {
      case Hxon(_), Definition: null;
      case Scene(scene): scene.parts.find(part -> part.id == item.definition);
    };
    return Ok(OccurrenceDetails(item,
      connectors: flat.definitions.find(component -> component.id == item.definition)?.connectors ?? [],
      joints: flat.joints.filter(joint -> joint.parent == id || joint.child == id),
      mates: (flat.mates ?? []).filter(mate -> mate.first == id || mate.second == id),
      part: part == null ? null
      : PartSummary(part.name, part.materialId, part.physicalMassKg, (part.indexCount / 3).toInt())));
  }

  public function summarizeScene():Result<ProjectSummary, CommandError> return Ok((try current()).summary());

  public function inspectSession():SessionSummary
    return SessionSummary(document?.summary(), beside?.part(), beside?.plan(), beside?.program());

  public function listPresentations():Result<PresentationList, CommandError> return Ok(presentations(try current()));

  public function validateAssemblyHxon(request:AssemblySourceRequest):AssemblyCheck
    return switch compileRequest(request) {
      case Ok(compiled): AssemblyCheck(true, null, compiled.summary());
      case Err(error): AssemblyCheck(false, error.message, null);
    };

  public function readAssemblyHxon():Result<AssemblySource, CommandError> return Ok(AssemblySource(try
    (try current()).hxon()));

  public function compileAssemblyHxon(request:AssemblySourceRequest):Result<ProjectSummary, CommandError> {
    final compiled = try compileRequest(request);
    open(compiled);
    return Ok(compiled.summary());
  }

  public function setOccurrenceVisibility(request:SetOccurrenceVisibilityRequest):Result<OccurrenceSummary, CommandError> {
    final next = try (try current()).withVisibility(request.occurrence, request.visible);
    open(next);
    return Ok(summarize(try next.occurrence(request.occurrence)));
  }

  public function applyPresentationEdit(request:ApplyPresentationEditRequest):Result<PresentationList, CommandError> {
    final open = try current();
    final next = try open.withPresentation(try edited(open.presentation, request.edit));
    this.open(next);
    return Ok(presentations(next));
  }

  public function save(request:SaveProjectRequest):Result<SavedProject, CommandError> {
    final open = try current(), path = request.path;
    final content = try open.encode(path, written);
    try (request.overwrite ? Files.writeAtomic(path, content) : Files.create(path,
      content)).mapErr(error -> switch error {
        case AlreadyExists: CommandError("file_exists", 'There is already a file at "$path"',
          "Set overwrite to replace it");
        case _: CommandError("save_failed", 'Cannot write $path: $error');
      });
    final presentation = open.presentation;
    final authored = presentation.views.exists(view -> isAuthored(view.source))
      || presentation.explode.exists(offset -> isAuthored(offset.source));
    return Ok(SavedProject(path, authored && !open.origin.match(Scene(_))
      ? "The authored views and exploded-view offsets, which only a scene holds" : null));
  }

  public function undo():Result<ProjectSummary, CommandError> return step(done, undone, "undo");

  public function redo():Result<ProjectSummary, CommandError> return step(undone, done, "redo");

  function step(from:Array<ProjectDocument>, to:Array<ProjectDocument>,
      verb:String):Result<ProjectSummary, CommandError> {
    final open = try current();
    final next = from.pop();
    if (next == null) return Err(CommandError("nothing_to_" + verb, 'There is nothing to $verb'));
    to.push(open);
    document = next;
    return Ok(next.summary());
  }

  static function compileRequest(request:AssemblySourceRequest):Result<ProjectDocument, CommandError> {
    final hasPath = request.path != null && request.path.trim() != "";
    final hasSource = request.source != null && request.source.trim() != "";
    if (hasPath && hasSource)
      return Err(CommandError("invalid_input", "Specify either path or source, not both"));
    if (hasPath) {
      final path = request.path ?? "";
      return ProjectDocument.ofAssembly(try AssemblyHxon.loadFile(path)
        .mapErr(message -> CommandError("invalid_source", message)));
    }
    if (hasSource) return compile(request.source ?? "");
    return Err(CommandError("invalid_input", "Provide either a filesystem path or inline .assembly.hxon source"));
  }

  static function compile(source:String):Result<ProjectDocument, CommandError>
    return ProjectDocument.ofAssembly(try AssemblyHxon.parse(source)
      .mapErr(message -> CommandError("invalid_source", message)));

  static function edited(presentation:AssemblyPresentation,
      edit:PresentationEdit):Result<AssemblyPresentation, CommandError> return switch edit {
        case SaveView(view):
          // The caller keeps its own view, which it could change later.
          final saved = new PresentationView(view.id, view.label, view.camera, view.visibility.copy(),
            view.sections.copy(),
            view.explode, Authored);
          saved.displayTransform = view.displayTransform;
          final at = presentation.views.findIndex(item -> item.id == view.id);
          if (at < 0) return Ok(presentation with {views: presentation.views.concat([saved])});
          _ = try authoredView(presentation.views[at]);
          Ok(presentation with {views: [for (index => item in presentation.views) index == at ? saved : item]});
        case RemoveView(id):
          final view = presentation.views.find(item -> item.id == id);
          if (view == null) return Err(CommandError("unknown_view", 'No view "$id"'));
          _ = try authoredView(view);
          Ok(presentation with {views: presentation.views.filter(item -> item.id != id)});
        case SetExplode(offset):
          Ok(presentation with {
            explode: presentation.explode.filter(item -> !sameParts(item.select, offset.select))
              .concat([offset with {source: Authored}])
          });
        case ClearExplode(select):
          final kept = presentation.explode.filter(item -> !sameParts(item.select, select) || !isAuthored(item.source));
          if (kept.length == presentation.explode.length)
            return Err(CommandError("unknown_explode", 'No authored offset for "${select.occurrence}"'));
          Ok(presentation with {explode: kept});
      }

  static function authoredView(view:PresentationView):Result<PresentationView, CommandError>
    return isAuthored(view.source) ? Ok(view)
      : Err(CommandError("generated_view", 'View "${view.id}" is generated and cannot be changed'));

  static function isAuthored(source:Null<PresentationSource>):Bool return source != null && source.match(Authored);

  static function sameParts(a:PartSelector, b:PartSelector):Bool
    return a.occurrence == b.occurrence && a.subtree == b.subtree;

  static function summarize(item:AssemblyComponentOccurrence):OccurrenceSummary
    return OccurrenceSummary(item.id, item.definition, item.visible != false, item.groupPath);

  static function presentations(open:ProjectDocument):PresentationList {
    final presentation = open.presentation;
    return PresentationList(presentation.defaultView,
      [for (view in presentation.views) ViewSummary(view.id, view.label, isAuthored(view.source), view.explode)],
      [for (item in presentation.procedures) ProcedureSummary(item.id, item.label, isAuthored(item.source),
      [for (step in item.steps) step.title])]);
  }
}
