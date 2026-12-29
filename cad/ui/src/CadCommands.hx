package materia.cad.ui;

import app.core.editor.viewport.ActiveViewportTool;
import app.core.editor.viewport.ViewportSectionState;
import app.core.project.BackgroundExport;
import app.core.ui.EditorWorkspaceLayout;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.Shortcut;
import haxeon.ui.core.UiKey;
import materia.cad.ui.CadFeatureEditing.CadFeatureSceneSurface;
import materia.cad.ui.CadFeatureEditing.CadSceneSurfaces;
import materia.cad.ui.CadHostService.CadHostServices;
import materia.cad.ui.HxonPartProject.CadPartSceneSurface;

/** Commands of the CAD workbench that belong to kits above CadKit. */
typedef CadCommandOptions = {
  /** Creates the document's cutting plan; without it the command stays disabled. */
  ?createCuttingPlan:() -> Void
}

/** The CAD workbench's commands: parts, features on the selected one, sheet metal and STEP files. */
class CadCommands {
  /** The step row selected in the tree (`occurrence#featureId`), or null when something else is. */
  static function selectedStep(host:WorkbenchHost):Null<String> {
    final key = host.selectedTreeKey();
    return key != null && key.startsWith("source:") ? key.removePrefix("source:") : null;
  }

  /** A file name for exporting the selected part: its own name, without what file systems refuse in one. */
  static function exportName(scene:CadFeatureSceneSurface, suffix:String):String {
    final selected = scene.sceneObject(scene.selectedId);
    var name = selected == null ? "" : selected.label;
    for (refused in ["/", "\\", ":", "*", "?", "\"", "<", ">", "|"]) name = name.replace(refused, "-");
    name = name.trim();
    return (name == "" ? "CAD part" : name) + suffix;
  }

  /** The commands that draw on a part's faces in place, and the one that continues in the Sketch workbench. */
  public static function drawIds():Array<String> {
    final ids = [for (tool in ModelessFaceSketchController.tools()) "cad.draw." + tool.name];
    ids.push("cad.draw.edit-in-sketcher");
    return ids;
  }

  static inline final FRAME:String = "scene.frame-selected";

  /**
   * Direct-modeling commands: P push/pull, F face offset, T tape measure, Q protractor, B paint bucket, face lettering,
   * and clearing the guides.
   */
  public static function directIds():Array<String> return [
    "cad.direct.push-pull",
    "cad.direct.face-offset",
    "cad.direct.stretch-face",
    "cad.direct.delete-face",
    "cad.direct.full-round-fillet",
    "cad.tool.tape-measure",
    "cad.tool.protractor",
    "cad.tool.protractor-datum-plane",
    "cad.direct.emboss-text",
    "cad.tool.paint-bucket",
    "cad.tool.drop-datum-plane",
    "cad.tool.clear-guides"
  ];

