package materia.cad.ui;

import app.core.workbench.Workbench.WorkbenchHost;
import materia.cad.commands.CadCommandHandler;
import materia.cad.commands.CadCommandService;
import materia.cad.commands.CadCommandService.CadCommandError;
import materia.cad.commands.CadCommandService.CadExportRequest;
import materia.cad.commands.CadCommandService.CadExportResult;
import materia.cad.commands.CadCommandService.CadHxonInput;
import materia.cad.commands.CadCommandService.CadHxonSource;
import materia.cad.commands.CadCommandService.CadHxonSummary;
import materia.cad.commands.CadCommandService.CadHxonValidation;
import materia.cad.commands.CadCommandService.EditHxonFieldRequest;
import materia.cad.commands.CadCommandService.ExportedFile;
import materia.cad.commands.CadCommandService.SaveCadDocumentRequest;
import materia.cad.commands.CadCommandTypes.EditFaceRequest;
import materia.cad.commands.CadCommandTypes.EditFaceResult;
import materia.cad.commands.CadCommandTypes.InspectRequest;
import materia.cad.commands.CadCommandTypes.PartInspection;
import materia.cad.commands.CadCommandTypes.SetMaterialRequest;
import materia.cad.commands.CadCommandTypes.SetMaterialResult;
import std.Exception;

private struct StagedCadEdit<T> {
  public final value:T;
  public final source:String;
}

/**
 * Bridges `CadCommandService` (`cad.*` RPCs) to the desktop editor's currently active `.part.hxon` tab.
 *
 * - Stateless calls (`cad.validate_hxon`, or `inspect`/`edit_face`/`set_material`/`export` given an explicit
 *   `path` or `source`) run against a short-lived `CadCommandHandler` that is disposed immediately.
 * - Stateful calls targeting the open desktop part run copy-on-write on the active `HxonPartProject`'s source
 *   and commit any resulting `.part.hxon` update back through `HxonPartProject.applySource(...)` inside
 *   `WorkbenchHost.runSceneEdit(...)` so the 3D viewport, timeline, code editor, and Undo/Redo stack stay in sync.
 */
class DesktopCadCommandBridge implements CadCommandService {
  public function new(final host:WorkbenchHost) {}

  public function openHxon(request:CadHxonInput):Result<CadHxonSummary, CadCommandError> {
    final part = try requireActivePart();
    final staged = try withTransientHandler(null, handler -> {
      final summary = try handler.openHxon(request);
      final source = (try handler.readHxon()).source;
      return Ok(StagedCadEdit(summary, source));
    });
    _ = try commitActivePartSource(part, "Open part", staged.source);
    return Ok(staged.value);
  }

  public function validateHxon(request:CadHxonInput):Result<CadHxonValidation, CadCommandError> {
    return withTransientHandler(null, handler -> handler.validateHxon(request));
  }

  public function readHxon():Result<CadHxonSource, CadCommandError> {
    final part = try requireActivePart();
    return Ok(CadHxonSource(part.current.source));
  }

  public function saveDocument(request:SaveCadDocumentRequest):Result<ExportedFile, CadCommandError> {
    final part = try requireActivePart();
    return withTransientHandler(part.current.source, handler -> handler.saveDocument(request));
  }

  public function undo():Result<CadHxonSummary, CadCommandError> {
    return stepDocumentHistory(true);
  }

  public function redo():Result<CadHxonSummary, CadCommandError> {
    return stepDocumentHistory(false);
  }

  public function inspect(request:InspectRequest):Result<PartInspection, CadCommandError> {
    if (request.path != null || request.source != null) {
      return withTransientHandler(null, handler -> handler.inspect(request));
    }
    final part = try requireActivePart();
    return withTransientHandler(part.current.source, handler -> handler.inspect(request));
  }

  public function editHxonField(request:EditHxonFieldRequest):Result<CadHxonSummary, CadCommandError> {
    final part = try requireActivePart();
    final staged = try withTransientHandler(part.current.source, handler -> {
      final summary = try handler.editHxonField(request);
      final source = (try handler.readHxon()).source;
      return Ok(StagedCadEdit(summary, source));
    });
    _ = try commitActivePartSource(part, "Edit part field", staged.source);
    return Ok(staged.value);
  }

