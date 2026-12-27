package app.editor.commands;

import app.core.ui.EditorWorkspaceLayout;
import app.core.workbench.Workbench.WorkbenchHost;
import app.recipe.InterferenceResults;
import app.recipe.MatePickTool;
import app.workbench.WorkbenchCapabilities.EditorWorkbenchHost;
import app.workbench.WorkbenchCapabilities.ExtrusionWorkbenchHost;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import materia.assembly.AssemblyDefinition.AssemblyMateKind;
import simkit.blueprint.ui.BlueprintAssemblyExporter;
import simkit.blueprint.ui.BlueprintAssemblyExporter.BlueprintExportKind;
import std.fs.Path;

/**
 * The assembly workbench's commands: mates, each of which starts picking two faces in the perspective viewport, and the
 * extrusion library.
 */
class AssemblyCommands {
  public static function register(commands:CommandRegistry, host:WorkbenchHost):Void {
    if (!(host is EditorWorkbenchHost)) return;
    registerEditor(commands, host);
  }

  static function registerEditor(commands:CommandRegistry, host:EditorWorkbenchHost):Void {
    final extrusionHost:Null<ExtrusionWorkbenchHost> = host is ExtrusionWorkbenchHost ? host : null;
    commands.register(Command("extrusion.mount-selected", "Mount selected extrusion accessory…", () -> {
      if (extrusionHost == null) return;
      try {
        extrusionHost.extrusionBrowser.useExisting(host.scene, host.scene.selectedId);
        _ = host.catalogBrowser.select("extrusions");
        extrusionHost.extrusionBrowser.scheduleEnabled = false;
        extrusionHost.extrusionBrowser.frameEnabled = false;
        host.workspace.open("extrusions", "hierarchy");
        host.workspace.activate("extrusions");
        host.invalidateView();
      } catch (failure:Exception) host.reportFailure("Could not mount accessory: " + '$failure');
    }, null, () -> {
      if (extrusionHost == null || !host.canEditObjects()) return false;
      final model = host.scene.extrusionPlacement.model(host.scene.selectedId);
      return model != null && (model.component() is machinekit.extrusion.ExtrusionAccessory);
    }));
    commands.register(Command("extrusion.frame-edit", "Edit current extrusion frame…", () -> {
      if (extrusionHost == null) return;
      final frame = host.session.extrusionFrameSettings();
      if (frame == null) return;
      extrusionHost.extrusionBrowser.loadFrame(frame);
      extrusionHost.extrusionBrowser.frameEnabled = true;
      _ = host.catalogBrowser.select("extrusions");
      extrusionHost.extrusionBrowser.scheduleEnabled = false;
      extrusionHost.extrusionBrowser.mountEnabled = false;
      host.workspace.open("extrusions", "hierarchy");
      host.workspace.activate("extrusions");
      host.invalidateView();
    }, null, () -> extrusionHost != null && host.canEditObjects() && host.session.extrusionFrameSettings() != null));
    commands.register(Command("motedis.browse", "Motedis product catalog…", () -> {
      if (extrusionHost == null) return;
      _ = host.catalogBrowser.select("motedis");
      host.workspace.open("extrusions", "hierarchy");
      host.workspace.activate("extrusions");
      host.invalidateView();
    }));
    commands.register(Command("extrusion.detach", "Detach from slot", () -> {
      host.runSceneEdit("Could not detach accessory", () -> host.scene.detachExtrusion(host.scene.selectedId));
    }, null, () -> host.canEditObjects() && host.scene.extrusionPlacement.isMounted(host.scene.selectedId)));
    commands.register(Command("extrusion.browse", "Extrusion library…", () -> {
      _ = host.catalogBrowser.select("extrusions");
      host.workspace.open("extrusions", "hierarchy");
      host.workspace.activate("extrusions");
      host.invalidateView();
    }));
    registerMate(commands, host, "assembly.mate-planar", "Mate faces: Planar", AssemblyMateKind.Planar);
    registerMate(commands, host, "assembly.mate-coaxial", "Mate faces: Coaxial", AssemblyMateKind.Coaxial);
    registerMate(commands, host, "assembly.mate-parallel", "Mate faces: Parallel", AssemblyMateKind.Parallel);
    registerMate(commands, host, "assembly.mate-perpendicular", "Mate faces: Perpendicular",
      AssemblyMateKind.Perpendicular);
    commands.register(Command("assembly.check-interference", "Check interference", () -> {
      try host.log(InterferenceResults.summary(host.session.checkInterference()))
      catch (error:Exception) host.log("Could not check interference: " + error.message);
      host.invalidateView();
    }, null, () -> host.session.canCheckInterference() && !host.documents.blocked()));
    function canConvert():Bool {
      final id = host.scene.selectedId;
      if (id == null) return false;
      return switch host.session.assemblyAuthority() {
        case LinkedAssembly(_):
          !host.documents.blocked()
            && (host.session.prismaticCandidate(id) != null || host.session.revoluteCandidate(id) != null);
        case GeneratedAssembly:
          if (!host.canEditObjects()) {
            false;
          }
          else {
            final joint = host.session.assemblyMateJoint(id);
            joint != null && joint.type != null;
          }
        case NoAssembly: false;
      }
    }
    commands.register(Command("assembly.convert-to-joint", "Make the mates a joint", () -> {
      final id = host.scene.selectedId;
      if (id == null || !canConvert()) return;
      switch host.session.assemblyAuthority() {
        case LinkedAssembly(project):
          // A mate leaves at most one of the two motions free.
          final slide = host.session.prismaticCandidate(id);
          final mate = slide ?? host.session.revoluteCandidate(id);
          if (mate == null) return;
          final base = project.current.source;
          switch slide != null ? host.session.makePrismatic(base, mate) : host.session.makeRevolute(base, mate) {
            case Ok(_):
              host.session.placementError = null;
              host.log('Made a ${slide != null ? "prismatic" : "revolute"} joint from mate ${mate.id}');
            case Err(reason):
              host.session.rejectMateEdit(mate.id, reason);
              host.log("Could not make a joint: " + reason);
          }
          host.invalidateView();
        case GeneratedAssembly:
          try {
            final joint = host.session.convertMatesToJoint(id);
            host.log("Mates replaced by joint " + joint);
          } catch (error:Exception) {
            host.log("Could not make a joint: " + '$error');
          }
          host.documentChanged();
        case NoAssembly:
      }
    }, null, canConvert));

    registerBlueprintExport(commands, host, "assembly.export-step", "Export assembly STEP…", Step);
    registerBlueprintExport(commands, host, "assembly.export-stl", "Export assembly STL…", Stl);
    registerBlueprintExport(commands, host, "assembly.export-bom-json", "Export assembly BOM JSON…", BomJson);
    registerBlueprintExport(commands, host, "assembly.export-bom-csv", "Export assembly BOM CSV…", BomCsv);
    registerBlueprintExport(commands, host, "assembly.export-mjcf", "Export assembly MuJoCo MJCF…", Mjcf);
    registerBlueprintExport(commands, host, "assembly.export-drawing-pdf", "Export 2D drawing PDF…", DrawingPdf);
    registerBlueprintExport(commands, host, "assembly.export-drawing-svg", "Export 2D drawing SVG…", DrawingSvg);
    registerBlueprintExport(commands, host, "assembly.export-drawing-dxf", "Export 2D drawing DXF…", DrawingDxf);
    registerBlueprintExport(commands, host, "assembly.export-bundle", "Export production bundle…", Bundle);
    commands.register(Command("view.toggleProjectVariants", "Toggle Variants & Jobs panel", () -> {
      if (host.workspace.isOpen("project-variants")) host.workspace.close("project-variants");
      else EditorWorkspaceLayout.showPanel(host.workspace, "project-variants");
      host.invalidateView();
    }, null, null, () -> host.workspace.isOpen("project-variants")));
    commands.register(Command("project.switchVariant", "Switch project variant", () -> {
      switch host.designVariantModel.cycleNextVariant() {
        case Ok(_):
          EditorWorkspaceLayout.showPanel(host.workspace, "project-variants");
          final nextLabel = host.designVariantModel.snapshot().activeVariantLabel;
          host.log("Switched project variant to " + nextLabel);
        case Err(reason):
          host.reportFailure("Could not switch project variant: " + reason);
      }
      host.invalidateView();
    }, null, () -> !host.documents.blocked() && host.session.availableVariants.length > 0));
  }

