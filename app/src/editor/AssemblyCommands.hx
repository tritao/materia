package app.editor;

import app.BlueprintAssemblyExporter;
import app.BlueprintAssemblyExporter.BlueprintExportKind;
import app.MatePickTool;
import app.workbench.Workbench.WorkbenchHost;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import materia.assembly.AssemblyDefinition.AssemblyMateKind;
import std.fs.Path;

/**
 * The assembly workbench's commands: mates, each of which starts picking two faces in the perspective viewport, and the
 * extrusion library.
 */
class AssemblyCommands {
  public static function register(commands:CommandRegistry, host:WorkbenchHost):Void {
    commands.register(new Command("extrusion.mount-selected", "Mount selected extrusion accessory…", () -> {
      try {
        host.extrusionBrowser.useExisting(host.scene, host.scene.selectedId);
        host.extrusionBrowser.motedisEnabled = false;
        host.extrusionBrowser.scheduleEnabled = false;
        host.extrusionBrowser.frameEnabled = false;
        host.workspace.open("extrusions", "hierarchy");
        host.workspace.activate("extrusions");
        host.invalidateView();
      } catch (failure:Exception) host.reportFailure("Could not mount accessory: " + '$failure');
    }, null, () -> {
      if (!host.canEditObjects()) return false;
      var model = host.scene.extrusionPlacement.model(host.scene.selectedId);
      return model != null && (model.component() is machinekit.extrusion.ExtrusionAccessory);
    }));
    commands.register(new Command("extrusion.frame-edit", "Edit current extrusion frame…", () -> {
      var frame = host.session.extrusionFrameSettings();
      if (frame == null) return;
      host.extrusionBrowser.loadFrame(frame);
      host.extrusionBrowser.frameEnabled = true;
      host.extrusionBrowser.motedisEnabled = false;
      host.extrusionBrowser.scheduleEnabled = false;
      host.extrusionBrowser.mountEnabled = false;
      host.workspace.open("extrusions", "hierarchy");
      host.workspace.activate("extrusions");
      host.invalidateView();
    }, null, () -> host.canEditObjects() && host.session.extrusionFrameSettings() != null));
    commands.register(new Command("motedis.browse", "Motedis product catalog…", () -> {
      host.extrusionBrowser.motedisEnabled = true;
      host.workspace.open("extrusions", "hierarchy");
      host.workspace.activate("extrusions");
      host.invalidateView();
    }));
    commands.register(new Command("extrusion.detach", "Detach from slot", () -> {
      host.runSceneEdit("Could not detach accessory", () -> host.scene.detachExtrusion(host.scene.selectedId));
    }, null, () -> host.canEditObjects() && host.scene.extrusionPlacement.isMounted(host.scene.selectedId)));
    commands.register(new Command("extrusion.browse", "Extrusion library…", () -> {
      host.workspace.open("extrusions", "hierarchy");
      host.workspace.activate("extrusions");
      host.invalidateView();
    }));
    registerMate(commands, host, "assembly.mate-planar", "Mate faces: Planar", AssemblyMateKind.Planar);
    registerMate(commands, host, "assembly.mate-coaxial", "Mate faces: Coaxial", AssemblyMateKind.Coaxial);
    registerMate(commands, host, "assembly.mate-parallel", "Mate faces: Parallel", AssemblyMateKind.Parallel);
    registerMate(commands, host, "assembly.mate-perpendicular", "Mate faces: Perpendicular",
      AssemblyMateKind.Perpendicular);
    commands.register(new Command("assembly.check-interference", "Check interference", () -> {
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
          if (!host.canEditObjects()) false;
          else {
            final joint = host.session.assemblyMateJoint(id);
            joint != null && joint.type != null;
          }
        case NoAssembly: false;
      }
    }
    commands.register(new Command("assembly.convert-to-joint", "Make the mates a joint", () -> {
      var id = host.scene.selectedId;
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
            var joint = host.session.convertMatesToJoint(id);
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
    registerBlueprintExport(commands, host, "assembly.export-bundle", "Export production bundle…", Bundle);
  }

  /** Export the active ADR-006 blueprint assembly via the desktop file chooser (or sibling `exports/` fallback). */
  public static function exportBlueprint(host:WorkbenchHost, kind:BlueprintExportKind):Void {
    final bp = host.session.blueprintAssembly;
    if (bp == null || bp.closed || bp.assembly == null) return;

    final title = switch kind {
      case Step: "Export assembly STEP";
      case Stl: "Export assembly STL";
      case BomJson: "Export assembly BOM JSON";
      case BomCsv: "Export assembly BOM CSV";
      case Mjcf: "Export assembly MuJoCo MJCF";
      case Bundle: "Export production bundle (choose folder via target file)";
    };
    final suffix = switch kind {
      case Step: ".step";
      case Stl: ".stl";
      case BomJson: ".bom.json";
      case BomCsv: ".bom.csv";
      case Mjcf: ".mjcf.xml";
      case Bundle: ".step";
    };

    function runToPath(chosenPath:String):Void {
      final reusableSimModel = (!bp.fastPreviewActive && !bp.hasDirtyJointPreview())
        ? host.session.blueprintSimModel : null;
      switch kind {
        case Bundle:
          final dir = Path.of(chosenPath).parent()?.toString() ?? chosenPath;
          switch bp.exportProductionBundle(dir, null, reusableSimModel) {
            case Ok(bundle):
              host.clearFailure();
              host.log('Exported production bundle (${bundle.slug}): ${bundle.outputDir}');
            case Err(reason):
              host.reportFailure("Production bundle export failed: " + reason);
          }
        case Step | Stl | BomJson | BomCsv | Mjcf:
          final result = switch kind {
            case Step: bp.exportStep(chosenPath);
            case Stl: bp.exportStl(chosenPath);
            case BomJson: bp.exportBomJson(chosenPath);
            case BomCsv: bp.exportBomCsv(chosenPath);
            case Mjcf: bp.exportMjcf(chosenPath, reusableSimModel);
            case Bundle: Err("Unexpected bundle dispatch");
          };
          switch result {
            case Ok(summary):
              host.clearFailure();
              host.log('Exported ${summary.format.toUpperCase()}: ${summary.outputPath}');
            case Err(reason):
              host.reportFailure("Export failed: " + reason);
          }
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

  static function registerBlueprintExport(commands:CommandRegistry, host:WorkbenchHost, id:String, label:String,
      kind:BlueprintExportKind):Void {
    commands.register(new Command(id, label, () -> exportBlueprint(host, kind), null, () -> {
      if (host.documents.blocked()) return false;
      final bp = host.session.blueprintAssembly;
      if (bp == null || bp.closed || bp.assembly == null) return false;
      return host.files != null || BlueprintAssemblyExporter.defaultExportDir(bp) != null;
    }));
  }

  static function registerMate(commands:CommandRegistry, host:WorkbenchHost, id:String, label:String,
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
    commands.register(new Command(id, label, () -> {
      var viewport = host.perspectiveViewport;
      if (viewport == null || !available()) return;
      viewport.beginMatePick(new MatePickTool(host.session, kind));
    }, null, available));
  }
}
