package app.editor.cad;

import app.Main.ReferenceEditorApp;
import app.bim.SheetSettings.BackgroundExport;
import app.blueprint.BlueprintAssemblyExporter;
import app.blueprint.BlueprintAssemblyExporter.BlueprintExportKind;
import app.drawing.PaperSheetCanvas;
import app.editor.cad.MechanicalDrawingSession.DrawingTool;
import app.ui.ViewportAnnotations;
import drawingkit.SheetPdf;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.View;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;

/**
 * Interactive 2D Mechanical Engineering Drawing dock panel (`"drawing"`).
 *
 * Delegates paper-sheet rendering, zoom/pan, and magnetic viewport dragging to the shared
 * `PaperSheetCanvas`, while adding multi-view toggles, off-thread projection & export,
 * BOM callout balloons, ISO 1101 GD&T frames, linear dimensions, undo/redo, and `.drawing.hxon` persistence.
 */
class MechanicalDrawingPanel {
  static final exports = new BackgroundExport();

  /**
   * Per-frame presentation hook for the `"drawing"` dock.
   * Skips all extraction and HLR projection work while the dock is closed/hidden or while a live
   * 60fps Manifold parameter preview drag is in progress; refreshes automatically on committed edits
   * or as soon as the dock becomes visible.
   */
  public static function update(app:ReferenceEditorApp):Void {
    final visible = ViewportAnnotations.panelVisible(app.workspace.root, "drawing");
    final bp = app.session.blueprintAssembly;
    if (!visible) {
      app.drawingSession.clearIfBlueprintInactive(bp);
      return;
    }
    if (bp != null && !bp.closed && !bp.fastPreviewActive && !app.drawingSession.projecting
      && !app.drawingSession.isBlueprintUpToDate(bp)) {
      _ = app.drawingSession.syncForDock(true, app.scene, bp, app.files?.host?.scheduler, () -> app.invalidateView());
    }
  }