  /** Export the active ADR-006 blueprint assembly via the desktop file chooser (or sibling `exports/` fallback). */
  public static function exportBlueprint(host:EditorWorkbenchHost, kind:BlueprintExportKind):Void {
    final bp = host.session.blueprintAssembly;
    if (bp == null || bp.closed || bp.assembly == null) return;

    final title = switch kind {
      case Step: "Export assembly STEP";
      case Stl: "Export assembly STL";
      case BomJson: "Export assembly BOM JSON";
      case BomCsv: "Export assembly BOM CSV";
      case Mjcf: "Export assembly MuJoCo MJCF";
      case DrawingPdf: "Export 2D engineering drawing PDF";
      case DrawingSvg: "Export 2D engineering drawing SVG";
      case DrawingDxf: "Export 2D engineering drawing DXF";
      case Bundle: "Export production bundle (choose folder via target file)";
    };
    final suffix = BlueprintAssemblyExporter.defaultSuffix(kind);

    function runToPath(chosenPath:String):Void {
      final reusableSimModel = (!bp.fastPreviewActive && !bp.hasDirtyJointPreview())
        ? host.session.blueprintSimModel : null;
      final target = kind == Bundle ? (Path.of(chosenPath).parent()?.toString() ?? chosenPath) : chosenPath;
      switch BlueprintAssemblyExporter.exportSessionKind(bp, kind, target, reusableSimModel) {
        case Ok(message):
          host.clearFailure();
          host.log(message);
        case Err(reason):
          host.reportFailure(reason);
      }
      host.invalidateView();
    }

    if (host.files == null) {
      final fallbackDir = BlueprintAssemblyExporter.defaultExportDir(bp);
      if (fallbackDir == null) {
        host.reportFailure("Export requires a file chooser or a saved assembly path.");
        host.invalidateView();
        return;
      }
      final dest = Path.of(fallbackDir).join(BlueprintAssemblyExporter.suggestedFileName(bp, suffix)).toString();
      runToPath(dest);
      return;
    }
    host.files?.chooseExport(title, BlueprintAssemblyExporter.suggestedFileName(bp, suffix), (chosenPath, error) -> {
      if (error != null) {
        host.reportFailure(error);
        host.invalidateView();
        return;
      }
      if (chosenPath == null) return;
      runToPath(chosenPath);
    });
  }