  static function registerDirect(commands:CommandRegistry, host:WorkbenchHost):Void {
    function scene():Null<CadPartSceneSurface> return CadSceneSurfaces.of(host.sceneSurface);
    function editable():Bool return !host.isDocumentBlocked() && !host.isSimulationActive();
    function facePicked():Bool return editable() && scene()?.activePart()?.flatFacePicked == true;
    function tape():Null<PartTapeMeasureTool> {
      final target = scene();
      return target == null ? null : PartTapeMeasureTool.existing(target);
    }
    function protractor():Null<PartProtractorTool> {
      final target = scene();
      return target == null ? null : PartProtractorTool.existing(target);
    }
    function dropper():Null<PartMaterialDropper> {
      final target = scene();
      return target == null ? null : PartMaterialDropper.existing(target);
    }
    function canUseTool():Bool {
      final part = scene()?.activePart();
      return part != null && editable() && !part.editingFeature && !part.rolledBack && part.hasSolid;
    }
    commands.register(Command("cad.direct.push-pull", "Push/Pull face", () -> {
      final target = scene();
      if (target == null) return;
      _ = ActiveViewportTool.of(target).cancelActive();
      _ = target.activePart()?.beginPushPull();
      host.invalidateView();
    }, Shortcut(UiKey.P), facePicked));
    // F also frames the selection. A disabled command would keep the key from it, so this one passes the key on.
    commands.register(Command("cad.direct.face-offset", "Offset face outline", () -> {
      final target = scene();
      if (target == null || !facePicked()) {
        _ = host.commands.execute(FRAME);
        return;
      }
      _ = ActiveViewportTool.of(target).cancelActive();
      _ = target.activePart()?.beginFaceOffset();
      host.invalidateView();
    }, Shortcut(UiKey.F), () -> facePicked() || host.commands.get(FRAME)?.isEnabled() == true));
    function faceEdit(id:String, label:String, run:(HxonPartProject) -> Bool, enabled:(HxonPartProject) -> Bool):Void {
      commands.register(Command(id, label, () -> {
        final target = scene();
        final part = target?.activePart();
        if (target == null || part == null) return;
        _ = ActiveViewportTool.of(target).cancelActive();
        _ = run(part);
        host.invalidateView();
      }, null, () -> {
        final part = scene()?.activePart();
        return part != null && editable() && enabled(part);
      }));
    }
    faceEdit("cad.direct.stretch-face", "Stretch face", part -> part.beginStretchFace(), part -> part.flatFacePicked);
    faceEdit("cad.direct.delete-face", "Delete face", part -> part.deleteFace(), part -> part.solidFacePicked);
    faceEdit("cad.direct.full-round-fillet", "Full-round fillet", part -> part.fullRoundFillet(),
      part -> part.fullRoundPicked);
    commands.register(Command("cad.tool.tape-measure", "Tape measure", () -> {
      final target = scene();
      if (target == null) return;
      if (!ActiveViewportTool.of(target).deactivateIf(CadViewportTools.TAPE)) {
        CadViewportTools.claimTape(target);
        _ = PartTapeMeasureTool.of(target)?.begin();
      }
      host.invalidateView();
    }, Shortcut(UiKey.T), () -> canUseTool() && scene()?.activePart()?.sheetFlatView == false,
      () -> tape()?.active == true));
    faceEdit("cad.direct.emboss-text", "Emboss / engrave text", part -> part.beginEmbossText(),
      part -> part.flatFacePicked && part.hasSolid);
    commands.register(Command("cad.tool.protractor", "Protractor", () -> {
      final target = scene();
      if (target == null) return;
      if (!ActiveViewportTool.of(target).deactivateIf(CadViewportTools.PROTRACTOR)) {
        CadViewportTools.claimProtractor(target);
        _ = PartProtractorTool.of(target)?.begin();
      }
      host.invalidateView();
    }, Shortcut(UiKey.Q), () -> canUseTool() && scene()?.activePart()?.sheetFlatView == false,
      () -> protractor()?.active == true));
    commands.register(Command("cad.tool.protractor-datum-plane", "Angled datum plane", () -> {
      if (protractor()?.commitDatumPlane() is Err(reason)) host.reportFailure(reason);
      host.invalidateView();
    }, null, () -> editable() && protractor()?.canCommitDatumPlane() == true));
    commands.register(Command("cad.tool.paint-bucket", "Paint material", () -> {
      final target = scene();
      if (target == null) return;
      if (!ActiveViewportTool.of(target).deactivateIf(CadViewportTools.PAINT)) {
        CadViewportTools.claimPaint(target);
        _ = PartMaterialDropper.of(target)?.begin(host.extensions.get(CadHostServices.HOST)?.customMaterials());
      }
      host.invalidateView();
    }, Shortcut(UiKey.B), canUseTool, () -> dropper()?.active == true));
    commands.register(Command("cad.tool.drop-datum-plane", "Drop datum plane", () -> {
      if (tape()?.commitGuideDatumPlane() is Err(reason)) host.reportFailure(reason);
      host.invalidateView();
    }, null, () -> editable() && tape()?.canCommitDatumPlane() == true));
    commands.register(Command("cad.tool.clear-guides", "Clear guides", () -> {
      tape()?.clearGuides();
      protractor()?.clearGuides();
      host.invalidateView();
    }, null, () -> (tape()?.guides?.length ?? 0) + (protractor()?.guides?.length ?? 0) > 0));
  }

  /** Section plane and X-ray: how the scene is shown, for parts and assemblies alike. */
  public static function viewIds():Array<String> return [
    "view.toggle-section-plane",
    "view.flip-section-plane",
    "view.create-drawing-section",
    "view.toggle-xray"
  ];