  public static function build(app:ReferenceEditorApp, context:BuildContext):View {
    final drawing = app.drawingSession;
    final _rev = drawing.revision;
    final bp = app.session.blueprintAssembly;
    final activeBp = (bp != null && !bp.closed) ? bp : null;
    // Observe only committed drawingRevision (never 60fps parameterPreviewRevision / jointPreviewRevision).
    final _bpDrawingRev = activeBp != null ? activeBp.drawingRevision : 0;
    final tokens = context.theme.tokens;
    final toolbarStyle = new LayoutStyle {
      width = LayoutAxis.grow(),
      padding = new Insets(8.0, 6.0, 8.0, 6.0),
      childGap = 6.0,
      rowGap = 4.0,
      wrapMode = LayoutWrapMode.Wrap
    };

    function pill(key:String, label:String, active:Bool, onClick:() -> Void, enabled:Bool = true):Keyed {
      return new Keyed(key, new Button(label, null, () -> {
        onClick();
        app.invalidateView();
      }, enabled, active ? ButtonVariant.Primary : ButtonVariant.Secondary));
    }

    final viewRow = new Row([pill("v-front", "Front", drawing.includeFront, () -> drawing.toggleView("front")),
      pill("v-top", "Top", drawing.includeTop, () -> drawing.toggleView("top")),
      pill("v-right", "Right", drawing.includeRight, () -> drawing.toggleView("right")),
      pill("v-iso", "Iso", drawing.includeIso, () -> drawing.toggleView("iso")),
      pill("v-sec", "Section", drawing.includeSection, () -> drawing.toggleView("section")),
      pill("sec-x", "Sec X", drawing.sectionAxis == 0, () -> drawing.setSectionAxis(0), drawing.includeSection),
      pill("sec-y", "Sec Y", drawing.sectionAxis == 1, () -> drawing.setSectionAxis(1), drawing.includeSection),
      pill("sec-z", "Sec Z", drawing.sectionAxis == 2, () -> drawing.setSectionAxis(2), drawing.includeSection),
      pill("opt-hid", "Hidden", drawing.showHiddenLines, () -> drawing.toggleOption("hidden")),
      pill("opt-dim", "Auto dims", drawing.showDimensions, () -> drawing.toggleOption("dims")),
      pill("opt-bom", "BOM", drawing.showBom, () -> drawing.toggleOption("bom")),
      pill("opt-bal", "Auto balloons", drawing.showBalloons, () -> drawing.toggleOption("balloons")),
      pill("act-undo", "Undo", false, () -> drawing.undo(), drawing.canUndo),
      pill("act-redo", "Redo", false, () -> drawing.redo(), drawing.canRedo),
      pill("act-refresh", "Refresh", false, () -> {
        _ = drawing.refresh(app.scene, activeBp);
      })], toolbarStyle);

    final formatRow = new Row([pill("fmt-a4", "A4", drawing.format == "A4", () -> drawing.setFormat("A4")),
      pill("fmt-a3", "A3", drawing.format == "A3", () -> drawing.setFormat("A3")),
      pill("fmt-a2", "A2", drawing.format == "A2", () -> drawing.setFormat("A2")),
      pill("fmt-port", drawing.portrait ? "Portrait" : "Landscape", drawing.portrait, () -> drawing.togglePortrait()),
      pill("sc-auto", "Auto", drawing.scaleFactor <= 0.0, () -> drawing.setScaleFactor(0.0)),
      pill("sc-1", "1:1", Math.abs(drawing.scaleFactor - 1.0) < 1e-4, () -> drawing.setScaleFactor(1.0)),
      pill("sc-2", "1:2", Math.abs(drawing.scaleFactor - 0.5) < 1e-4, () -> drawing.setScaleFactor(0.5)),
      pill("sc-5", "1:5", Math.abs(drawing.scaleFactor - 0.2) < 1e-4, () -> drawing.setScaleFactor(0.2)),
      pill("t-sel", "Move", drawing.activeTool == DrawingTool.Select, () -> {
        drawing.pendingDimStart = null;
        drawing.setTool(DrawingTool.Select);
      }),
        pill("t-bal", "+ Balloon", drawing.activeTool == DrawingTool.Balloon, () -> {
      drawing.pendingDimStart = null;
      drawing.setTool(DrawingTool.Balloon);
    }),
      pill("t-gdt", "+ GD&T", drawing.activeTool == DrawingTool.Gdt, () -> {
      drawing.pendingDimStart = null;
      drawing.setTool(DrawingTool.Gdt);
    }),
      pill("t-dim", "+ Dim", drawing.activeTool == DrawingTool.LinearDimension, () -> {
      drawing.pendingDimStart = null;
      drawing.setTool(DrawingTool.LinearDimension);
    }),
      pill("t-dia", "+ Ø Dim", drawing.activeTool == DrawingTool.Diameter, () -> {
      drawing.pendingDimStart = null;
      drawing.setTool(DrawingTool.Diameter);
    }),
      pill("t-det", "+ Detail", drawing.activeTool == DrawingTool.DetailView, () -> {
      drawing.pendingDimStart = null;
      drawing.setTool(DrawingTool.DetailView);
    }),
      pill("gdt-sym", 'GD&T ${drawing.gdtSymbol}', false, () -> drawing.cycleGdtSymbol()),
      pill("gdt-tol", drawing.gdtTolerance, false, () -> drawing.cycleGdtTolerance()),
      pill("gdt-dat", 'Datum ${drawing.gdtDatumA}', false, () -> drawing.cycleGdtDatum()),
      pill("t-clr", "Clear notes", false, () -> drawing.clearAnnotations()),
      pill("hxon-save", "Save .hxon", false, () -> saveDrawingHxon(app)),
      pill("hxon-load", "Load .hxon", false, () -> loadDrawingHxon(app)),
      pill("exp-pdf", "Export PDF", false, () -> exportDrawing(app, "pdf")),
      pill("exp-pack", "Export Pack PDF", false, () -> exportDrawingPack(app)),
      pill("exp-svg", "Export SVG", false, () -> exportDrawing(app, "svg")),
      pill("exp-dxf", "Export DXF", false, () -> exportDrawing(app, "dxf"))], toolbarStyle);

    final fieldStyle = new LayoutStyle {width = LayoutAxis.fixed(92.0)};
    final titleRowItems:Array<Keyed> = [new Keyed("tb-lbl", new Text("Title block:", null, tokens.textSecondary)),
      new Keyed("tb-num", new TextField(drawing.sheetNumber, v -> {
        drawing.setTitleBlock(v, null, null, null);
        app.invalidateView();
      }, fieldStyle, "Sheet number", placeholder: "Sheet #")),
        new Keyed("tb-drawn", new TextField(drawing.drawnBy, v -> {
      drawing.setTitleBlock(null, v, null, null);
      app.invalidateView();
    }, fieldStyle, "Drawn by", placeholder: "Drawn by")),
      new Keyed("tb-chk", new TextField(drawing.checkedBy, v -> {
      drawing.setTitleBlock(null, null, v, null);
      app.invalidateView();
    }, fieldStyle, "Checked by", placeholder: "Checked by")),
      new Keyed("tb-rev", new TextField(drawing.revisionCode, v -> {
      drawing.setTitleBlock(null, null, null, v);
      app.invalidateView();
    }, new LayoutStyle {width = LayoutAxis.fixed(52.0)}, "Revision", placeholder: "Rev"))];
    if (activeBp != null) {
      final exploded = activeBp.explodeFactor > 0.01;
      titleRowItems.push(pill("tb-exp", exploded ? "Unexplode" : "Explode Iso", exploded, () -> {
        activeBp.setExplodeFactor(exploded ? 0.0 : 0.75);
      }));
    }
    final titleRow = new Row(titleRowItems, toolbarStyle);

    final rootStyle = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow(), childGap = 0.0};
    final scheduler = app.files?.host?.scheduler;
    final sheetResult = drawing.syncForDock(true, app.scene, activeBp, scheduler, () -> app.invalidateView())
      ?? Err("Open a .part.hxon part or .assembly.hxon assembly to generate a 2D engineering drawing.");
    final statusMsg = exports.label != "" ? exports.label : (drawing.projecting ? "Updating 2D projection…" : "");
    final hint = switch drawing.activeTool {
      case Select: "Drag views to arrange · Scroll to zoom · Middle-drag to pan";
      case Balloon: "Click on a view to place a numbered BOM callout balloon · Esc to cancel";
      case Gdt: 'Click to place GD&T frame [${drawing.gdtSymbol} ${drawing.gdtTolerance} | ${drawing.gdtDatumA}] · Esc to cancel';
      case LinearDimension: drawing.pendingDimStart == null
        ? "Click first projected point for associative linear dimension · Esc to cancel"
        : "Click second projected point to finish associative dimension · Esc to cancel";
      case Diameter: "Click near a hole or circular arc to place an associative Ø diameter callout · Esc to cancel";
      case DetailView: "Click inside any view to create a magnified circular Detail View · Esc to cancel";
    };

