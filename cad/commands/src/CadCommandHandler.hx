package materia.cad.commands;

import materia.cad.Shape;
import materia.cad.commands.CadCommandService;
import materia.cad.commands.CadCommandTypes.EditFaceRequest;
import materia.cad.commands.CadCommandTypes.EditFaceResult;
import materia.cad.commands.CadCommandTypes.InspectRequest;
import materia.cad.commands.CadCommandTypes.PartInspection;
import materia.cad.commands.CadCommandTypes.SetMaterialRequest;
import materia.cad.commands.CadCommandTypes.SetMaterialResult;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.PartHxonExtension;
import materia.cad.sheetmetal.SheetHxon;
import materia.image.ShadedMeshRenderer.ShadedMeshRenderBackend;
import materia.image.ShadedMeshRenderer.ShadedRenderOptions;
import materia.image.ShadedMeshRenderer.ShadedRenderResult;
import materia.project.HxonInput;
import std.bytes.Bytes;
import std.fs.Files;

/** The 4-view orthographic SVG of the open solid. */
struct RenderedViewsSvg {
  public final svg:String;
  public final views:Array<String>;
  public final edgeCount:Int;
}

/** Holds the open parametric CAD part and carries out `.part.hxon` commands on it. It owns the document, and closes it. */
class CadCommandHandler implements CadCommandService implements std.Disposable {
  /** The open underlying CadKit document (for geometry/stock/drawing callers). */
  public private(set) var document:Null<Document>;
  /** The bound `.part.hxon` document when opened from HXON source; owns `document`. */
  public private(set) var hxonDocument:Null<DocumentHxon> = null;
  final hxonUndo:Array<String> = [];
  final hxonRedo:Array<String> = [];
  final partExtensions:Array<PartHxonExtension>;
  final renderBackend:Null<ShadedMeshRenderBackend>;
  final inspector:CadPartInspector;
  final faceEditor = CadFaceEditor();

  /** Takes over `document` (or `hxonDoc`), whose features have been evaluated. */
  public function new(?document:Document, ?hxonDoc:DocumentHxon, ?partExtensions:Array<PartHxonExtension>,
      ?renderBackend:ShadedMeshRenderBackend) {
    this.partExtensions = partExtensions ?? hxonDoc?.extensions ?? [];
    this.renderBackend = renderBackend;
    inspector = CadPartInspector(this);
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
    inspector.dispose();
    closeCurrent();
    hxonUndo.truncate(0);
    hxonRedo.truncate(0);
  }

  function current():Result<Document, CadCommandError> {
    final open = document;
    return open == null || open.isClosed() ? Err(CadCommandError("no_document", "No CAD document is open")) : Ok(open);
  }

  function currentHxon():Result<DocumentHxon, CadCommandError> {
    final active = hxonDocument;
    return active == null
      ? Err(CadCommandError("no_document", "No .part.hxon document is open; call cad.open_hxon first")) : Ok(active);
  }

  /** The `.part.hxon` text a request names, by `path` or inline `source`. */
  public static function resolveHxonInput(request:CadHxonInput):Result<String, CadCommandError> {
    return HxonInput.resolveText(request.path, request.source).mapErr(error -> switch error {
      case MissingInput, AmbiguousInput: CadCommandError("invalid_input", HxonInput.describeError(error));
      case ReadFailed(_, _): CadCommandError("read_failed", HxonInput.describeError(error));
    });
  }

  function parseHxon(source:String):Result<DocumentHxon, String>
    return DocumentHxon.parse(source, extensions: partExtensions);

  /**
   * A handler of its own on `source`, with the same part extensions, for a command that must leave the open part alone.
   * The caller disposes it.
   */
  public function detached(source:String):Result<CadCommandHandler, CadCommandError>
    return parseHxon(source).map(doc -> CadCommandHandler(null, doc, partExtensions, renderBackend))
      .mapErr(reason -> CadCommandError("invalid_hxon", reason));

  /**
   * Compiles `nextSource` once and publishes it as one undoable edit of the open part, closing the document it replaces.
   * A source that does not compile changes nothing. `label` names the edit in that refusal.
   */
  public function commitHxonSourceEdit(nextSource:String, label:String):Result<DocumentHxon, CadCommandError> {
    final active = try currentHxon();
    final next = try parseHxon(nextSource)
      .mapErr(reason -> CadCommandError("recompute_failed", reason, 'While applying $label'));
    hxonUndo.push(active.source);
    hxonRedo.truncate(0);
    openHxonDocument(next, false);
    return Ok(next);
  }

  public function openHxon(request:CadHxonInput):Result<CadHxonSummary, CadCommandError> {
    final text = try resolveHxonInput(request);
    final parsed = switch parseHxon(text) {
      case Ok(doc): doc;
      case Err(reason): return Err(CadCommandError("invalid_hxon", reason));
    };
    openHxonDocument(parsed, true);
    return Ok(summarizeHxon(parsed));
  }