  static function registerBlueprintExport(commands:CommandRegistry, host:EditorWorkbenchHost, id:String, label:String,
      kind:BlueprintExportKind):Void {
    commands.register(Command(id, label, () -> exportBlueprint(host, kind), null, () -> {
      if (host.documents.blocked()) return false;
      final bp = host.session.blueprintAssembly;
      if (bp == null || bp.closed || bp.assembly == null) return false;
      return host.files != null || BlueprintAssemblyExporter.defaultExportDir(bp) != null;
    }));
  }

  static function registerMate(commands:CommandRegistry, host:EditorWorkbenchHost, id:String, label:String,
      kind:AssemblyMateKind):Void {
    function available():Bool {
      if (host.perspectiveViewport == null || host.documents.blocked() || host.session.activeInsertion() != null)
        return false;
      return switch host.session.assemblyAuthority() {
        case LinkedAssembly(_): kind == AssemblyMateKind.Coaxial && host.session.canSaveAssembly();
        case GeneratedAssembly: host.canEditObjects() && host.session.canMateFaces();
        case NoAssembly: false;
      }
    }
    commands.register(Command(id, label, () -> {
      final viewport = host.perspectiveViewport;
      if (viewport == null || !available()) return;
      viewport.beginMatePick(MatePickTool(host.session, kind));
    }, null, available));
  }
}
