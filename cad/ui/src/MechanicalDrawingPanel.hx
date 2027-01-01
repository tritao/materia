package materia.cad.ui;

import materia.drawing.ui.PaperSheetCanvas;
import materia.drawing.ui.PaperSheetCanvas.PaperSheetCanvasConfig;
import app.core.project.BackgroundExport;
import app.core.ui.EditorWorkspaceLayout;
import app.core.ui.StudioPanel;
import app.core.workbench.Workbench.WorkbenchHost;
import materia.cad.ui.MechanicalDrawingSession.DrawingAssemblySource;
import materia.cad.ui.MechanicalDrawingSession.DrawingSceneSource;
import materia.cad.ui.MechanicalDrawingSession.DrawingTool;
import materia.drawing.Sheet;
import materia.drawing.SheetPdf;
import materia.project.drawing.AssemblyExplodePlanner.ExplodeMode;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.ResolvedLayoutItem;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.Stateful;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiEventPhase;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.style.StyleType;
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
  /**
   * Per-frame presentation hook for the `"drawing"` dock.
   * Skips all extraction and HLR projection work while the dock is closed/hidden or while a live
   * 60fps Manifold parameter preview drag is in progress; refreshes automatically on committed edits
   * or as soon as the dock becomes visible.
   */
  public static function update(host:WorkbenchHost, drawing:MechanicalDrawingSession, scene:DrawingSceneSource,
      bp:Null<DrawingAssemblySource>):Void {
    final visible = EditorWorkspaceLayout.panelVisible(host.workspace.root, "drawing");
    if (!visible) {
      drawing.clearIfBlueprintInactive(bp);
      return;
    }
    if (bp != null && !bp.closed && !bp.fastPreviewActive && !drawing.projecting
      && !drawing.isBlueprintUpToDate(bp)) {
      _ = drawing.syncForDock(true, scene, bp, host.files?.host?.scheduler, () -> host.invalidateView());
    }
  }

  public static function build(host:WorkbenchHost, drawing:MechanicalDrawingSession, scene:DrawingSceneSource,
      bp:Null<DrawingAssemblySource>, context:BuildContext):View {
    final _rev = drawing.revision;
    final activeBp = (bp != null && !bp.closed) ? bp : null;
    // Observe only committed drawingRevision (never 60fps parameterPreviewRevision / jointPreviewRevision).
    final _bpDrawingRev = activeBp != null ? activeBp.drawingRevision : 0;
    final tokens = context.theme.tokens;
    final toolbarStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      padding = Insets(8.0, 6.0, 8.0, 6.0),
      childGap = 6.0,
      rowGap = 4.0,
      wrapMode = LayoutWrapMode.Wrap
    };

    function pill(key:String, label:String, active:Bool, onClick:() -> Void, enabled:Bool = true):Keyed {
      return Keyed(key, Button(label, null, () -> {
        onClick();
        host.invalidateView();
      }, enabled, active ? ButtonVariant.Primary : ButtonVariant.Secondary));
    }

    final viewRow = Row([pill("v-front", "Front", drawing.includeFront, () -> drawing.toggleView("front")),
      pill("v-top", "Top", drawing.includeTop, () -> drawing.toggleView("top")),
      pill("v-right", "Right", drawing.includeRight, () -> drawing.toggleView("right")),
      pill("v-iso", "Iso", drawing.includeIso, () -> drawing.toggleView("iso")),
      pill("v-sec", "Section", drawing.includeSection, () -> drawing.toggleView("section")),
      pill("sec-x", "Sec X", drawing.sectionAxis == 0, () -> drawing.setSectionAxis(0), drawing.includeSection),
      pill("sec-y", "Sec Y", drawing.sectionAxis == 1, () -> drawing.setSectionAxis(1), drawing.includeSection),
      pill("sec-z", "Sec Z", drawing.sectionAxis == 2, () -> drawing.setSectionAxis(2), drawing.includeSection),
      pill("opt-hid", "Hidden", drawing.showHiddenLines, () -> drawing.toggleOption("hidden")),
      pill("opt-dim", "Auto dims", drawing.showDimensions, () -> drawing.toggleOption("dims")),
      pill("opt-ctr", "Centerlines", drawing.showCenterlines, () -> drawing.toggleOption("centerlines")),
      pill("opt-cal", "Callouts", drawing.showCallouts, () -> drawing.toggleOption("callouts")),
      pill("opt-bom", "BOM", drawing.showBom, () -> drawing.toggleOption("bom")),
      pill("opt-bal", "Auto balloons", drawing.showBalloons, () -> drawing.toggleOption("balloons")),
      pill("act-undo", "Undo", false, () -> drawing.undo(), drawing.canUndo),
      pill("act-redo", "Redo", false, () -> drawing.redo(), drawing.canRedo),
      pill("act-refresh", "Refresh", false, () -> {
        _ = drawing.refresh(scene, activeBp);
      })], toolbarStyle);

    final formatRow = Row([pill("fmt-a4", "A4", drawing.format == "A4", () -> drawing.setFormat("A4")),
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
      pill("t-sf", "+ Surf", drawing.activeTool == DrawingTool.SurfaceFinish, () -> {
      drawing.pendingDimStart = null;
      drawing.setTool(DrawingTool.SurfaceFinish);
    }),
      pill("t-dat", "+ Datum", drawing.activeTool == DrawingTool.Datum, () -> {
      drawing.pendingDimStart = null;
      drawing.setTool(DrawingTool.Datum);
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
      pill("gdt-mod", drawing.gdtModifier == "" ? "Mod -" : 'Mod ${drawing.gdtModifier}', false,
      () -> drawing.cycleGdtModifier()),
      pill("gdt-dat", 'Datum ${drawing.gdtDatumA}', false, () -> drawing.cycleGdtDatum()),
      pill("sf-proc", 'Surf ${drawing.surfaceFinishProcess}', false, () -> drawing.cycleSurfaceFinishProcess()),
      pill("sf-ra", drawing.surfaceFinishRa, false, () -> drawing.cycleSurfaceFinishRa()),
      pill("t-clr", "Clear notes", false, () -> drawing.clearAnnotations()),
      pill("hxon-save", "Save .hxon", false, () -> saveDrawingHxon(host, drawing)),
      pill("hxon-load", "Load .hxon", false, () -> loadDrawingHxon(host, drawing)),
      pill("exp-pdf", "Export PDF", false, () -> exportDrawing(host, drawing, scene, activeBp, "pdf")),
      pill("exp-pack", "Export Pack PDF", false, () -> exportDrawingPack(host, drawing, scene, activeBp)),
      pill("exp-svg", "Export SVG", false, () -> exportDrawing(host, drawing, scene, activeBp, "svg")),
      pill("exp-dxf", "Export DXF", false, () -> exportDrawing(host, drawing, scene, activeBp, "dxf"))], toolbarStyle);

    final fieldStyle = LayoutStyle {width = LayoutAxis.fixed(92.0)};
    final titleRowItems:Array<Keyed> = [Keyed("tb-lbl", Text("Title block:", null, tokens.textSecondary)),
      Keyed("tb-num", TextField(drawing.sheetNumber, v -> {
        drawing.setTitleBlock(v, null, null, null);
        host.invalidateView();
      }, fieldStyle, "Sheet number", placeholder: "Sheet #")),
        Keyed("tb-drawn", TextField(drawing.drawnBy, v -> {
      drawing.setTitleBlock(null, v, null, null);
      host.invalidateView();
    }, fieldStyle, "Drawn by", placeholder: "Drawn by")),
      Keyed("tb-chk", TextField(drawing.checkedBy, v -> {
      drawing.setTitleBlock(null, null, v, null);
      host.invalidateView();
    }, fieldStyle, "Checked by", placeholder: "Checked by")),
      Keyed("tb-rev", TextField(drawing.revisionCode, v -> {
      drawing.setTitleBlock(null, null, null, v);
      host.invalidateView();
    }, LayoutStyle {width = LayoutAxis.fixed(52.0)}, "Revision", placeholder: "Rev"))];
    if (activeBp != null) {
      final mode = drawing.activeExplodeMode();
      final viewExploded = activeBp.currentExplodeFactor() > 0.01;
      titleRowItems.push(Keyed("ex-lbl", Text("Explode:", null, tokens.textSecondary)));
      titleRowItems.push(pill("ex-none", "Assembled", mode == null && !viewExploded, () -> {
        drawing.setExplodeMode(null);
        activeBp.setExplodeFactor(0.0);
      }));
      titleRowItems.push(pill("ex-mate", "Mate Axis", mode == ExplodeMode.MateAxis,
        () -> drawing.setExplodeMode(ExplodeMode.MateAxis)));
      titleRowItems.push(pill("ex-rad", "Radial", mode == ExplodeMode.Radial,
        () -> drawing.setExplodeMode(ExplodeMode.Radial)));
      if (drawing.explodeSteps.length > 0) {
        titleRowItems.push(pill("ex-step", "Steps", mode == ExplodeMode.Steps,
          () -> drawing.setExplodeMode(ExplodeMode.Steps)));
      }
      // The 3D view's explosion reaches the sheet only while the drawing has none of its own.
      if (mode == null) {
        titleRowItems.push(pill("tb-exp", viewExploded ? "Unexplode" : "Explode Iso", viewExploded, () -> {
          activeBp.setExplodeFactor(viewExploded ? 0.0 : 0.75);
        }));
      }
    }
    final titleRow = Row(titleRowItems, toolbarStyle);

    final rootStyle = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow(), childGap = 0.0};
    final scheduler = host.files?.host?.scheduler;
    final sheetResult = drawing.syncForDock(true, scene, activeBp, scheduler, () -> host.invalidateView())
      ?? Err("Open a .part.hxon part or .assembly.hxon assembly to generate a 2D engineering drawing.");
    final statusMsg = if (drawing.exports.label != "") drawing.exports.label else if (drawing.projecting)
      "Updating 2D projection…" else "";
    final hint = switch drawing.activeTool {
      case Select: "Drag views or annotations (1 mm snap, Alt free) · Scroll to zoom · Middle-drag to pan";
      case Balloon: "Click on a view to place a numbered BOM callout balloon · Esc to cancel";
      case Gdt: 'Click to place GD&T frame [${drawing.gdtSymbol} ${drawing.gdtTolerance} | ${drawing.gdtDatumA}] · Esc to cancel';
      case SurfaceFinish: 'Click to place surface finish [${drawing.surfaceFinishRa} (${drawing.surfaceFinishProcess})] · Esc to cancel';
      case Datum: 'Click to place datum feature [${drawing.datumLabel}] · Esc to cancel';
      case LinearDimension: drawing.pendingDimStart == null
        ? "Click first projected point for associative linear dimension · Esc to cancel"
        : "Click second projected point to finish associative dimension · Esc to cancel";
      case Diameter: "Click near a hole or circular arc to place an associative Ø diameter callout · Esc to cancel";
      case DetailView: "Click inside any view to create a magnified circular Detail View · Esc to cancel";
    };

    final body:Keyed = switch sheetResult {
      case Ok(sheet):
        Keyed("canvas", MechanicalSheetCanvas(host, drawing, sheet, {rootKey: "mech-sheet",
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
            host.invalidateView();
          },
            onMoveViewport: (v, dx, dy) -> {
          drawing.moveViewport(v.id, dx, dy);
          host.invalidateView();
        },
          resolveHoverSnap: (paperX, paperY) -> drawing.resolveSnapReticle(paperX, paperY),
          onToolPointerDown: (paperX, paperY) -> {
          switch drawing.activeTool {
            case Balloon:
              final item = '${drawing.balloons.length + 1}';
              _ = drawing.addBalloon(item, paperX + 12.0, Math.max(12.0, paperY - 10.0), paperX, paperY);
              host.invalidateView();
            case Gdt:
              _ = drawing.addGdtFrame(paperX + 10.0, Math.max(12.0, paperY - 10.0), paperX, paperY);
              host.invalidateView();
            case SurfaceFinish:
              _ = drawing.addSurfaceFinish(paperX + 8.0, Math.max(12.0, paperY - 8.0), paperX, paperY);
              host.invalidateView();
            case Datum:
              _ = drawing.addDatum(drawing.datumLabel, paperX + 10.0, Math.max(12.0, paperY - 10.0), paperX,
                paperY);
              host.invalidateView();
            case LinearDimension:
              final first = drawing.pendingDimStart;
              if (first == null) {
                drawing.pendingDimStart = {x: paperX, y: paperY};
              } else {
                drawing.pendingDimStart = null;
                _ = drawing.addSnappedLinearDimension(first.x, first.y, paperX, paperY);
              }
              host.invalidateView();
            case Diameter:
              _ = drawing.addDiameterCalloutAt(paperX, paperY, true);
              host.invalidateView();
            case DetailView:
              _ = drawing.addDetailViewAt(paperX, paperY);
              host.invalidateView();
            case Select:
          }
        },
          onEscape: _ -> {
          drawing.cancelAnnotationDrag();
          drawing.pendingDimStart = null;
          drawing.setTool(DrawingTool.Select);
          host.invalidateView();
        }
        }));
      case Err(reason):
        Keyed("empty", StudioPanel.card([Keyed("reason", Text(reason, null, tokens.textSecondary))]));
    };

    // No padding or gap: the toolbars pad themselves, and the sheet keeps the height.
    final toolbars = StudioPanel.card([
      Keyed("views", viewRow),
      Keyed("format", formatRow),
      Keyed("title-block", titleRow)
    ], Insets(0.0, 0.0, 0.0, 0.0), 0.0);
    return Column([Keyed("toolbars", toolbars), body], rootStyle);
  }

  static function exportDrawingPack(host:WorkbenchHost, drawing:MechanicalDrawingSession, scene:DrawingSceneSource,
      activeBp:Null<DrawingAssemblySource>):Void {
    final chooser = host.files;
    if (chooser == null || drawing.exports.running) return;
    chooser.chooseExport("Export Multi-Sheet Drawing Pack (PDF)", drawing.sheetNumber + "-pack.pdf", (path, error) -> {
      if (error != null) {
        host.reportFailure(error);
        return;
      }
      if (path == null) return;
      final pages = switch drawing.composePack(scene, activeBp) {
        case Ok(p): p;
        case Err(reason):
          host.reportFailure("Drawing pack export failed: " + reason);
          return;
      };
      final startRevision = drawing.revision;
      drawing.exports.runOn(chooser.host.scheduler, 'Exporting ${pages.length}-sheet PDF…',
        () -> SheetPdf.write(pages, path),
        result -> {
          switch result {
            case Ok():
              host.clearFailure();
              host.log(BackgroundExport.saved(path, drawing.revision != startRevision));
            case Err(reason):
              host.reportFailure("Drawing pack export failed: " + reason);
          }
          host.invalidateView();
        });
    });
  }

  static function saveDrawingHxon(host:WorkbenchHost, drawing:MechanicalDrawingSession):Void {
    final chooser = host.files;
    if (chooser == null) return;
    chooser.chooseExport("Save 2D Drawing (.drawing.hxon)", drawing.sheetNumber + ".drawing.hxon", (path, error) -> {
      if (error != null) {
        host.reportFailure(error);
        return;
      }
      if (path == null) return;
      switch drawing.saveHxonFile(path) {
        case Ok():
          host.clearFailure();
          host.log("Saved 2D drawing document: " + path);
        case Err(reason):
          host.reportFailure(reason);
      }
    });
  }

  static function loadDrawingHxon(host:WorkbenchHost, drawing:MechanicalDrawingSession):Void {
    final chooser = host.files;
    if (chooser == null) return;
    chooser.chooseImport("Open 2D Drawing (.drawing.hxon)", (path, error) -> {
      if (error != null) {
        host.reportFailure(error);
        return;
      }
      if (path == null) return;
      switch drawing.loadHxonFile(path) {
        case Ok():
          host.clearFailure();
          host.log("Loaded 2D drawing document: " + path);
          host.invalidateView();
        case Err(reason):
          host.reportFailure(reason);
      }
    });
  }

  static function exportDrawing(host:WorkbenchHost, drawing:MechanicalDrawingSession, scene:DrawingSceneSource,
      activeBp:Null<DrawingAssemblySource>, ext:String):Void {
    final chooser = host.files;
    if (chooser == null || drawing.exports.running) return;
    final baseName = activeBp?.suggestedDrawingFileName(ext) ?? (drawing.sheetNumber + "." + ext);
    chooser.chooseExport("Export 2D Engineering Drawing (" + ext.toUpperCase() + ")", baseName, (path, error) -> {
      if (error != null) {
        host.reportFailure(error);
        return;
      }
      if (path == null) return;
      final sheet = switch drawing.compose(scene, activeBp) {
        case Ok(s): s;
        case Err(reason):
          host.reportFailure("2D drawing export failed: " + reason);
          return;
      };
      final startRevision = drawing.revision;
      if (activeBp != null && activeBp.suggestedDrawingFileName(ext) != null) {
        final fallbackName = drawing.sheetNumber;
        final bomLineCount = drawing.currentBomRows().length;
        drawing.exports.runOn(chooser.host.scheduler, "Exporting " + ext.toUpperCase() + "…",
          () -> activeBp.exportComposedDrawing(sheet, path, ext, fallbackName, bomLineCount)
          ?? MechanicalDrawingSession.writeSheetToFile(sheet, path),
          result -> {
            activeBp.recordDrawingExportOutcome(result, path, ext, fallbackName, bomLineCount);
            switch result {
              case Ok():
                host.clearFailure();
                host.log(BackgroundExport.saved(path, drawing.revision != startRevision));
              case Err(reason):
                host.reportFailure("2D drawing export failed: " + reason);
            }
            host.invalidateView();
          });
        return;
      }
      drawing.exports.runOn(chooser.host.scheduler, "Exporting " + ext.toUpperCase() + "…",
        () -> MechanicalDrawingSession.writeSheetToFile(sheet, path),
        result -> {
          switch result {
            case Ok():
              host.clearFailure();
              host.log(BackgroundExport.saved(path, drawing.revision != startRevision));
            case Err(reason):
              host.reportFailure("2D drawing export failed: " + reason);
          }
          host.invalidateView();
        });
    });
  }
}

