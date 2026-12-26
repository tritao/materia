package app.editor;

import app.Main.ReferenceEditorApp;
import app.SheetSettings.BackgroundExport;
import app.drawing.PaperSheetCanvas;
import app.editor.MechanicalDrawingSession.DrawingTool;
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

/**
 * Interactive 2D Mechanical Engineering Drawing dock panel (`"drawing"`).
 *
 * Delegates paper-sheet rendering, zoom/pan, and magnetic viewport dragging to the shared
 * `PaperSheetCanvas`, while adding multi-view toggles, off-thread projection & export,
 * BOM callout balloons, ISO 1101 GD&T frames, linear dimensions, undo/redo, and `.drawing.hxon` persistence.
 */
@:access(app.Main.ReferenceEditorApp)
class MechanicalDrawingPanel {
  static final exports = new BackgroundExport();
  static var pendingDimStart:Null<{x:Float, y:Float}> = null;

  public static function build(app:ReferenceEditorApp, context:BuildContext):View {
    final drawing = app.drawingSession;
    final _rev = drawing.revision;
    final tokens = context.theme.tokens;
    final toolbarStyle = new LayoutStyle {
      width = LayoutAxis.grow(),
      padding = new Insets(8.0, 6.0, 8.0, 6.0),
      childGap = 6.0,
      rowGap = 4.0,
      wrapMode = LayoutWrapMode.Wrap
    };

    function pill(key:String, label:String, active:Bool, onClick:Void->Void, enabled:Bool = true):Keyed {
      return new Keyed(key, new Button(label, null, () -> {
        onClick();
        app.invalidateView();
      }, enabled, active ? ButtonVariant.Primary : ButtonVariant.Secondary));
    }

    final viewRow = new Row([
      pill("v-front", "Front", drawing.includeFront, () -> drawing.toggleView("front")),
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
      pill("act-redo", "Redo", false, () -> drawing.redo(), drawing.canRedo)
    ], toolbarStyle);

    final formatRow = new Row([
      pill("fmt-a4", "A4", drawing.format == "A4", () -> drawing.setFormat("A4")),
      pill("fmt-a3", "A3", drawing.format == "A3", () -> drawing.setFormat("A3")),
      pill("fmt-a2", "A2", drawing.format == "A2", () -> drawing.setFormat("A2")),
      pill("fmt-port", drawing.portrait ? "Portrait" : "Landscape", drawing.portrait, () -> drawing.togglePortrait()),
      pill("sc-auto", "Auto", drawing.scaleFactor <= 0.0, () -> drawing.setScaleFactor(0.0)),
      pill("sc-1", "1:1", Math.abs(drawing.scaleFactor - 1.0) < 1e-4, () -> drawing.setScaleFactor(1.0)),
      pill("sc-2", "1:2", Math.abs(drawing.scaleFactor - 0.5) < 1e-4, () -> drawing.setScaleFactor(0.5)),
      pill("sc-5", "1:5", Math.abs(drawing.scaleFactor - 0.2) < 1e-4, () -> drawing.setScaleFactor(0.2)),
      pill("t-sel", "Move", drawing.activeTool == DrawingTool.Select, () -> {
        pendingDimStart = null;
        drawing.setTool(DrawingTool.Select);
      }),
      pill("t-bal", "+ Balloon", drawing.activeTool == DrawingTool.Balloon, () -> {
        pendingDimStart = null;
        drawing.setTool(DrawingTool.Balloon);
      }),
      pill("t-gdt", "+ GD&T", drawing.activeTool == DrawingTool.Gdt, () -> {
        pendingDimStart = null;
        drawing.setTool(DrawingTool.Gdt);
      }),
      pill("t-dim", "+ Dim", drawing.activeTool == DrawingTool.LinearDimension, () -> {
        pendingDimStart = null;
        drawing.setTool(DrawingTool.LinearDimension);
      }),
      pill("t-dia", "+ Ø Dim", drawing.activeTool == DrawingTool.Diameter, () -> {
        pendingDimStart = null;
        drawing.setTool(DrawingTool.Diameter);
      }),
      pill("t-det", "+ Detail", drawing.activeTool == DrawingTool.DetailView, () -> {
        pendingDimStart = null;
        drawing.setTool(DrawingTool.DetailView);
      }),
      pill("gdt-sym", 'GD&T ${drawing.gdtSymbol}', false, () -> drawing.cycleGdtSymbol()),
      pill("gdt-tol", drawing.gdtTolerance, false, () -> drawing.cycleGdtTolerance()),
      pill("gdt-dat", 'Datum ${drawing.gdtDatumA}', false, () -> drawing.cycleGdtDatum()),
      pill("t-clr", "Clear notes", false, () -> drawing.clearAnnotations()),
      pill("hxon-save", "Save .hxon", false, () -> saveDrawingHxon(app)),
      pill("hxon-load", "Load .hxon", false, () -> loadDrawingHxon(app)),
      pill("exp-pdf", "Export PDF", false, () -> exportDrawing(app, "pdf")),
      pill("exp-svg", "Export SVG", false, () -> exportDrawing(app, "svg")),
      pill("exp-dxf", "Export DXF", false, () -> exportDrawing(app, "dxf"))
    ], toolbarStyle);

    final rootStyle = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow(), childGap = 0.0};
    final scheduler = app.files?.host?.scheduler;
    final sheetResult = drawing.composeOrSchedule(app.scene, app.session.blueprintAssembly, scheduler,
      () -> app.invalidateView());
    final statusMsg = exports.label != "" ? exports.label : (drawing.projecting ? "Updating 2D projection…" : "");
    final hint = switch drawing.activeTool {
      case Select: "Drag views to arrange · Scroll to zoom · Middle-drag to pan";
      case Balloon: "Click on a view to place a numbered BOM callout balloon · Esc to cancel";
      case Gdt: 'Click to place GD&T frame [${drawing.gdtSymbol} ${drawing.gdtTolerance} | ${drawing.gdtDatumA}] · Esc to cancel';
      case LinearDimension: pendingDimStart == null
        ? "Click first projected point for associative linear dimension · Esc to cancel"
        : "Click second projected point to finish associative dimension · Esc to cancel";
      case Diameter: "Click near a hole or circular arc to place an associative Ø diameter callout · Esc to cancel";
      case DetailView: "Click inside any view to create a magnified circular Detail View · Esc to cancel";
    };

    final body:Keyed = switch sheetResult {
      case Ok(sheet):
        new Keyed("canvas", new PaperSheetCanvas(sheet, drawing.camera, {
          rootKey: "mech-sheet",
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
                final first = pendingDimStart;
                if (first == null) {
                  pendingDimStart = {x: paperX, y: paperY};
                } else {
                  pendingDimStart = null;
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
            pendingDimStart = null;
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
      body
    ], rootStyle);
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
    final baseName = drawing.sheetNumber + "." + ext;
    chooser.chooseExport("Export 2D Engineering Drawing (" + ext.toUpperCase() + ")", baseName, (path, error) -> {
      if (error != null) {
        app.reportFailure(error);
        return;
      }
      if (path == null) return;
      final sheet = switch drawing.compose(app.scene, app.session.blueprintAssembly) {
        case Ok(s): s;
        case Err(reason):
          app.reportFailure("2D drawing export failed: " + reason);
          return;
      };
      final startRevision = drawing.revision;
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
