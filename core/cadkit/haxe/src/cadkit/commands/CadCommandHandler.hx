package cadkit.commands;

import cadkit.Shape;
import cadkit.commands.CadCommandService;
import cadkit.commands.CadExportHelpers;
import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.Document;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.DocumentCodecError.DocumentCodecErrors;
import cadkit.parametric.DocumentHxon;
import cadkit.parametric.Feature;
import cadkit.parametric.FeatureGraphLowerer;
import cadkit.parametric.HxonEdgePicks;
import cadkit.parametric.NamedParameter;
import cadkit.parametric.Parameter;
import cadkit.parametric.ParameterKind;
import cadkit.parametric.ParameterRole;
import cadkit.parametric.RecomputeError.RecomputeOutcomeError;
import cadkit.parametric.UnitConversion;
import cadkit.parametric.features.BlockFeature;
import cadkit.parametric.features.CylinderAlongFeature;
import spatialkit.Radians;
import std.bytes.Bytes;
import std.collections.ReadonlyArray;
import std.fs.Files;

/** Holds the open parametric document and carries out the CAD commands on it. It owns the document, and closes it. */
class CadCommandHandler implements CadCommandService implements std.Disposable {
  /** The open document, for a caller to show or save. */
  public private(set) var document:Null<Document>;
  /** The bound `.part.hxon` document when opened from HXON source; owns `document`. */
  public private(set) var hxonDocument:Null<DocumentHxon> = null;
  final hxonUndo:Array<String> = [];
  final hxonRedo:Array<String> = [];

  /** Takes over `document` (or `hxonDoc`), whose features have been evaluated. */
  public function new(?document:Document, ?hxonDoc:DocumentHxon) {
    if (hxonDoc != null) {
      this.hxonDocument = hxonDoc;
      this.document = hxonDoc.document;
    } else {
      this.document = document;
    }
  }

  /** Closes the open document and takes over `next`, whose features have been evaluated. */
  public function open(next:Document):Void {
    if (next == document && hxonDocument == null) return;
    closeCurrent();
    document = next;
  }

  /** Closes the open document and takes over `next`, a compiled `.part.hxon` document. */
  public function openHxonDocument(next:DocumentHxon, clearHistory:Bool = true):Void {
    if (next == hxonDocument) return;
    closeCurrent();
    hxonDocument = next;
    document = next.document;
    if (clearHistory) {
      hxonUndo.truncate(0);
      hxonRedo.truncate(0);
    }
  }

  function closeCurrent():Void {
    if (hxonDocument != null) {
      hxonDocument.close();
      hxonDocument = null;
      document = null;
    } else {
      document?.close();
      document = null;
    }
  }