  public function validateHxon(request:CadHxonInput):Result<CadHxonValidation, CadCommandError> {
    final text = try resolveHxonInput(request);
    switch parseHxon(text) {
      case Ok(doc):
        try {
          final summary = summarizeHxon(doc);
          doc.close();
          return Ok(CadHxonValidation(true, summary, null));
        } catch (failure:Exception) {
          doc.close();
          return Ok(CadHxonValidation(false, null, failure.message));
        }
      case Err(reason):
        return Ok(CadHxonValidation(false, null, reason));
    }
  }

  public function readHxon():Result<CadHxonSource, CadCommandError>
    return Ok(CadHxonSource((try currentHxon()).source));

  public function inspect(request:InspectRequest):Result<PartInspection, CadCommandError>
    return inspector.inspect(request);

  public function editFace(request:EditFaceRequest):Result<EditFaceResult, CadCommandError>
    return faceEditor.editFace(this, request);

  public function setMaterial(request:SetMaterialRequest):Result<SetMaterialResult, CadCommandError>
    return faceEditor.setMaterial(this, request);

  public function editHxonField(request:EditHxonFieldRequest):Result<CadHxonSummary, CadCommandError> {
    final active = try currentHxon();
    final staged = switch active.hxon.setField(request.blockId, request.field, request.expression) {
      case Ok(next): next;
      case Err(reason): return Err(CadCommandError("invalid_edit", reason));
    };
    final compiled = try commitHxonSourceEdit(staged.source, "a field edit");
    return Ok(summarizeHxon(compiled));
  }

  public function saveDocument(request:SaveCadDocumentRequest):Result<ExportedFile, CadCommandError> {
    final path = request.path;
    final hxon = try currentHxon();
    final content = Bytes.ofString(hxon.source);
    try (request.overwrite ? Files.writeAtomic(path, content) : Files.create(path,
      content)).mapErr(error -> switch error {
        case AlreadyExists: fileExists(path);
        case _: CadCommandError("save_failed", 'Cannot write $path: $error');
      });
    return Ok(ExportedFile(path));
  }

  public function undo():Result<CadHxonSummary, CadCommandError>
    return stepHxon("undo", hxonUndo, hxonRedo);

  public function redo():Result<CadHxonSummary, CadCommandError>
    return stepHxon("redo", hxonRedo, hxonUndo);

  function stepHxon(verb:String, fromStack:Array<String>,
      toStack:Array<String>):Result<CadHxonSummary, CadCommandError> {
    final active = try currentHxon();
    if (fromStack.length == 0) return Err(CadCommandError("nothing_to_" + verb, 'There is nothing to $verb'));
    final targetSource = fromStack[fromStack.length - 1];
    final next = switch parseHxon(targetSource) {
      case Ok(parsed): parsed;
      case Err(reason): return Err(CadCommandError("recompute_failed", reason));
    };
    fromStack.pop();
    toStack.push(active.source);
    openHxonDocument(next, false);
    return Ok(summarizeHxon(next));
  }

  public function export(request:CadExportRequest):Result<CadExportResult, CadCommandError> {
    final format = request.format;
    final isRender = format == "svg_views" || format == "png_views";
    if (!isRender && (request.width != null || request.height != null))
      return Err(CadCommandError("invalid_input", 'Format $format does not take width or height'));
    if (format != "png_views"
      && (request.views != null || request.azimuthDeg != null || request.elevationDeg != null
      || request.sectionAxis != null || request.sectionOffsetMm != null || request.showEdges != null
      || request.showAxes != null || request.showLabels != null
      || request.background != null || request.backend != null || request.perspective != null
      || request.showGrid != null)) {
      return Err(CadCommandError("invalid_input", 'Format $format does not take shaded PNG render options'));
    }
    if ((format == "flat_dxf" || format == "flat_svg") && request.body != null)
      return Err(CadCommandError("invalid_input", 'Format $format does not take body'));
    if (format != "stl" && request.deflection != null)
      return Err(CadCommandError("invalid_input", 'Format $format does not take deflection'));
    if (request.path == null && request.source == null) return exportPart(this, request);
    final part = try detached(try resolveHxonInput(CadHxonInput(request.path, request.source)));
    defer part.dispose();
    return exportPart(part, request);
  }

