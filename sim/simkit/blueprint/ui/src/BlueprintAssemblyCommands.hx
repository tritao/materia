package simkit.blueprint.ui;

import app.core.ui.EditorWorkspaceLayout;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import simkit.assembly.AssemblySimModel;
import simkit.blueprint.ui.BlueprintAssemblyExporter.BlueprintExportKind;
import std.fs.Path;

/** Read-only source hooks supplying the active blueprint session and optional reusable sim model for export. */
typedef BlueprintExportSource = {
  final session:() -> Null<BlueprintAssemblySession>;
  final reusableSimModel:() -> Null<AssemblySimModel>;
}

/** Host hooks decoupling `BlueprintAssemblyCommands` from concrete editor application types. */
typedef BlueprintAssemblyCommandOptions = {
  final session:() -> Null<BlueprintAssemblySession>;
  final reusableSimModel:() -> Null<AssemblySimModel>;
  final isBlocked:() -> Bool;
  final variantModel:() -> ProjectVariantModel;
  final hasVariants:() -> Bool;
}

/** Blueprint assembly export and project-variant commands owned by `simkit.blueprint.ui`. */
class BlueprintAssemblyCommands {
  public static function register(commands:CommandRegistry, host:WorkbenchHost,
      options:BlueprintAssemblyCommandOptions):Void {
    registerExport(commands, host, {id: "assembly.export-step", label: "Export assembly STEP…", kind: Step}, options);
    registerExport(commands, host, {id: "assembly.export-stl", label: "Export assembly STL…", kind: Stl}, options);
    registerExport(commands, host, {id: "assembly.export-bom-json", label: "Export assembly BOM JSON…", kind: BomJson},
      options);
    registerExport(commands, host, {id: "assembly.export-bom-csv", label: "Export assembly BOM CSV…", kind: BomCsv},
      options);
    registerExport(commands, host, {id: "assembly.export-mjcf", label: "Export assembly MuJoCo MJCF…", kind: Mjcf},
      options);
    registerExport(commands, host,
      {id: "assembly.export-drawing-pdf", label: "Export 2D drawing PDF…", kind: DrawingPdf}, options);
    registerExport(commands, host,
      {id: "assembly.export-drawing-svg", label: "Export 2D drawing SVG…", kind: DrawingSvg}, options);
    registerExport(commands, host,
      {id: "assembly.export-drawing-dxf", label: "Export 2D drawing DXF…", kind: DrawingDxf}, options);
    registerExport(commands, host, {id: "assembly.export-bundle", label: "Export production bundle…", kind: Bundle},
      options);
    commands.register(Command("view.toggleProjectVariants", "Toggle Variants & Jobs panel", () -> {
      if (host.workspace.isOpen("project-variants")) host.workspace.close("project-variants");
      else EditorWorkspaceLayout.showPanel(host.workspace, "project-variants");
      host.invalidateView();
    }, null, null, () -> host.workspace.isOpen("project-variants")));
    commands.register(Command("project.switchVariant", "Switch project variant", () -> {
      final model = options.variantModel();
      switch model.cycleNextVariant() {
        case Ok(_):
          EditorWorkspaceLayout.showPanel(host.workspace, "project-variants");
          final nextLabel = model.snapshot().activeVariantLabel;
          host.log("Switched project variant to " + nextLabel);
        case Err(reason):
          host.reportFailure("Could not switch project variant: " + reason);
      }
      host.invalidateView();
    }, null, () -> !options.isBlocked() && options.hasVariants()));
  }

  /** Export the active ADR-006 blueprint assembly via the desktop file chooser (or sibling `exports/` fallback). */
  public static function exportBlueprint(host:WorkbenchHost, kind:BlueprintExportKind,
      source:BlueprintExportSource):Void {
    final bp = source.session();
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
        ? source.reusableSimModel() : null;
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

  static function registerExport(commands:CommandRegistry, host:WorkbenchHost,
      spec:{id:String, label:String, kind:BlueprintExportKind}, options:BlueprintAssemblyCommandOptions):Void {
    final source:BlueprintExportSource = {
      session: options.session,
      reusableSimModel: options.reusableSimModel
    };
    commands.register(Command(spec.id, spec.label, () -> exportBlueprint(host, spec.kind, source), null, () -> {
      if (options.isBlocked()) return false;
      final bp = options.session();
      if (bp == null || bp.closed || bp.assembly == null) return false;
      return host.files != null || BlueprintAssemblyExporter.defaultExportDir(bp) != null;
    }));
  }
}