    final body:Keyed = switch sheetResult {
      case Ok(sheet):
        new Keyed("canvas", new PaperSheetCanvas(sheet, drawing.camera, {rootKey: "mech-sheet",
          accessibilityLabel: "Mechanical 2D engineering drawing sheet",
          footerHeight: 28.0,
          marginPx: 16.0,
          selectedViewportId: drawing.selectedViewportId,
          snapEnabled: true,
          dragEnabled: drawing.activeTool == DrawingTool.Select,
          footerMessage: statusMsg,
          footerIsError: false,
          defaultHint: hint,
          onSelectViewport: v -> {
            drawing.selectedViewportId = v?.id ?? "";
            app.invalidateView();
          },
            onMoveViewport: (v, dx, dy) -> {
          drawing.moveViewport(v.id, dx, dy);
          app.invalidateView();
        },
          resolveHoverSnap: (paperX, paperY) -> drawing.resolveSnapReticle(paperX, paperY),
          onToolPointerDown: (paperX, paperY) -> {
          switch drawing.activeTool {
            case Balloon:
              final item = '${drawing.balloons.length + 1}';
              _ = drawing.addBalloon(item, paperX + 12.0, Math.max(12.0, paperY - 10.0), paperX, paperY);
              app.invalidateView();
            case Gdt:
              _ = drawing.addGdtFrame(paperX + 10.0, Math.max(12.0, paperY - 10.0), paperX, paperY);
              app.invalidateView();
            case LinearDimension:
              final first = drawing.pendingDimStart;
              if (first == null) {
                drawing.pendingDimStart = {x: paperX, y: paperY};
              } else {
                drawing.pendingDimStart = null;
                _ = drawing.addSnappedLinearDimension(first.x, first.y, paperX, paperY);
              }
              app.invalidateView();
            case Diameter:
              _ = drawing.addDiameterCalloutAt(paperX, paperY, true);
              app.invalidateView();
            case DetailView:
              _ = drawing.addDetailViewAt(paperX, paperY);
              app.invalidateView();
            case Select:
          }
        },
          onEscape: _ -> {
          drawing.pendingDimStart = null;
          drawing.setTool(DrawingTool.Select);
          app.invalidateView();
        }
        }));
      case Err(reason):
        new Keyed("empty", new Text(reason, null, tokens.textSecondary));
    };

