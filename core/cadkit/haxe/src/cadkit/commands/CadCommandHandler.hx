package cadkit.commands;

import cadkit.Shape;
import cadkit.commands.CadCommandService;
import cadkit.parametric.Document;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.DocumentCodecError.DocumentCodecErrors;
import cadkit.parametric.Feature;
import cadkit.parametric.NamedParameter;
import cadkit.parametric.Parameter;
import cadkit.parametric.ParameterKind;
import cadkit.parametric.ParameterRole;
import cadkit.parametric.RecomputeError.RecomputeOutcomeError;
import cadkit.parametric.UnitConversion;
import cadkit.parametric.features.BlockFeature;
import cadkit.parametric.features.CylinderAlongFeature;
import std.bytes.Bytes;
import std.collections.ReadonlyArray;
import std.fs.Files;

/** Holds the open parametric document and carries out the CAD commands on it. It owns the document, and closes it. */
class CadCommandHandler implements CadCommandService implements std.Disposable {
  /** The open document, for a caller to show or save. */
  public private(set) var document:Null<Document>;

  /** Takes over `document`, whose features have been evaluated. */
  public function new(?document:Document) this.document = document;

  /** Closes the open document and takes over `next`, whose features have been evaluated. */
  public function open(next:Document):Void {
    if (next == document) return;
    document?.close();
    document = next;
  }

  public function dispose():Void {
    document?.close();
    document = null;
  }

  function current():Result<Document, CadCommandError> {
    final open = document;
    return open == null || open.isClosed() ? Err(CadCommandError("no_document", "No CAD document is open")) : Ok(open);
  }

  public function newDocument():Result<CadDocumentSummary, CadCommandError> {
    final made = new Document();
    open(made);
    return Ok(summarize(made));
  }

  public function openDocument(request:CadDocumentSource):Result<CadDocumentSummary, CadCommandError> {
    final loaded = try DocumentCodec.tryDecode(request.source)
      .mapErr(error -> CadCommandError("invalid_document", DocumentCodecErrors.format(error)));
    open(loaded);
    return Ok(summarize(loaded));
  }

  public function readDocument():Result<CadDocumentSource, CadCommandError>
    return Ok(CadDocumentSource(DocumentCodec.encode(try current())));

  public function inspectDocument():Result<CadDocumentSummary, CadCommandError> return Ok(summarize(try current()));

  public function setParameter(request:SetCadParameterRequest):Result<CadParameter, CadCommandError> {
    final open = try current();
    final name = request.name, id = request.feature;
    if (id == null) {
      final named = open.namedParameters().find(item -> item.name == name);
      if (named == null) return Err(CadCommandError("unknown_parameter", 'The document has no parameter "$name"'));
      if (named.role != ParameterRole.Editable)
        return Err(CadCommandError("read_only_parameter", 'Parameter "$name" is ${named.role}', named.note));
      _ = try change(open, () -> named.set(request.value));
      return Ok(describeNamed(named));
    }
    final feature = try activeFeature(open, id);
    final parameter = parametersOf(feature).find(item -> item.name == name);
    if (parameter == null) return Err(CadCommandError("unknown_parameter", 'Feature $id has no parameter "$name"'));
    final owner = open.namedParameters().find(item -> item.contains(parameter));
    if (owner != null && owner.role != ParameterRole.Editable)
      return Err(CadCommandError("read_only_parameter",
        'Parameter "$name" follows "${owner.name}", which is ${owner.role}'));
    _ = try change(open, () -> parameter.set(request.value));
    return Ok(describeParameter(open, feature, parameter));
  }

  public function addBox(request:AddBoxRequest):Result<CadFeature, CadCommandError>
    return add(() -> new BlockFeature(request.x, request.y, request.z), request.label);

  public function addCylinder(request:AddCylinderRequest):Result<CadFeature, CadCommandError>
    return add(() -> CylinderAlongFeature.upZ(request.radius, request.height), request.label);

  function add(make:Void->Feature, label:String):Result<CadFeature, CadCommandError> {
    final open = try current();
    final feature = try change(open, () -> {
      final made = open.add(make());
      made.label = label;
      open.trackFeatureCreation(made);
      open.setOutputTracked(made);
      return made;
    });
    return Ok(describeFeature(open, feature));
  }

  /** Makes an edit as one step of the undo history, or leaves the document as it was when the edit or its evaluation fails. */
  static function change<T>(open:Document, edit:Void->T):Result<T, CadCommandError> {
    if (open.hasActiveTransaction())
      return Err(CadCommandError("busy", "Another edit of the document is not finished"));
    final transaction = open.beginTransaction();
    var refusal:CadCommandError;
    try {
      final made = edit();
      switch open.tryRecompute() {
        case Ok(_):
          transaction.commit();
          return Ok(made);
        case Err(error): refusal = CadCommandError("recompute_failed", reason(error));
      }
    } catch (error:Exception) {
      refusal = CadCommandError("invalid_edit", error.message);
    }
    transaction.cancel();
    return switch open.tryRecompute() {
      case Ok(_): Err(refusal);
      case Err(error): Err(CadCommandError(refusal.code, refusal.message, "Not restored: " + reason(error)));
    }
  }

  static function reason(error:RecomputeOutcomeError):String return switch error {
    case FeatureFailed(cause): cause.message;
    case Cancelled(cause): cause.message;
    case InvalidDocument(cause): cause.message;
    case ObserverFailed(cause): cause.message;
  }