  static function exportPart(part:CadCommandHandler,
      request:CadExportRequest):Result<CadExportResult, CadCommandError> {
    final open = try part.current();
    final path = request.outputPath;
    if (!request.overwrite && Files.metadata(path).isOk()) return Err(fileExists(path));
    if (request.format == "png_views") {
      final rendered = try part.renderShadedPng({
        width: request.width ?? 960,
        height: request.height ?? 720,
        views: request.views,
        azimuthDeg: request.azimuthDeg,
        elevationDeg: request.elevationDeg,
        sectionAxis: request.sectionAxis,
        sectionOffsetMm: request.sectionOffsetMm,
        showEdges: request.showEdges ?? true,
        showAxes: request.showAxes,
        showLabels: request.showLabels,
        background: request.background ?? "light",
        backend: request.backend,
        perspective: request.perspective,
        showGrid: request.showGrid
      }, request.body);
      try writeExport(path, rendered.png);
      final size = switch Files.metadata(path) {
        case Ok(meta): meta.size.toInt();
        case Err(_): 0;
      };
      return size > 0
        ? Ok(CadExportResult(request.format, path, size))
        : Err(CadCommandError("export_failed", 'Nothing was written to "$path"'));
    }
    final shape = try exportShape(part, request.body);
    try {
      switch request.format {
        case "step":
          try shape.tryExportStep(path).mapErr(error -> CadCommandError("export_failed", '$error'));
        case "stl":
          try writeExport(path, CadExportHelpers.writeBinaryStl(shape.tessellate(request.deflection ?? 0.08, 0.4)));
        case "svg_views":
          final rendered = CadExportHelpers.renderOrthoViewsSvg(shape, request.width ?? 800, request.height ?? 600,
            open.lengthUnit);
          try writeExport(path, Bytes.ofString(rendered.svg));
        case "flat_dxf" | "flat_svg":
          final doc = part.hxonDocument;
          if (doc == null || SheetHxon.sheetFeature(doc) == null)
            return Err(CadCommandError("not_sheet_metal", "The part has no sheet-metal output feature"));
          try writeExport(path, Bytes.ofString(SheetHxon.exportFlat(doc, request.format == "flat_svg")));
        default:
          return Err(CadCommandError("invalid_input", 'Unknown format "${request.format}"'));
      }
    } catch (error:Exception) {
      return Err(CadCommandError("export_failed", error.message));
    }
    final size = switch Files.metadata(path) {
      case Ok(meta): meta.size.toInt();
      case Err(_): 0;
    };
    return size > 0
      ? Ok(CadExportResult(request.format, path, size))
      : Err(CadCommandError("export_failed", 'Nothing was written to "$path"'));
  }

  @:borrowed static function exportShape(part:CadCommandHandler, body:Null<String>):Result<Shape, CadCommandError> {
    final open = try part.current();
    var feature = open.outputFeatureOrNull();
    if (body != null) {
      final named = part.hxonDocument?.bodies?.find(item -> item.name == body);
      if (named == null) return Err(CadCommandError("unknown_body", 'No body is named "$body"'));
      feature = named.output;
    }
    final shape = feature?.currentShape();
    return shape == null ? Err(CadCommandError("no_shape", "The document has no evaluated shape")) : Ok(shape);
  }

  static function writeExport(path:String, bytes:Bytes):Result<Void, CadCommandError>
    return Files.writeAtomic(path, bytes)
      .mapErr(error -> CadCommandError("export_failed", 'Cannot write $path: $error'));

  /** Renders a headless 4-view orthographic SVG (`Front`, `Top`, `Right`, `Isometric`) of the open solid. */
  public function renderOrthoViewsSvg(width:Int, height:Int):Result<RenderedViewsSvg, CadCommandError> {
    final open = try current();
    final shape = open.outputFeatureOrNull()?.currentShape();
    if (shape == null) return Err(CadCommandError("no_shape", "The document has no evaluated shape"));
    try {
      final rendered = CadExportHelpers.renderOrthoViewsSvg(shape, width, height, open.lengthUnit);
      return Ok(RenderedViewsSvg(rendered.svg, rendered.views, rendered.edgeCount));
    } catch (error:Exception) {
      return Err(CadCommandError("render_failed", error.message));
    }
  }

  /** Render headless shaded multi-angle PNG views of the open part (preserving multi-body material colors). */
  public function renderShadedPng(?options:ShadedRenderOptions,
      ?body:String):Result<ShadedRenderResult, CadCommandError> {
    final open = try current();
    final hxon = hxonDocument;
    final items = if (hxon != null) {
      try CadExportHelpers.documentToShadedItems(hxon, body).mapErr(msg -> CadCommandError("render_failed", msg));
    } else {
      if (body != null) return Err(CadCommandError("unknown_body", 'No body is named "$body"'));
      final shape = open.outputFeatureOrNull()?.currentShape();
      if (shape == null) return Err(CadCommandError("no_shape", "The document has no evaluated shape"));
      [CadExportHelpers.shapeToShadedItem("main", shape, null, 0)];
    };
    return CadExportHelpers.renderShadedViewsPng(items, options, renderBackend)
      .mapErr(msg -> CadCommandError("render_failed", msg));
  }

  static function fileExists(path:String):CadCommandError
    return CadCommandError("file_exists", 'There is already a file at "$path"', "Set overwrite to replace it");

  public static function summarizeHxon(doc:DocumentHxon):CadHxonSummary {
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
      datumPlanes.push(dp.header.id ?? (if (dp.header.labels.length > 0) dp.header.labels[0] else "datumPlane"));
    final datumAxes:Array<String> = [];
    for (da in part.datumAxis)
      datumAxes.push(da.header.id ?? (if (da.header.labels.length > 0) da.header.labels[0] else "datumAxis"));
    final activeExtensions:Array<String> = [];
    for (ext in doc.extensions) {
      final kinds = ext.blockKinds();
      if (timeline.exists(step -> kinds.contains(step.kind))) activeExtensions.push(ext.id());
    }
    return CadHxonSummary(part.header.id, partLabel, part.length_unit, timeline, params, datumPlanes, datumAxes,
      activeExtensions);
  }
}