    return new Column([
      new Keyed("views", viewRow),
      new Keyed("format", formatRow),
      new Keyed("title-block", titleRow),
      body
    ], rootStyle);
  }

  static function exportDrawingPack(app:ReferenceEditorApp):Void {
    final chooser = app.files;
    if (chooser == null || exports.running) return;
    final drawing = app.drawingSession;
    chooser.chooseExport("Export Multi-Sheet Drawing Pack (PDF)", drawing.sheetNumber + "-pack.pdf", (path, error) -> {
      if (error != null) {
        app.reportFailure(error);
        return;
      }
      if (path == null) return;
      final pages = switch drawing.composePack(app.scene, app.session.blueprintAssembly) {
        case Ok(p): p;
        case Err(reason):
          app.reportFailure("Drawing pack export failed: " + reason);
          return;
      };
      final startRevision = drawing.revision;
      exports.runOn(chooser.host.scheduler, 'Exporting ${pages.length}-sheet PDF…',
        () -> SheetPdf.write(pages, path),
        result -> {
          switch result {
            case Ok():
              app.clearFailure();
              app.log(BackgroundExport.saved(path, drawing.revision != startRevision));
            case Err(reason):
              app.reportFailure("Drawing pack export failed: " + reason);
          }
          app.invalidateView();
        });
    });
  }

  static function saveDrawingHxon(app:ReferenceEditorApp):Void {
    final chooser = app.files;
    if (chooser == null) return;
    final drawing = app.drawingSession;
    chooser.chooseExport("Save 2D Drawing (.drawing.hxon)", drawing.sheetNumber + ".drawing.hxon", (path, error) -> {
      if (error != null) {
        app.reportFailure(error);
        return;
      }
      if (path == null) return;
      switch drawing.saveHxonFile(path) {
        case Ok():
          app.clearFailure();
          app.log("Saved 2D drawing document: " + path);
        case Err(reason):
          app.reportFailure(reason);
      }
    });
  }

  static function loadDrawingHxon(app:ReferenceEditorApp):Void {
    final chooser = app.files;
    if (chooser == null) return;
    chooser.chooseImport("Open 2D Drawing (.drawing.hxon)", (path, error) -> {
      if (error != null) {
        app.reportFailure(error);
        return;
      }
      if (path == null) return;
      switch app.drawingSession.loadHxonFile(path) {
        case Ok():
          app.clearFailure();
          app.log("Loaded 2D drawing document: " + path);
          app.invalidateView();
        case Err(reason):
          app.reportFailure(reason);
      }
    });
  }

  static function exportDrawing(app:ReferenceEditorApp, ext:String):Void {
    final chooser = app.files;
    if (chooser == null || exports.running) return;
    final drawing = app.drawingSession;
    final bp = app.session.blueprintAssembly;
    final activeBp = (bp != null && !bp.closed) ? bp : null;
    final bpKind:Null<BlueprintExportKind> = switch ext {
      case "pdf": BlueprintExportKind.DrawingPdf;
      case "svg": BlueprintExportKind.DrawingSvg;
      case "dxf": BlueprintExportKind.DrawingDxf;
      default: null;
    };
    final baseName = (activeBp != null && bpKind != null)
      ? BlueprintAssemblyExporter.suggestedFileName(activeBp, BlueprintAssemblyExporter.defaultSuffix(bpKind))
      : drawing.sheetNumber + "." + ext;
    chooser.chooseExport("Export 2D Engineering Drawing (" + ext.toUpperCase() + ")", baseName, (path, error) -> {
      if (error != null) {
        app.reportFailure(error);
        return;
      }
      if (path == null) return;
      final sheet = switch drawing.compose(app.scene, activeBp) {
        case Ok(s): s;
        case Err(reason):
          app.reportFailure("2D drawing export failed: " + reason);
          return;
      };
      final startRevision = drawing.revision;
      if (activeBp != null && bpKind != null) {
        final committed = activeBp.committedAssembly();
        final assemblyName = committed?.name ?? drawing.sheetNumber;
        final occurrenceCount = committed?.resolved?.length ?? 0;
        final bomLineCount = drawing.currentBomRows().length;
        exports.runOn(chooser.host.scheduler, "Exporting " + ext.toUpperCase() + "…",
          () -> switch BlueprintAssemblyExporter.writeComposedDrawing(sheet, path, bpKind, assemblyName,
          occurrenceCount, bomLineCount) {
            case Ok(_): Ok();
            case Err(reason): Err(reason);
          },
            result -> {
          switch result {
            case Ok():
              activeBp.recordExportOutcome(Ok(BlueprintAssemblyExporter.summarizeWrittenDrawing(path, bpKind,
                assemblyName, occurrenceCount, bomLineCount)));
              app.clearFailure();
              app.log(BackgroundExport.saved(path, drawing.revision != startRevision));
            case Err(reason):
              activeBp.recordExportOutcome(Err(reason));
              app.reportFailure("2D drawing export failed: " + reason);
          }
          app.invalidateView();
        });
        return;
      }
      exports.runOn(chooser.host.scheduler, "Exporting " + ext.toUpperCase() + "…",
        () -> MechanicalDrawingSession.writeSheetToFile(sheet, path),
        result -> {
          switch result {
            case Ok():
              app.clearFailure();
              app.log(BackgroundExport.saved(path, drawing.revision != startRevision));
            case Err(reason):
              app.reportFailure("2D drawing export failed: " + reason);
          }
          app.invalidateView();
        });
    });
  }
}
