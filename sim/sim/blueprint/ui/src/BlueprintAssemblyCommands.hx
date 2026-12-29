package materia.sim.blueprint.ui;

import app.core.ui.EditorWorkspaceLayout;
import app.core.workbench.Workbench.WorkbenchHost;
import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.component.commands.BlueprintCommandService.BlueprintJointCoordinate;
import materia.component.commands.BlueprintCommandService.BlueprintSweepMotionResult;
import materia.component.commands.BlueprintFastenerPopulator;
import materia.component.commands.BlueprintFastenerPopulator.BlueprintFastenerPlan;
import haxeon.ui.core.Command;
import haxeon.ui.core.Command.CommandContext;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.Shortcut;
import haxeon.ui.core.UiKey;
import materia.sim.blueprint.ui.BlueprintAssemblyExporter.BlueprintExportKind;
import materia.sim.blueprint.ui.BlueprintMateTool.MateKindOption;
import materia.sim.blueprint.ui.BlueprintMaterialDropper.BlueprintPaintMode;
import materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSessionSurface;
import std.fs.Path;

/** Blueprint assembly export and project-variant commands owned by `materia.sim.blueprint.ui`. */
class BlueprintAssemblyCommands {
  public static inline final EDIT_IN_CONTEXT:String = "assembly.edit-part-in-context";
  public static inline final EXIT_IN_CONTEXT:String = "assembly.exit-part-in-context";
  public static inline final POPULATE_FASTENERS:String = "assembly.populate-fasteners";
  public static inline final SWEEP_MOTION:String = "assembly.sweep-motion";
  /** Shared with the CAD workbench, whose command still answers for an open part. */
  public static inline final PAINT_BUCKET:String = "cad.tool.paint-bucket";

  public static function register(commands:CommandRegistry, host:WorkbenchHost):Void {
    registerMateCommand(commands, host, "assembly.mate-planar", "Mate faces: Planar", MateKindOption.Planar);
    registerMateCommand(commands, host, "assembly.mate-coaxial", "Mate faces: Coaxial", MateKindOption.Coaxial);
    registerMateCommand(commands, host, "assembly.mate-parallel", "Mate faces: Parallel", MateKindOption.Parallel);
    registerMateCommand(commands, host, "assembly.mate-perpendicular", "Mate faces: Perpendicular",
      MateKindOption.Perpendicular);
    registerPaintCommand(commands, host);
    registerInContextCommands(commands, host);
    registerSweepMotion(commands, host);
    registerPopulateFasteners(commands, host);
    registerExport(commands, host, "assembly.export-step", "Export assembly STEP…", Step);
    registerExport(commands, host, "assembly.export-stl", "Export assembly STL…", Stl);
    registerExport(commands, host, "assembly.export-bom-json", "Export assembly BOM JSON…", BomJson);
    registerExport(commands, host, "assembly.export-bom-csv", "Export assembly BOM CSV…", BomCsv);
    registerExport(commands, host, "assembly.export-mjcf", "Export assembly MuJoCo MJCF…", Mjcf);
    registerExport(commands, host, "assembly.export-drawing-pdf", "Export 2D drawing PDF…", DrawingPdf);
    registerExport(commands, host, "assembly.export-drawing-svg", "Export 2D drawing SVG…", DrawingSvg);
    registerExport(commands, host, "assembly.export-drawing-dxf", "Export 2D drawing DXF…", DrawingDxf);
    registerExport(commands, host, "assembly.export-bundle", "Export production bundle…", Bundle);
    commands.register(Command("view.toggleProjectVariants", "Toggle Variants & Jobs panel", () -> {
      if (host.workspace.isOpen("project-variants")) host.workspace.close("project-variants");
      else EditorWorkspaceLayout.showPanel(host.workspace, "project-variants");
      host.invalidateView();
    }, null, null, () -> host.workspace.isOpen("project-variants")));
    commands.register(Command("project.switchVariant", "Switch project variant", () -> {
      final model = AssemblyWorkbench.designVariantModel(host);
      switch model.cycleNextVariant() {
        case Ok(_):
          EditorWorkspaceLayout.showPanel(host.workspace, "project-variants");
          final nextLabel = model.snapshot().activeVariantLabel;
          host.log("Switched project variant to " + nextLabel);
        case Err(reason):
          host.reportFailure("Could not switch project variant: " + reason);
      }
      host.invalidateView();
    }, null, () -> !host.isDocumentBlocked() && hasVariants(host)));
  }