  static function registerView(commands:CommandRegistry, host:WorkbenchHost):Void {
    function section():Null<ViewportSectionState> return ViewportSectionState.existing(host.sceneSurface);
    function cutting():Bool return section()?.sectionActive == true;
    commands.register(Command("view.toggle-section-plane", "Section plane", () -> {
      final tool = SectionPlaneTool.of(host.sceneSurface);
      if (!tool.toggle()) host.reportFailure(tool.message);
      host.invalidateView();
    }, null, () -> !host.isDocumentBlocked(), cutting));
    commands.register(Command("view.flip-section-plane", "Flip section side", () -> {
      SectionPlaneTool.of(host.sceneSurface).flip();
      host.invalidateView();
    }, null, cutting));
    commands.register(Command("view.create-drawing-section", "Create drawing section view", () -> {
      final state = ViewportSectionState.of(host.sceneSurface);
      switch SectionPlaneTool.toDrawingSectionViewInput(state) {
        case Ok(input):
          switch MechanicalDrawingSession.of(host).addLiveSectionView(input) {
            case Ok(): EditorWorkspaceLayout.showPanel(host.workspace, "drawing");
            case Err(reason): host.reportFailure(reason);
          }
        case Err(reason):
          host.reportFailure(reason);
      }
      host.invalidateView();
    }, null, () -> cutting() && !host.isDocumentBlocked()));
    commands.register(Command("view.toggle-xray", "X-Ray", () -> {
      _ = ViewportSectionState.of(host.sceneSurface).toggleXray();
      host.invalidateView();
    }, Shortcut(UiKey.K), null, () -> section()?.xrayEnabled == true));
  }

  static function registerDrawing(commands:CommandRegistry, host:WorkbenchHost):Void {
    // Reading does not make a controller: enabled states are asked for in every frame, for every scene.
    function scene():Null<CadPartSceneSurface> return CadSceneSurfaces.of(host.sceneSurface);
    function current():Null<ModelessFaceSketchController>
      return scene()?.extensions?.get(ModelessFaceSketchController.KEY);
    function editable():Bool return !host.isDocumentBlocked() && !host.isSimulationActive();
    for (tool in ModelessFaceSketchController.tools()) {
      final name = tool.name;
      commands.register(Command("cad.draw." + name, "Draw " + tool.label.toLowerCase() + " on face", () -> {
        final target = scene();
        if (target == null) return;
        CadViewportTools.claimFaceSketch(target);
        _ = ModelessFaceSketchController.of(target)?.begin(name);
        host.invalidateView();
      }, Shortcut(tool.key), () -> {
        final part = scene()?.activePart();
        return part != null && editable() && !part.editingFeature && !part.rolledBack && !part.sheetFlatView
          && part.hasSolid;
      }, () -> current()?.tool == name));
    }
    commands.register(Command("cad.draw.edit-in-sketcher", "Edit in Sketcher", () -> {
      _ = current()?.promoteToFullSketch();
      host.invalidateView();
    }, null, () -> editable() && current()?.canPromote() == true));
  }