  public function dispose():Void {
    closeCurrent();
    hxonUndo.truncate(0);
    hxonRedo.truncate(0);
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
    final path = request.path;
    final hxon = hxonDocument;
    final content = if (hxon != null) {
      Bytes.ofString(hxon.source);
    } else {
      if (path.endsWith(".hxon"))
        return Err(CadCommandError("not_hxon", "The open document is legacy JSON; open or author a .part.hxon first"));
      Bytes.ofString(DocumentCodec.encode(try current()));
    };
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

  public function undo():Result<CadDocumentSummary, CadCommandError> {
    if (hxonDocument != null) return stepHxon("undo", hxonUndo, hxonRedo);
    return step("undo", open -> open.undo());
  }

  public function redo():Result<CadDocumentSummary, CadCommandError> {
    if (hxonDocument != null) return stepHxon("redo", hxonRedo, hxonUndo);
    return step("redo", open -> open.redo());
  }

  function stepHxon(verb:String, fromStack:Array<String>,
      toStack:Array<String>):Result<CadDocumentSummary, CadCommandError> {
    final active = hxonDocument;
    if (active == null) return Err(CadCommandError("no_document", "No CAD document is open"));
    if (fromStack.length == 0) return Err(CadCommandError("nothing_to_" + verb, 'There is nothing to $verb'));
    final targetSource = fromStack[fromStack.length - 1];
    final next = switch DocumentHxon.parse(targetSource) {
      case Ok(parsed): parsed;
      case Err(reason): return Err(CadCommandError("recompute_failed", reason));
    };
    fromStack.pop();
    toStack.push(active.source);
    openHxonDocument(next, false);
    return Ok(summarize(next.document));
  }

  function currentHxon():Result<DocumentHxon, CadCommandError> {
    final active = hxonDocument;
    return active == null
      ? Err(CadCommandError("not_hxon", "No .part.hxon document is open; call cad.open_hxon first")) : Ok(active);
  }

  public function openHxon(request:CadHxonSource):Result<CadHxonSummary, CadCommandError> {
    final parsed = switch DocumentHxon.parse(request.source) {
      case Ok(doc): doc;
      case Err(reason): return Err(CadCommandError("invalid_hxon", reason));
    };
    openHxonDocument(parsed, true);
    return Ok(summarizeHxon(parsed));
  }

  public function readHxon():Result<CadHxonSource, CadCommandError>
    return Ok(CadHxonSource((try currentHxon()).source));

  public function inspectHxon():Result<CadHxonSummary, CadCommandError>
    return Ok(summarizeHxon(try currentHxon()));

  public function editHxonField(request:EditHxonFieldRequest):Result<CadHxonSummary, CadCommandError> {
    final active = try currentHxon();
    final staged = switch active.hxon.setField(request.blockId, request.field, request.expression) {
      case Ok(next): next;
      case Err(reason): return Err(CadCommandError("invalid_edit", reason));
    };
    final compiled = switch DocumentHxon.parse(staged.source) {
      case Ok(next): next;
      case Err(reason): return Err(CadCommandError("recompute_failed", reason));
    };
    hxonUndo.push(active.source);
    hxonRedo.truncate(0);
    openHxonDocument(compiled, false);
    return Ok(summarizeHxon(compiled));
  }

  public function addHxonHole(request:AddHxonHoleRequest):Result<CadHxonSummary, CadCommandError> {
    final active = try currentHxon();
    final targetId = try resolveHxonTarget(active, request.target);
    final blockId = freshHxonId(active, request.id, "h");
    final unit = active.part.length_unit;
    var fields = 'target = #$targetId style = "${escapeHxon(request.style)}" mode = "${escapeHxon(request.mode)}" '
      + 'x = ${fmtNum(request.x)}$unit y = ${fmtNum(request.y)}$unit diameter = ${fmtNum(request.diameter)}$unit';
    final depthVal = request.depth;
    if (depthVal != null) fields += ' depth = ${fmtNum(depthVal)}$unit';
    return appendHxonFeature(active, '  hole "${escapeHxon(request.label)}" #$blockId { $fields }\n');
  }

  public function addHxonFillet(request:AddHxonFilletRequest):Result<CadHxonSummary, CadCommandError> {
    final active = try currentHxon();
    final targetId = try resolveHxonTarget(active, request.target);
    final blockId = freshHxonId(active, request.id, "f");
    final unit = active.part.length_unit;
    if (request.edges.length == 0)
      return Err(CadCommandError("invalid_edges", "Specify at least one 0-based edge index for fillet"));
    final pickSource = try {
      final picks = new HxonEdgePicks(active, targetId, []);
      picks.select(request.edges);
      picks.source();
    } catch (e:Exception) {
      return Err(CadCommandError("invalid_edges", e.message));
    };
    final line = '  fillet "${escapeHxon(request.label)}" #$blockId { '
      + 'source = #$targetId radius = ${fmtNum(request.radius)}$unit $pickSource }\n';
    return appendHxonFeature(active, line);
  }

  public function addHxonChamfer(request:AddHxonChamferRequest):Result<CadHxonSummary, CadCommandError> {
    final active = try currentHxon();
    final targetId = try resolveHxonTarget(active, request.target);
    final blockId = freshHxonId(active, request.id, "ch");
    final unit = active.part.length_unit;
    if (request.edges.length == 0)
      return Err(CadCommandError("invalid_edges", "Specify at least one 0-based edge index for chamfer"));
    final pickSource = try {
      final picks = new HxonEdgePicks(active, targetId, []);
      picks.select(request.edges);
      picks.source();
    } catch (e:Exception) {
      return Err(CadCommandError("invalid_edges", e.message));
    };
    final line = '  chamfer "${escapeHxon(request.label)}" #$blockId { '
      + 'source = #$targetId distance = ${fmtNum(request.distance)}$unit $pickSource }\n';
    return appendHxonFeature(active, line);
  }

  function appendHxonFeature(active:DocumentHxon, blockLine:String):Result<CadHxonSummary, CadCommandError> {
    final src = active.source;
    final closeIdx = src.lastIndexOf("}");
    if (closeIdx < 0) return Err(CadCommandError("invalid_hxon", "Could not locate closing brace of root part block"));
    final prefix = src.substring(0, closeIdx);
    final suffix = src.substring(closeIdx);
    final sep = prefix.endsWith("\n") ? "" : "\n";
    final candidateSource = prefix + sep + blockLine + suffix;
    final recompiled = switch DocumentHxon.parse(candidateSource) {
      case Ok(parsed): parsed;
      case Err(reason): return Err(CadCommandError("recompute_failed", reason));
    };
    hxonUndo.push(active.source);
    hxonRedo.truncate(0);
    openHxonDocument(recompiled, false);
    return Ok(summarizeHxon(recompiled));
  }

  static function resolveHxonTarget(active:DocumentHxon, requested:Null<String>):Result<String, CadCommandError> {
    if (requested != null && requested.trim() != "") {
      final clean = requested.trim();
      return Ok(clean.startsWith("#") ? clean.substring(1) : clean);
    }
    final timeline = active.timeline();
    var i = timeline.length - 1;
    while (i >= 0) {
      final step = timeline[i];
      if (step.kind != "constrained" && step.kind != "datumPlane" && step.kind != "datumAxis"
        && step.id != "") return Ok(step.id);
      i--;
    }
    return Err(CadCommandError("no_target", "No solid feature found in the open .part.hxon to target"));
  }

  static function freshHxonId(active:DocumentHxon, requested:Null<String>, prefix:String):String {
    if (requested != null && requested.trim() != "") {
      final clean = requested.trim();
      return clean.startsWith("#") ? clean.substring(1) : clean;
    }
    final used = new Map<String, Bool>();
    for (step in active.timeline()) if (step.id != "") used.set(step.id, true);
    var n = 1;
    while (used.exists(prefix + n)) n++;
    return prefix + n;
  }

  static function fmtNum(v:Float):String {
    final r = Math.fround(v * 1000.0) / 1000.0;
    return '${Math.abs(r) < 1e-9 ? 0.0 : r}';
  }

  static function escapeHxon(s:String):String return s.replace("\\", "\\\\").replace('"', '\\"');

  public function inspectTopology(request:CadTopologyRequest):Result<CadTopologySummary, CadCommandError>
    return measure(request.feature, (_, shape) -> {
      final hxon = hxonDocument;
      final faceIdx = (hxon != null && request.feature == null) ? hxon.faceIndex() : null;
      final faceNames = shape.elementNames(CadKit.ShapeKind.Face);
      final edgeNames = shape.elementNames(CadKit.ShapeKind.Edge);
      final solidCount = shape.subshapeCount(CadKit.ShapeKind.Solid);
      final faceCount = shape.subshapeCount(CadKit.ShapeKind.Face);
      final edgeCount = shape.subshapeCount(CadKit.ShapeKind.Edge);
      final vertexCount = shape.subshapeCount(CadKit.ShapeKind.Vertex);

      final faces:Array<CadFaceInfo> = [];
      final faceLimit = faceCount < request.maxFaces ? faceCount : request.maxFaces;
      for (i in 0...faceLimit) {
        final f = shape.subshape(CadKit.ShapeKind.Face, i);
        defer f.close();
        final c = f.center();
        final n = f.faceNormal();
        final name = faceIdx?.names?.get(i) ?? (i < faceNames.length && faceNames[i] != "" ? faceNames[i] : null);
        final ownerStep = faceIdx?.owners?.get(i);
        faces.push(CadFaceInfo(i, name, ownerStep, surfaceLabel(f.surfaceKind()), f.faceArea(),
          CadPoint(c.get_x(), c.get_y(), c.get_z()), CadPoint(n.get_x(), n.get_y(), n.get_z())));
      }

      final edges:Array<CadEdgeInfo> = [];
      final edgeLimit = edgeCount < request.maxEdges ? edgeCount : request.maxEdges;
      for (i in 0...edgeLimit) {
        final e = shape.subshape(CadKit.ShapeKind.Edge, i);
        defer e.close();
        final eb = e.bounds();
        final elo = eb.get_min(), ehi = eb.get_max();
        final t = e.tangentAt(0.5);
        final name = i < edgeNames.length && edgeNames[i] != "" ? edgeNames[i] : null;
        edges.push(CadEdgeInfo(i, name, curveLabel(e.curveKind()), e.edgeLength(),
          CadPoint((elo.get_x() + ehi.get_x()) * 0.5, (elo.get_y() + ehi.get_y()) * 0.5,
          (elo.get_z() + ehi.get_z()) * 0.5),
          CadPoint(t.get_x(), t.get_y(), t.get_z())));
      }

      return CadTopologySummary(solidCount, faceCount, edgeCount, vertexCount, shape.hasSolidBoundary(), faces, edges);
    });

  public function checkFastPreview(request:CadFastPreviewRequest):Result<CadFastPreviewCheck, CadCommandError> {
    final active = try currentHxon();
    final occtVol = active.result().volume();
    final lowered = FeatureGraphLowerer.tryLowerDocument(active.hxon);
    if (lowered == null) {
      return Ok(CadFastPreviewCheck(false, false, 0, 0, 0.0, occtVol, 0.0,
        "Part uses B-Rep features outside the flat FeatureGraph subset (uses OCCT or prefix cache during drag)"));
    }
    return switch BlueprintCompiler.compileLoweredFastPreviewMesh("mcp-check", lowered, request.circularSegments,
      false) {
        case Ok(fp):
          final relErr = Math.abs(occtVol) > 1e-9 ? Math.abs(fp.volume - occtVol) / Math.abs(occtVol) : 0.0;
          Ok(CadFastPreviewCheck(true, fp.watertight, fp.triangleCount, fp.skippedBrepOps, fp.volume, occtVol, relErr,
            null));
        case Err(reason):
          Ok(CadFastPreviewCheck(true, false, 0, 0, 0.0, occtVol, 1.0, reason));
      };
  }

  public function exportStl(request:ExportStlRequest):Result<ExportedFile, CadCommandError> {
    final shape = (try current()).outputFeatureOrNull()?.currentShape();
    if (shape == null) return Err(CadCommandError("no_shape", "The document has no evaluated shape"));
    if (!request.overwrite && Files.metadata(request.path).isOk()) return Err(fileExists(request.path));
    final mesh = try {
      shape.tessellate(request.deflection, 0.4);
    } catch (error:Exception) {
      return Err(CadCommandError("export_failed", error.message));
    };
    final bytes = CadExportHelpers.writeBinaryStl(mesh);
    try (request.overwrite ? Files.writeAtomic(request.path, bytes) : Files.create(request.path, bytes))
      .mapErr(error -> switch error {
        case AlreadyExists: fileExists(request.path);
        case _: CadCommandError("export_failed", 'Cannot write ${request.path}: $error');
      });
    return Ok(ExportedFile(request.path));
  }

  public function exportSheetFlat(request:ExportSheetFlatRequest):Result<ExportedFile, CadCommandError> {
    final active = try currentHxon();
    if (active.sheetFeature() == null)
      return Err(CadCommandError("not_sheet_metal", "The open part has no sheet-metal output feature"));
    if (!request.overwrite && Files.metadata(request.path).isOk()) return Err(fileExists(request.path));
    final isSvg = request.path.toLowerCase().endsWith(".svg");
    final text = try {
      active.exportSheetFlat(isSvg);
    } catch (error:Exception) {
      return Err(CadCommandError("export_failed", error.message));
    };
    final bytes = Bytes.ofString(text);
    try (request.overwrite ? Files.writeAtomic(request.path, bytes) : Files.create(request.path, bytes))
      .mapErr(error -> switch error {
        case AlreadyExists: fileExists(request.path);
        case _: CadCommandError("export_failed", 'Cannot write ${request.path}: $error');
      });
    return Ok(ExportedFile(request.path));
  }

  public function renderViewsSvg(request:RenderViewsRequest):Result<RenderedViewsSvg, CadCommandError> {
    final open = try current();
    final shape = open.outputFeatureOrNull()?.currentShape();
    if (shape == null) return Err(CadCommandError("no_shape", "The document has no evaluated shape"));
    try {
      final rendered = CadExportHelpers.renderOrthoViewsSvg(shape, request.width, request.height, open.lengthUnit);
      return Ok(RenderedViewsSvg(rendered.svg, request.width, request.height, rendered.views, rendered.edgeCount));
    } catch (error:Exception) {
      return Err(CadCommandError("render_failed", error.message));
    }
  }

  static function summarizeHxon(doc:DocumentHxon):CadHxonSummary {
    final part = doc.part;
    final partLabel = part.header.labels.length > 0 ? part.header.labels[0] : (part.header.id ?? "Part");
    final timeline = [for (step in doc.timeline()) CadHxonStep(step.id, step.kind, step.label, step.active)];
    final params:Array<CadHxonParam> = [];
    for (p in part.param) {
      final name = p.header.labels.length > 0 ? p.header.labels[0] : (p.header.id ?? "param");
      final path = "param." + std.schema.HxonPath.slug(name) + ".value";
      final evaluated = doc.hxon.model.resolve(path);
      final numVal = switch evaluated {
        case Ok(Number(v, _)): v;
        default: 0.0;
      };
      final unit = switch evaluated {
        case Ok(Number(_, dim)): dim == "" ? "scalar" : dim;
        default: "scalar";
      };
      params.push(CadHxonParam(p.header.id, name, numVal, unit, p.export));
    }
    final datumPlanes:Array<String> = [];
    for (dp in part.datumPlane)
      datumPlanes.push(dp.header.id ?? (dp.header.labels.length > 0 ? dp.header.labels[0] : "datumPlane"));
    final datumAxes:Array<String> = [];
    for (da in part.datumAxis)
      datumAxes.push(da.header.id ?? (da.header.labels.length > 0 ? da.header.labels[0] : "datumAxis"));
    final isSheet = doc.sheetFeature() != null;
    final bends:Array<CadSheetBend> = [];
    final flat = doc.sheetFlatPattern();
    if (flat != null) {
      for (b in flat.bends()) {
        bends.push(CadSheetBend(b.id, b.up() ? "up" : "down", Radians.of(b.angle).toDegrees().value,
          b.innerRadius, b.allowance, b.length()));
      }
    }
    return CadHxonSummary(part.header.id, partLabel, part.length_unit, timeline, params, datumPlanes, datumAxes,
      isSheet, bends);
  }

  static function surfaceLabel(kind:CadKit.SurfaceKind):String return switch kind {
    case Plane: "plane";
    case Cylinder: "cylinder";
    case Cone: "cone";
    case Sphere: "sphere";
    case Torus: "torus";
    case Bezier: "bezier";
    case BSpline: "bspline";
    case Unknown: "unknown";
  }

  static function curveLabel(kind:CadKit.CurveKind):String return switch kind {
    case Line: "line";
    case Circle: "circle";
    case Ellipse: "ellipse";
    case Hyperbola: "hyperbola";
    case Parabola: "parabola";
    case Bezier: "bezier";
    case BSpline: "bspline";
    case Offset: "offset";
    case Unknown: "unknown";
  }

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