  /** Export the active ADR-006 blueprint assembly via the desktop file chooser (or sibling `exports/` fallback). */
  public static function exportBlueprint(host:WorkbenchHost, kind:BlueprintExportKind):Void {
    final bp = exportable(host);
    if (bp == null) return;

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
        ? BlueprintAssemblyController.simModelOf(host.documentSession) : null;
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

    final files = host.files;
    if (files == null) {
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
    files.chooseExport(title, BlueprintAssemblyExporter.suggestedFileName(bp, suffix), (chosenPath, error) -> {
      if (error != null) {
        host.reportFailure(error);
        host.invalidateView();
        return;
      }
      if (chosenPath == null) return;
      runToPath(chosenPath);
    });
  }

  /** The open blueprint assembly when it can be exported, or null. */
  public static function exportable(host:WorkbenchHost):Null<BlueprintAssemblySession> {
    final bp = host.documentSession.extensions.get(BlueprintAssemblySession.DOC_KEY);
    return bp == null || bp.closed || bp.assembly == null ? null : bp;
  }

  static function hasVariants(host:WorkbenchHost):Bool {
    final session = host.documentSession as? ProjectVariantSessionSurface;
    return session != null && session.availableVariants.length > 0;
  }

  static function registerMateCommand(commands:CommandRegistry, host:WorkbenchHost, id:String, label:String,
      kind:MateKindOption):Void {
    final fallback = commands.get(id);
    if (fallback != null) _ = commands.unregister(id);
    commands.register(Command(id, label, () -> {
      final bp = exportable(host);
      if (bp != null) {
        if (host.isDocumentBlocked() || host.isSimulationActive()) return;
        _ = bp.bindViewportTools(host.sceneSurface);
        bp.mateTool.activate(true);
        bp.mateTool.setMateKind(kind);
        host.invalidateView();
        return;
      }
      if (fallback != null) _ = fallback.executeContext(CommandContext());
    }, null, () -> {
      final bp = exportable(host);
      // Starting a mate would drop the part edit, so that has to be ended first.
      if (bp != null) return !host.isDocumentBlocked() && !host.isSimulationActive() && !bp.inContextEdit.active;
      return fallback != null && fallback.isEnabled(CommandContext());
    }, () -> {
      final bp = exportable(host);
      return bp != null && bp.mateTool.active && bp.mateTool.selectedKind == kind;
    }));
  }

  /** `B`, over the CAD command of the same key: two commands on one key would leave the disabled one holding it. */
  static function registerPaintCommand(commands:CommandRegistry, host:WorkbenchHost):Void {
    final fallback = commands.get(PAINT_BUCKET);
    if (fallback != null) _ = commands.unregister(PAINT_BUCKET);
    commands.register(Command(PAINT_BUCKET, "Paint material", () -> {
      final bp = exportable(host);
      if (bp == null) {
        if (fallback != null) _ = fallback.executeContext(CommandContext());
        return;
      }
      _ = BlueprintPaintMode.toggle(host.sceneSurface, bp);
      host.invalidateView();
    }, Shortcut(UiKey.B), () -> {
      final bp = exportable(host);
      if (bp == null) return fallback != null && fallback.isEnabled(CommandContext());
      return !host.isDocumentBlocked() && !host.isSimulationActive() && !bp.inContextEdit.active;
    }, () -> {
      if (exportable(host) == null) return fallback != null && fallback.isChecked(CommandContext());
      return BlueprintPaintMode.active(host.sceneSurface) != null;
    }));
  }

  static function registerInContextCommands(commands:CommandRegistry, host:WorkbenchHost):Void {
    function available():Null<BlueprintAssemblySession>
      return host.isDocumentBlocked() || host.isSimulationActive() ? null : exportable(host);
    commands.register(Command(EDIT_IN_CONTEXT, "Edit Part in Context", () -> {
      final bp = available();
      if (bp != null) editInContext(host, bp);
    }, null, () -> {
      final bp = available();
      return bp != null && !bp.inContextEdit.active
        && bp.inContextEdit.canEdit(BlueprintScene.targetId(bp, host.sceneSurface.selectedId));
    }));
    commands.register(Command(EXIT_IN_CONTEXT, "Done Editing Part", () -> {
      final bp = available();
      if (bp != null) exitInContext(host, bp, true);
    }, null, () -> available()?.inContextEdit?.active == true));
  }

  /** Edit the selected occurrence's part in place, reporting why when it cannot be. */
  public static function editInContext(host:WorkbenchHost, blueprint:BlueprintAssemblySession):Void {
    final scene = host.sceneSurface;
    final id = BlueprintScene.targetId(blueprint, scene.selectedId) ?? "";
    if (blueprint.inContextEdit.enter(id, scene) is Err(reason)) host.reportFailure(reason);
    host.invalidateView();
  }

  /** Commit or drop the in-context edit, reporting a refused commit. */
  public static function exitInContext(host:WorkbenchHost, blueprint:BlueprintAssemblySession, commit:Bool):Void {
    if (blueprint.inContextEdit.exit(commit) is Err(reason)) host.reportFailure(reason);
    host.invalidateView();
  }

  static function registerPopulateFasteners(commands:CommandRegistry, host:WorkbenchHost):Void {
    commands.register(Command(POPULATE_FASTENERS, "Populate Fasteners for Aligned Holes", () -> {
      final bp = exportable(host);
      if (bp != null) populateFasteners(host, bp);
    }, null, () -> {
      final bp = exportable(host);
      return bp != null && !host.isDocumentBlocked() && !host.isSimulationActive() && !bp.inContextEdit.active;
    }));
  }

  /** Add the screws and nuts for the assembly's aligned holes as one undo step, and log what was added. */
  public static function populateFasteners(host:WorkbenchHost,
      blueprint:BlueprintAssemblySession):Null<BlueprintFastenerPlan> {
    final assembly = blueprint.committedAssembly();
    if (assembly == null) return null;
    final solids = Map<String, CompiledBlueprint>();
    for (occurrence in assembly.resolved) {
      final solid = blueprint.committedCompiled(occurrence.id);
      if (solid != null) solids.set(occurrence.id, solid);
    }
    final planned = BlueprintFastenerPopulator.plan(blueprint.source, blueprint.registry, assembly, solids)
      .andThen(plan -> blueprint.commitCandidate(plan.updatedSource, "Populate fasteners").map(_ -> plan));
    final plan = switch planned {
      case Ok(found): found;
      case Err(reason):
        host.reportFailure("Could not populate fasteners: " + reason);
        host.invalidateView();
        return null;
    };
    host.clearFailure();
    host.log(plan.matches.length == 0
      ? 'No new fasteners: ${plan.skippedExisting} hole stack(s) already fastened'
      : 'Added ${plan.insertedOccurrences.length} fastener part(s): ${plan.summary()}');
    for (warning in plan.warnings) host.log("Fasteners: " + warning);
    host.invalidateView();
    return plan;
  }

  static function registerSweepMotion(commands:CommandRegistry, host:WorkbenchHost):Void {
    commands.register(Command(SWEEP_MOTION, "Sweep Motion & Check Clashes", () -> {
      final bp = exportable(host);
      if (bp != null) sweepMotion(host, bp);
    }, null, () -> {
      final bp = exportable(host);
      return bp != null && !host.isDocumentBlocked() && !host.isSimulationActive() && !bp.inContextEdit.active;
    }));
  }

  /** Sweep the assembly's joints, log the outcome and leave the viewport on the worst colliding pose. */
  public static function sweepMotion(host:WorkbenchHost,
      blueprint:BlueprintAssemblySession):Null<BlueprintSweepMotionResult> {
    final result = switch blueprint.parts.kinematics.sweepMotion() {
      case Ok(swept): swept;
      case Err(reason):
        host.reportFailure("Motion sweep failed: " + reason);
        host.invalidateView();
        return null;
    };
    host.clearFailure();
    for (line in describeSweep(result)) host.log(line);
    final worst = BlueprintKinematicController.worstClash(result.dynamicClashes);
    if (worst != null) {
      host.reportFailure('Motion sweep found ${result.dynamicClashes.length} colliding pair(s); showing ${worst.a} '
        + 'against ${worst.b} at ${describePose(worst.worstClashQ)}');
    }
    host.invalidateView();
    return result;
  }

  static function describeSweep(result:BlueprintSweepMotionResult):Array<String> {
    final lines = [
      'Motion sweep of ${result.assemblyName}: ${result.jointCount} joint(s), ${result.sampleCount} pose(s), '
        + '${result.dynamicClashes.length} colliding pair(s), ${result.midStrokeClashCount} only in motion'
    ];
    final envelope = result.sweptEnvelope;
    if (envelope != null)
      lines.push('Swept envelope: ${envelope.size.x} x ${envelope.size.y} x ${envelope.size.z} mm');
    for (load in result.actuatorLoads) {
      lines.push('${load.jointId}: moves ${load.movedMassKg.roundTo(3)} kg, holds ${load.staticLoad.roundTo(3)} '
        + '${load.loadUnit}, peak ${load.peakDynamicLoad.roundTo(3)} ${load.loadUnit}');
    }
    for (clash in result.dynamicClashes) {
      lines.push('Clash ${clash.a} / ${clash.b}: ${clash.maxOverlapVolumeMm3} mm3 at '
        + '${describePose(clash.worstClashQ)}' + (clash.midStrokeOnly ? " (clear at home)" : ""));
    }
    for (warning in result.warnings) lines.push("Motion sweep: " + warning);
    return lines;
  }

  static function describePose(q:Array<BlueprintJointCoordinate>):String
    return q.length == 0 ? "home" : [for (c in q) '${c.joint}=${c.value.roundTo(3)}'].join(", ");

  static function registerExport(commands:CommandRegistry, host:WorkbenchHost, id:String, label:String,
      kind:BlueprintExportKind):Void {
    commands.register(Command(id, label, () -> exportBlueprint(host, kind), null, () -> {
      if (host.isDocumentBlocked()) return false;
      final bp = exportable(host);
      return bp != null && (host.files != null || BlueprintAssemblyExporter.defaultExportDir(bp) != null);
    }));
  }
}