  public static function register(commands:CommandRegistry, host:WorkbenchHost, ?options:CadCommandOptions):Void {
    // Asked again each time: a new document replaces the scene and keeps the commands.
    function cadScene():Null<CadFeatureSceneSurface> return CadSceneSurfaces.of(host.sceneSurface) as? CadFeatureSceneSurface;
    if (cadScene() == null) return;
    registerDrawing(commands, host);
    registerDirect(commands, host);
    registerView(commands, host);
    /** Whether `scene` is still the open one: its document may be replaced while a file is being chosen. */
    function stillOpen(scene:CadFeatureSceneSurface):Bool {
      if (cadScene() == scene) return true;
      host.reportFailure("Nothing exported: the document changed while the file was being chosen");
      return false;
    }
    final createCuttingPlan = options?.createCuttingPlan;

    function canExportAssembly():Bool
      return host.extensions.get(CadHostServices.HOST)?.canExportAssemblyStep() == true;

    commands.register(Command("scene.create-part", "Add empty CAD part", () -> {
      host.runSceneEdit("Could not add CAD part", () -> cadScene()?.createCadPart() == true);
    }, null, () -> host.canEditObjects() && cadScene()?.canCreate() == true));
    commands.register(Command("scene.create-plate", "Add mounting plate", () -> {
      host.runSceneEdit("Could not add mounting plate", () -> cadScene()?.createMountingPlate() == true);
    }, null, () -> host.canEditObjects() && cadScene()?.canCreate() == true));
    commands.register(Command("scene.create-bracket", "Add L bracket", () -> {
      host.runSceneEdit("Could not add L bracket", () -> cadScene()?.createBracket() == true);
    }, null, () -> host.canEditObjects() && cadScene()?.canCreate() == true));
    commands.register(Command("scene.import-step", "Import STEP part", () -> {
      final chooser = host.files;
      if (chooser == null) return;
      chooser.chooseImport("Import STEP part", (path, error) -> {
        if (error != null) {
          host.reportFailure(error);
          return;
        }
        if (path == null) return;
        try {
          final scene = cadScene();
          if (scene == null) return;
          _ = scene.importStep(path);
          host.clearFailure();
          host.log("Imported STEP part: " + path);
        } catch (failure:Exception) {
          host.reportFailure("STEP import failed: " + '$failure');
        }
      });
    }, null, () -> host.canEditObjects() && host.files != null && cadScene()?.canCreate() == true));
    commands.register(Command("scene.export-step", "Export STEP", () -> {
      if (canExportAssembly()) {
        host.extensions.get(CadHostServices.HOST)?.exportAssemblyStep();
        return;
      }
      final chooser = host.files;
      final scene = cadScene();
      if (chooser == null || scene == null) return;
      chooser.chooseExport("Export selected CAD part", exportName(scene, ".step"), (path, error) -> {
        if (error != null) {
          host.reportFailure(error);
          return;
        }
        if (path == null || !stillOpen(scene)) return;
        try {
          scene.exportSelectedCad(path);
          host.clearFailure();
          host.log("Exported STEP: " + path);
        } catch (failure:Exception) {
          host.reportFailure("STEP export failed: " + '$failure');
        }
      });
    }, null, () -> {
      if (host.isDocumentBlocked() || host.files == null) return false;
      if (canExportAssembly()) return true;
      final scene = cadScene();
      if (scene == null) return false;
      final selected = scene.sceneObject(scene.selectedId);
      return selected != null && scene.isCadPart(selected.id);
    }));
    commands.register(Command("scene.create-extrusion", "Extrude selected sketch", () -> {
      host.runSceneEdit("Could not create extrusion", () -> cadScene()?.createExtrusion() == true);
    }, null, () -> host.canEditObjects() && cadScene()?.canCreateExtrusion() == true));
    commands.register(Command("scene.add-face-hole", "Add hole on selected face", () -> {
      host.runSceneEdit("Could not add hole", () -> cadScene()?.addHoleOnSelectedFace() == true);
    }, null, () -> host.canEditObjects() && cadScene()?.canAddHoleOnSelectedFace() == true));
    commands.register(Command("scene.create-pocket", "Pocket selected face sketch", () -> {
      host.runSceneEdit("Could not create pocket", () -> cadScene()?.createPocket() == true);
    }, null, () -> host.canEditObjects() && cadScene()?.canCreatePocket() == true));
    commands.register(Command("scene.create-vertical-fillet", "Fillet vertical edges", () -> {
      host.runSceneEdit("Could not fillet vertical edges", () -> cadScene()?.createVerticalFillet() == true);
    }, null, () -> host.canEditObjects() && cadScene()?.canCreateVerticalFillet() == true));
    commands.register(Command("scene.create-sheet-base", "Create sheet base", () -> {
      final materials = host.extensions.get(CadHostServices.HOST)?.customMaterials();
      host.runSceneEdit("Could not create sheet base", () -> {
        final scene = cadScene();
        return scene != null && CadFeatureEditing.createSheetBase(scene, scene.sheetAuthoring.stock(materials));
      });
    }, null, () -> {
      final scene = cadScene();
      return scene != null && host.canEditObjects() && CadFeatureEditing.canCreateSheetBase(scene);
    }));
    commands.register(Command("scene.create-sheet-flange", "Create edge flange", () -> {
      host.runSceneEdit("Could not create sheet flange", () -> {
        final scene = cadScene();
        if (scene == null) return false;
        final input = scene.sheetAuthoring;
        return CadFeatureEditing.createSheetFlange(scene, input.flangeLength(), input.flangeAngle(),
          input.flangeRadius());
      });
    }, null, () -> {
      final scene = cadScene();
      return scene != null && host.canEditObjects() && CadFeatureEditing.canCreateSheetFlange(scene);
    }));
    final flatExports = BackgroundExport();
    function canExportFlat():Bool {
      final scene = cadScene();
      if (scene == null || host.files == null || flatExports.running) return false;
      return scene.activePart()?.isSheetPart == true || CadFeatureEditing.selectedSheetFeature(scene) != null;
    }
    function runFlatExport(extension:String):Void {
      final chooser = host.files;
      final scene = cadScene();
      if (chooser == null || scene == null) return;
      chooser.chooseExport("Export flat pattern", exportName(scene, " flat pattern." + extension),
        (path, error) -> {
          if (error != null) {
            host.reportFailure(error);
            return;
          }
          if (path == null || flatExports.running || !stillOpen(scene)) return;
          try {
            // The pattern comes from the live part, so it is read here. The worker gets a drawing of its own.
            final drawing = CadFeatureEditing.selectedSheetDrawing(scene);
            flatExports.run(chooser.host.events, "Exporting flat " + extension.toUpperCase() + "…",
              () -> CadFeatureEditing.saveDrawing(drawing, path, extension == "svg"), result -> switch result {
                case Ok():
                  host.clearFailure();
                  host.log("Exported flat " + extension.toUpperCase() + ": " + path);
                case Err(reason):
                  host.reportFailure("Flat export failed: " + reason);
              });
          } catch (failure:Exception) {
            host.reportFailure("Flat export failed: " + '$failure');
          }
        });
    }
    for (format in ["dxf", "svg"]) {
      final extension = format;
      commands.register(Command("scene.export-sheet-" + extension,
        "Export flat " + extension.toUpperCase(), () -> runFlatExport(extension), null, canExportFlat));
    }
    commands.register(Command("cad.export-flat-dxf", "Export Flat Pattern DXF…",
      () -> runFlatExport("dxf"), null, canExportFlat));
    function sheetFlatView(scene:CadFeatureSceneSurface):Bool {
      final part = scene.activePart();
      return part != null ? part.sheetFlatView
        : scene.isCadPart(scene.selectedId) && scene.cadSession(scene.selectedId).sheetFlatView;
    }
    commands.register(Command("cad.toggle-flat-pattern", "Flat Pattern", () -> {
      final scene = cadScene();
      if (scene == null) return;
      try {
        CadFeatureEditing.setSelectedSheetFlatView(scene, !sheetFlatView(scene));
        host.clearFailure();
      } catch (failure:Exception) {
        host.reportFailure("Could not switch the flat pattern view: " + failure.message);
      }
      host.invalidateView();
    }, null, () -> {
      final scene = cadScene();
      if (scene == null || host.isDocumentBlocked()) return false;
      final part = scene.activePart();
      return part != null ? part.isSheetPart && !part.editingFeature && !part.rolledBack
        : CadFeatureEditing.selectedSheetFeature(scene) != null;
    }, () -> {
      final scene = cadScene();
      return scene != null && sheetFlatView(scene);
    }));
    commands.register(Command("sheet.create-plan", "Create cutting plan", () -> {
      if (createCuttingPlan != null) createCuttingPlan();
    }, null, () -> createCuttingPlan != null && !host.isDocumentBlocked()));
    commands.register(Command("scene.roll-back-to-feature", "Roll back to selected feature", () -> {
      host.runSceneEdit("Could not roll back", () -> {
        final scene = cadScene();
        if (scene == null) return false;
        final step = selectedStep(host);
        return (step != null && scene.canRollBackToStep(step)) ? scene.rollBackToStep(step)
          : scene.rollBackToSelectedFeature();
      });
    }, null, () -> {
      final scene = cadScene();
      if (scene == null) return false;
      final step = selectedStep(host);
      return (step != null && scene.canRollBackToStep(step)) || scene.canRollBackToSelectedFeature();
    }));
    commands.register(Command("scene.roll-forward", "Roll forward to the end", () -> {
      host.runSceneEdit("Could not roll forward", () -> {
        final scene = cadScene();
        if (scene == null) return false;
        return scene.isHistoryRolledBack(scene.selectedId) ? scene.rollHistoryForward(scene.selectedId)
          : scene.rollForward();
      });
    }, null, () -> {
      final scene = cadScene();
      return scene != null && (scene.isHistoryRolledBack(scene.selectedId) || scene.canRollForward());
    }));
  }
}