  public function measureBounds(request:CadShapeRequest):Result<CadBounds, CadCommandError>
    return measure(request.feature, (_, shape) -> {
      final box = shape.bounds(), low = box.get_min(), high = box.get_max();
      return CadBounds(CadPoint(low.get_x(), low.get_y(), low.get_z()),
        CadPoint(high.get_x(), high.get_y(), high.get_z()),
        CadPoint(high.get_x() - low.get_x(), high.get_y() - low.get_y(), high.get_z() - low.get_z()));
    });

  public function measureMass(request:CadMassRequest):Result<CadMassProperties, CadCommandError>
    return measure(request.feature, (open, shape) -> {
      final properties = shape.massProperties(), metres = open.metresPerUnit, density = request.density;
      final volume = properties.volume * metres.pow(3), center = properties.centerOfMass;
      // Inertia for unit density is a length to the fifth power.
      final inertia = properties.inertia, scale = density * metres.pow(5);
      return CadMassProperties(volume * density, volume, properties.surfaceArea * metres * metres,
        CadPoint(center.x, center.y, center.z), CadInertia(inertia.xx * scale, inertia.yy * scale, inertia.zz * scale,
        inertia.xy * scale, inertia.xz * scale, inertia.yz * scale));
    });

  function measure<T>(id:Null<Int>, read:(Document, Shape) -> T):Result<T, CadCommandError> {
    final open = try current();
    final feature = id == null ? open.outputFeatureOrNull() : try activeFeature(open, id);
    final shape = feature?.currentShape();
    if (shape == null) return Err(CadCommandError("no_shape", "The document has no evaluated shape"));
    try return Ok(read(open, shape)) catch (error:Exception)
      return Err(CadCommandError("measure_failed", error.message));
  }

  public function saveDocument(request:SaveCadDocumentRequest):Result<ExportedFile, CadCommandError> {
    final path = request.path, content = Bytes.ofString(DocumentCodec.encode(try current()));
    try (request.overwrite ? Files.writeAtomic(path, content) : Files.create(path,
      content)).mapErr(error -> switch error {
        case AlreadyExists: fileExists(path);
        case _: CadCommandError("save_failed", 'Cannot write $path: $error');
      });
    return Ok(ExportedFile(path));
  }

  static function fileExists(path:String):CadCommandError
    return CadCommandError("file_exists", 'There is already a file at "$path"', "Set overwrite to replace it");

  public function exportStep(request:ExportStepRequest):Result<ExportedFile, CadCommandError> {
    final shape = (try current()).outputFeatureOrNull()?.currentShape();
    if (shape == null) return Err(CadCommandError("no_shape", "The document has no evaluated shape"));
    if (!request.overwrite && Files.metadata(request.path).isOk()) return Err(fileExists(request.path));
    try shape.tryExportStep(request.path).mapErr(error -> CadCommandError("export_failed", '$error'));
    return Ok(ExportedFile(request.path));
  }

  public function undo():Result<CadDocumentSummary, CadCommandError> return step("undo", open -> open.undo());

  public function redo():Result<CadDocumentSummary, CadCommandError> return step("redo", open -> open.redo());

  function step(verb:String, move:Document->Bool):Result<CadDocumentSummary, CadCommandError> {
    final open = try current();
    if (open.hasActiveTransaction())
      return Err(CadCommandError("busy", "Another edit of the document is not finished"));
    if (!move(open)) return Err(CadCommandError("nothing_to_" + verb, 'There is nothing to $verb'));
    _ = try open.tryRecompute().mapErr(error -> CadCommandError("recompute_failed", reason(error)));
    return Ok(summarize(open));
  }

  static function activeFeature(open:Document, id:Int):Result<Feature, CadCommandError> {
    final feature = open.featureById(id);
    return feature == null || !feature.active ? Err(CadCommandError("unknown_feature", 'No feature $id')) : Ok(feature);
  }

  static function summarize(open:Document):CadDocumentSummary return CadDocumentSummary(open.lengthUnit,
    features: [for (index in 0...open.featureCount()) if (open.featureAt(index).active)
    describeFeature(open, open.featureAt(index))],
    parameters: open.namedParameters().map(describeNamed),
    output: open.outputFeatureOrNull()?.id?.toInt());

  static function describeFeature(open:Document, feature:Feature):CadFeature return CadFeature(feature.id.toInt(),
    feature.serializationType(), feature.label,
    inputs: [for (input in feature.dependencyFeatures()) input.id.toInt()],
    parameters: [for (parameter in parametersOf(feature)) describeParameter(open, feature, parameter)]);

  static function parametersOf(feature:Feature):ReadonlyArray<Parameter> return feature.registeredParameters();

  static function describeParameter(open:Document, feature:Feature, parameter:Parameter):CadParameter {
    final owner = open.namedParameters().find(item -> item.contains(parameter));
    return CadParameter(feature.id.toInt(), parameter.name, parameter.kind, parameter.value,
      unit: parameter.kind == ParameterKind.Length ? open.lengthUnit : UnitConversion.canonicalUnit(parameter.kind),
      editable: owner == null || owner.role == ParameterRole.Editable);
  }

  static function describeNamed(parameter:NamedParameter):CadParameter
    return CadParameter(null, parameter.name, parameter.kind, parameter.valueIn(parameter.unit), parameter.unit,
      parameter.role == ParameterRole.Editable);
}