  public function editFace(request:EditFaceRequest):Result<EditFaceResult, CadCommandError> {
    if (request.path != null || request.source != null) {
      return withTransientHandler(null, handler -> handler.editFace(request));
    }
    final part = try requireActivePart();
    final staged = try withTransientHandler(part.current.source, handler -> {
      final result = try handler.editFace(request);
      final source = (try handler.readHxon()).source;
      return Ok(StagedCadEdit(result, source));
    });
    _ = try commitActivePartSource(part, "Edit part face", staged.source);
    return Ok(staged.value);
  }

  public function setMaterial(request:SetMaterialRequest):Result<SetMaterialResult, CadCommandError> {
    if (request.path != null || request.source != null) {
      return withTransientHandler(null, handler -> handler.setMaterial(request));
    }
    final part = try requireActivePart();
    final staged = try withTransientHandler(part.current.source, handler -> {
      final result = try handler.setMaterial(request);
      final source = (try handler.readHxon()).source;
      return Ok(StagedCadEdit(result, source));
    });
    _ = try commitActivePartSource(part, "Set part material", staged.source);
    return Ok(staged.value);
  }

  public function export(request:CadExportRequest):Result<CadExportResult, CadCommandError> {
    if (request.path != null || request.source != null) {
      return withTransientHandler(null, handler -> handler.export(request));
    }
    final part = try requireActivePart();
    return withTransientHandler(part.current.source, handler -> handler.export(request));
  }

  function stepDocumentHistory(isUndo:Bool):Result<CadHxonSummary, CadCommandError> {
    final part = try requireActivePart();
    if (host.isDocumentBlocked() || !host.canEditObjects()) {
      return Err(CadCommandError("document_locked", "Active part cannot be edited right now"));
    }
    final verb = isUndo ? "undo" : "redo";
    var stepped = false;
    var stepError:Null<String> = null;
    host.runSceneEdit(isUndo ? "Undo part edit" : "Redo part edit", () -> {
      try {
        stepped = isUndo ? host.documentSession.document.undo() : host.documentSession.document.redo();
        return stepped;
      } catch (error:Exception) {
        stepError = error.message;
        throw error;
      }
    });
    if (stepError != null) return Err(CadCommandError("recompute_failed", stepError));
    if (!stepped) return Err(CadCommandError("nothing_to_" + verb, 'There is nothing to $verb'));
    host.invalidateView();
    final liveDoc = part.current.partDocument;
    if (liveDoc != null) return Ok(CadCommandHandler.summarizeHxon(liveDoc));
    return withTransientHandler(part.current.source, handler -> {
      final doc = handler.hxonDocument;
      return doc == null ? Err(CadCommandError("no_document", "Active part has no evaluated document"))
        : Ok(CadCommandHandler.summarizeHxon(doc));
    });
  }

  function requireActivePart():Result<HxonPartProject, CadCommandError> {
    var active:Null<HxonPartProject> = null;
    try {
      active = SceneCadAdapter.existing(host.sceneSurface)?.activePart();
    } catch (_:Exception) {
      active = null;
    }
    if (active == null) {
      return Err(CadCommandError("no_document",
        "No .part.hxon document is open in the active editor tab; pass path/source or open a part"));
    }
    return Ok(active);
  }

  function commitActivePartSource(part:HxonPartProject, label:String, nextSource:String):Result<Void, CadCommandError> {
    if (host.isDocumentBlocked() || !host.canEditObjects()) {
      return Err(CadCommandError("document_locked", "Active part cannot be edited right now"));
    }
    var outcome:Result<Bool, String> = Ok(false);
    var editError:Null<String> = null;
    host.runSceneEdit(label, () -> {
      try {
        outcome = part.applySource(label, nextSource);
        return switch outcome {
          case Ok(changed): changed;
          case Err(msg):
            editError = msg;
            throw Exception(msg);
        };
      } catch (error:Exception) {
        if (editError == null) editError = error.message;
        throw error;
      }
    });
    if (editError != null) return Err(CadCommandError("recompute_failed", editError));
    return switch outcome {
      case Ok(_):
        host.invalidateView();
        Ok();
      case Err(msg):
        Err(CadCommandError("recompute_failed", msg));
    };
  }

  static function withTransientHandler<T>(source:Null<String>,
      action:(CadCommandHandler) -> Result<T, CadCommandError>):Result<T, CadCommandError> {
    final handler = CadCommandHandler(null, null, HxonDocumentSession.activePartExtensions());
    defer handler.dispose();
    if (source != null) {
      _ = try handler.openHxon(CadHxonInput(null, source));
    }
    return action(handler);
  }
}