/**
 * Wraps `PaperSheetCanvas` with a `RootModifier` providing capture-phase interactive annotation
 * dragging (dimensions, BOM balloons, GD&T frames, surface finish symbols, datum triangles)
 * using 1 mm grid snapping (Alt bypasses) and single-step undo commits.
 */
private class MechanicalSheetBoundsState {
  public var latestBounds:Null<ResolvedLayoutItem> = null;
  public function new() {}
}

private struct MechanicalSheetCanvas implements Stateful<MechanicalSheetBoundsState> {
  public static final Kind = StyleType("mechanical-drawing-sheet");

  public function new(final host:WorkbenchHost, final drawing:MechanicalDrawingSession,
      final page:Sheet, final config:PaperSheetCanvasConfig) {}

  public function kind():StyleType return Kind;
  public function createState(_context:BuildContext):MechanicalSheetBoundsState return MechanicalSheetBoundsState();

  public function body(context:BuildContext, state:MechanicalSheetBoundsState):ViewRoot {
    final footerPx = config.footerHeight;
    final marginPx = config.marginPx;
    function frame(w:Float, h:Float) {
      return drawing.camera.frame(0, -page.height, page.width, 0, w, h - footerPx, marginPx);
    }

    final modifier = RootModifier();
    modifier.onResolved(resolved -> {
      state.latestBounds = resolved;
    });
    modifier.on(UiEventKind.PointerDown, event -> {
      if (event.button != 0 || drawing.activeTool != DrawingTool.Select) return;
      final bounds = state.latestBounds;
      if (bounds == null) return;
      final p = bounds.viewportToLayout(event.x, event.y);
      if (p.y - bounds.y >= bounds.height - footerPx) return;
      final f = frame(bounds.width, bounds.height);
      final paperX = f.worldX(p.x - bounds.x);
      final paperY = -f.worldY(p.y - bounds.y);
      final hit = drawing.hitTestAnnotation(paperX, paperY, 5.0);
      if (hit == null) return;
      if (drawing.beginAnnotationDrag(hit, paperX, paperY)) {
        event.capturePointer();
        event.stopPropagation();
        host.invalidateView();
      }
    }, UiEventPhase.Capture);

    modifier.on(UiEventKind.PointerMove, event -> {
      if (!drawing.isDraggingAnnotation()) return;
      final bounds = state.latestBounds;
      if (bounds == null) return;
      final p = bounds.viewportToLayout(event.x, event.y);
      final f = frame(bounds.width, bounds.height);
      final paperX = f.worldX(p.x - bounds.x);
      final paperY = -f.worldY(p.y - bounds.y);
      final snap = event.modifiers.contains(UiModifier.Alt) ? 0.0 : 1.0;
      if (drawing.updateAnnotationDrag(paperX, paperY, snap)) {
        host.invalidateView();
      }
      event.stopPropagation();
    }, UiEventPhase.Capture);

    modifier.on(UiEventKind.PointerUp, event -> {
      if (!drawing.isDraggingAnnotation()) return;
      _ = drawing.commitAnnotationDrag();
      event.stopPropagation();
      host.invalidateView();
    }, UiEventPhase.Capture);

    modifier.on(UiEventKind.PointerCancel, event -> {
      if (!drawing.isDraggingAnnotation()) return;
      drawing.cancelAnnotationDrag();
      event.stopPropagation();
      host.invalidateView();
    }, UiEventPhase.Capture);

    modifier.on(UiEventKind.KeyDown, event -> {
      if (event.key == UiKey.Escape && drawing.isDraggingAnnotation()) {
        drawing.cancelAnnotationDrag();
        event.stopPropagation();
        host.invalidateView();
      }
    }, UiEventPhase.Capture);

    return context.build(PaperSheetCanvas(page, drawing.camera, config), modifier);
  }
}
