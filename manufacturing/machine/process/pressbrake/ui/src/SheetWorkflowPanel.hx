package materia.machine.pressbrake.ui;

import app.core.editor.viewport.DrawingSurface;
import app.core.ui.EditorStyles;
import app.core.ui.EditorWorkspaceLayout;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.Color;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RenderNode.LayoutVisualKind;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.Stateful;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyDescriptor.PropertyEditResult;
import haxeon.ui.properties.PropertyInspector;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import haxeon.ui.semantics.Semantics;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.style.StyleType;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import materia.project.AtomicWrite;
import materia.sheet.SheetCutPlan;
import materia.sheet.SheetInventory;
import materia.sheet.SheetPartRequirement;
import materia.sheet.SheetPlanExporter;
import materia.sheet.SheetPlanValidation;
import materia.sheet.SheetPlanValidator;
import materia.sheet.SheetProjectCodec;
import materia.sheet.SheetProjectRecord;
import materia.material.MaterialLibrary;
import std.Observable;

/** Where an action's button is, and so where its result shows. */
private enum SheetSection {
  Planning;
  Operations;
}

/** What the panel shows beside its actions for one opened inventory. */
private class SheetWorkflowState implements Observable {

  /** The chosen plan and sheet. The first plan and nominal stock stand in for one that is not there. */
  public var planId = "";
  public var pieceId = "";
  public var operationsExpanded = false;
  public var section:SheetSection = Planning;
  public var message = "";
  public var failed = false;

  /** The measurements of the sheet being registered, as typed, while its form is open. */
  public var registering = false;
  public var sheetWidth = "";
  public var sheetHeight = "";
  public var sheetThickness = "";

  /** The plan and sheet whose finished cut waits for "Record cut". */
  public var confirming:Null<{planId:String, pieceId:String}> = null;

  public function new(public final path:String, public final inventory:SheetInventory) {}

  public function clear():Void {
    message = "";
    failed = false;
    confirming = null;
  }
}

/** Counts the plan files created or read again here, so that views of them are built again. */
private class SheetPlanFiles implements Observable {
  public var revision = 0;

  public function new() {}
}

/** What the panel keeps per document session between frames. */
class SheetWorkflowSession implements std.Disposable {
  public var workflow:Null<SheetWorkflowState> = null;
  public final files = SheetPlanFiles();

  public function new() {}

  public function dispose():Void workflow = null;
}

/** Keeps the shaped labels of one layout drawing. */
private class SheetDrawingState implements Observable implements Disposable {
  public final surface = DrawingSurface();

  public function new() {}

  public function dispose():Void surface.dispose();
}

/** The sheet to scale, with numbered blanks, saw cuts and kept remnants. The origin is at the lower left. */
private struct SheetDrawing implements Stateful<SheetDrawingState> {
  public static final Kind = StyleType("sheet-cutting-layout");

  public function new(final plan:SheetCutPlan, final widthMm:Float, final heightMm:Float,
      final validation:Null<SheetPlanValidation>) {}

  public function kind():StyleType return Kind;
  public function createState(context:BuildContext):SheetDrawingState return SheetDrawingState();

  public function body(context:BuildContext, state:SheetDrawingState):ViewRoot {
    final style = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.fixed(220)};
    final node = context.createNode(context.rootId("layout"), LayoutVisualKind.Custom, style);
    final free = plan.freePlacements;
    final blanks = free == null ? plan.placements.length : free.length;
    node.semantics = Semantics(AccessibilityRole.Image, 'Cutting layout, $blanks blanks');
    final t = context.theme.tokens;
    final fonts = context.fonts;
    node.onPaint((canvas, bounds) -> {
      final surface = state.surface;
      surface.beginPaint();
      if (bounds.width < 40 || widthMm <= 0 || heightMm <= 0) return;
      final scale = Math.min((bounds.width - 12) / widthMm, (bounds.height - 12) / heightMm);
      final left = (bounds.width - widthMm * scale) / 2, bottom = (bounds.height + heightMm * scale) / 2;
      function area(x:Float, y:Float, width:Float, height:Float):Rect
        return Rect(left + x * scale, bottom - (y + height) * scale, width * scale, height * scale);
      final sheet = area(0, 0, widthMm, heightMm);
      canvas.save();
      canvas.clip(Rect(0, 0, bounds.width, bounds.height));
      canvas.fillRect(sheet, t.surfaceSunken);
      final checked = validation;
      if (checked != null) {
        for (region in checked.regions) {
          if (region.retained) {
            final kept = area(region.xMm, region.yMm, region.widthMm, region.heightMm);
            canvas.drawRectBorder(kept, 1.5, t.success);
            surface.label(canvas, fonts, region.id, {
              cx: kept.x + kept.width / 2,
              cy: kept.y + kept.height / 2,
              max: kept.width - 6,
              color: t.success,
              size: 11
            });
          }
        }
        for (cut in checked.cutLines) {
          final vertical = cut.axis == "vertical";
          final kerf = area(cut.x1Mm, cut.y1Mm, vertical ? cut.kerfMm : cut.x2Mm - cut.x1Mm,
            vertical ? cut.y2Mm - cut.y1Mm : cut.kerfMm);
          // A saw kerf is thinner than a pixel at this scale.
          canvas.fillRect(Rect(kerf.x, kerf.y, Math.max(1, kerf.width), Math.max(1, kerf.height)), t.danger);
        }
      }
      final shapes = free ?? [];
      for (i in 0...shapes.length) {
        final loops = shapes[i].loops;
        for (loop in loops) {
          if (loop.length > 2) {
            final path = PathBuilder();
            path.moveTo(left + loop[0].x * scale, bottom - loop[0].y * scale);
            for (j in 1...loop.length) path.lineTo(left + loop[j].x * scale, bottom - loop[j].y * scale);
            canvas.strokeTransient(path.close().build(), t.accent, 1.5);
          }
        }
        if (loops.length > 0 && loops[0].length > 0) {
          var minX = loops[0][0].x, maxX = minX, minY = loops[0][0].y, maxY = minY;
          for (point in loops[0]) {
            minX = Math.min(minX, point.x);
            maxX = Math.max(maxX, point.x);
            minY = Math.min(minY, point.y);
            maxY = Math.max(maxY, point.y);
          }
          surface.label(canvas, fonts, '${i + 1}', {
            cx: left + (minX + maxX) / 2 * scale,
            cy: bottom - (minY + maxY) / 2 * scale,
            max: (maxX - minX) * scale,
            color: t.textPrimary
          });
        }
      }
      if (free == null) {
        final unit = SheetPlanValidator.millimetres(1, plan.lengthUnit);
        for (i in 0...plan.placements.length) {
          final item = plan.placements[i];
          final blank = area(item.x * unit, item.y * unit, item.width * unit, item.height * unit);
          canvas.fillRect(blank, t.surfaceRaised);
          canvas.drawRectBorder(blank, 1.5, t.accent);
          surface.label(canvas, fonts, '${i + 1}', {
            cx: blank.x + blank.width / 2,
            cy: blank.y + blank.height / 2,
            max: blank.width,
            color: t.textPrimary
          });
        }
      }
      canvas.drawRectBorder(sheet, 1.5, t.borderStrong);
      canvas.restore();
    });
    return node;
  }
}

/** Stock selection, manual plan editing, validation, exports, and cut confirmation in Materia. */
class SheetWorkflowPanel {
  /** Document session extension slot holding the cutting-plan workflow state for this document. */
  public static final DOC_KEY = ExtensionKey<SheetWorkflowSession>("materia.machine.sheet-workflow",
    raw -> raw as? SheetWorkflowSession);

  @:borrowed static function sessionOf(app:WorkbenchHost):SheetWorkflowSession
    return app.documentSession.extensions.getOrCreate(DOC_KEY, () -> SheetWorkflowSession());

  /** The dock panel: the document's cutting plan, or how to make one. */
  public static function panel(app:WorkbenchHost):View {
    final style = EditorStyles.fillStyle();
    style.padding = Insets(12, 12, 12, 12);
    style.background = app.themeTokens().surface;
    return Column([Keyed("plan", build(app) ?? emptyState(app))], style);
  }

  /** The Inspector's copy of an existing plan, which gives way to the dock panel while that is open. */
  public static function inspectorSection(app:WorkbenchHost):Null<View>
    return app.workspace.isOpen("cutting-plan") ? null : build(app);

  /** Says that the document has no cutting plan, and offers to create one or, before that, to save the document. */
  public static function emptyState(app:WorkbenchHost):View {
    final tokens = app.themeTokens();
    final path = planPath(app);
    final locked = app.isDocumentBlocked();
    final action = path == null
      ? Button("Save project…", null, () -> _ = app.commands.execute("editor.save"), !locked)
      : Button("Create cutting plan", null, () -> createPlan(app), !locked, ButtonVariant.Primary);
    return Column([
      Keyed("heading", EditorStyles.sectionHeading("Sheet cutting plan", app.themeTokens())),
      Keyed("empty", paragraph("This project has no cutting plan.", tokens.textPrimary)),
      Keyed("how", paragraph(path == null
        ? "A cutting plan is a file beside its project. Save the project first, then create the plan here."
        : "Creates " + path + " with one birch plywood sheet to start from.", tokens.textSecondary)),
      Keyed("action", action)
    ], sectionStyle());
  }

  /** The plan's file, beside the source project or the saved document; null for a document that has no file yet. */
  static function planPath(app:WorkbenchHost):Null<String> {
    final owner = app.documentSession.projectReference ?? app.documentSession.path;
    return owner == null ? null : owner + ".sheet.json";
  }

  /** Shows the cutting plan, first creating one when the document has none. A file without plans keeps its records. */
  public static function createPlan(app:WorkbenchHost):Void {
    EditorWorkspaceLayout.showPanel(app.workspace, "cutting-plan");
    app.invalidateView();
    final path = planPath(app);
    if (path == null) {
      app.reportFailure("Save the project before creating a cutting plan.");
      return;
    }
    try {
      final record = std.fs.Files.metadata(path).isOk() ? SheetInventory.open(path).record : SheetProjectCodec.empty();
      if (record.plans.length > 0) return;
      addStarterPlan(record);
      AtomicWrite.text(path, SheetProjectCodec.encode(record));
      reload(app);
      app.log("Created cutting plan " + path);
    } catch (error:Exception) app.reportFailure("Could not create the cutting plan: " + error.message);
  }

  /** A plan with nothing to cut yet, on the record's first stock or on a common plywood sheet. */
  static function addStarterPlan(record:SheetProjectRecord):Void {
    if (record.stockSpecs.length == 0) {
      record.stockSpecs.push({
        id: "birch-ply-18-2440x1220",
        revision: 1,
        materialId: "plywood-birch",
        lengthUnit: "mm",
        width: 2440.0,
        height: 1220.0,
        thickness: 18.0
      });
    }
    final stock = record.stockSpecs[0];
    // A 3 mm saw kerf and a 10 mm trimmed edge, in the stock's own unit.
    final millimetre = 1 / SheetPlanValidator.millimetres(1, stock.lengthUnit);
    record.plans.push({
      schemaVersion: SheetPlanValidator.VERSION,
      id: "sheet-1",
      revision: 1,
      stockSpecId: stock.id,
      stockSpecRevision: stock.revision,
      stockSpecFingerprint: SheetPlanValidator.stockFingerprint(stock),
      lengthUnit: stock.lengthUnit,
      kerf: 3 * millimetre,
      edgeMargin: 10 * millimetre,
      requirements: [],
      placements: [],
      cuts: [],
      retainedRegionIds: []
    });
  }

  /** Reads the plan's file again, whether it was created or edited outside the panel. */
  static function reload(app:WorkbenchHost):Void {
    final session = sessionOf(app);
    session.workflow = null;
    session.files.revision++;
  }

  static function appendPlanSelectors(ctx:SheetWorkflowContext, path:String, planningChildren:Array<Keyed>):Void {
    final state = ctx.state;
    final inventory = ctx.inventory;
    final selectedPlanId = ctx.selectedPlanId;
    final selectedPlan = ctx.selectedPlan;
    final selectedPieceId = ctx.selectedPieceId;
    final selectedPiece = ctx.selectedPiece;
    final stockSpec = ctx.stockSpec;
    final tokens = ctx.tokens;
    final planOptions = [for (plan in inventory.record.plans) SelectOption<String>(plan.id, plan.id, plan.id)];
    planningChildren.push(Keyed("plan-label", paragraph("Cutting plan", tokens.textSecondary)));
    planningChildren.push(Keyed("plan-select", Select<String>(planOptions, selectedPlanId, value -> {
      state.planId = value;
      state.clear();
    }, selectStyle(), accessibilityLabel: "Cutting plan")));
    final pieceOptions:Array<SelectOption<String>> = [SelectOption<String>("nominal",
      "Nominal stock · " + fmt(stockSpec.width) + " × " + fmt(stockSpec.height) + " " + stockSpec.lengthUnit, "")];
    for (piece in inventory.record.stockPieces) {
      pieceOptions.push(SelectOption<String>(piece.id,
        piece.id + " · " + piece.state + " · measured " + fmt(piece.width) + " × " + fmt(piece.height) + " "
        + piece.lengthUnit, piece.id));
    }
    planningChildren.push(Keyed("source-label", paragraph("Stock sheet", tokens.textSecondary)));
    planningChildren.push(Keyed("source-select", Select<String>(pieceOptions, selectedPieceId, value -> {
      state.pieceId = value;
      state.clear();
    }, selectStyle(), accessibilityLabel: "Stock sheet")));
    planningChildren.push(Keyed("stock-description",
      paragraph(stockDescription(inventory, selectedPlan, selectedPiece), tokens.textSecondary)));
    for (requirementReference in selectedPlan.requirements) {
      final item = inventory.requirement(requirementReference.id);
      planningChildren.push(Keyed("finished-bom-" + item.id,
        paragraph("Finished part · " + item.partId + " rev " + item.partRevision + " · quantity " + item.quantity,
        tokens.textPrimary)));
    }
    if (selectedPlan.requirements.length == 0) {
      planningChildren.push(Keyed("no-parts",
        paragraph("This plan has no parts yet. Add requirements and placements to " + path + ", then reload it.",
        tokens.textPrimary)));
      planningChildren.push(Keyed("reload", Button("Reload plan file", null, () -> reload(ctx.app))));
    }
  }

  static function appendLayoutAndActions(ctx:SheetWorkflowContext, validation:Null<SheetPlanValidation>,
      problem:String, planningChildren:Array<Keyed>):Void {
    final app = ctx.app;
    final state = ctx.state;
    final inventory = ctx.inventory;
    final selectedPlanId = ctx.selectedPlanId;
    final selectedPlan = ctx.selectedPlan;
    final selectedPieceId = ctx.selectedPieceId;
    final selectedPiece = ctx.selectedPiece;
    final stockSpec = ctx.stockSpec;
    final tokens = ctx.tokens;
    planningChildren.push(Keyed("validation",
      problem != "" ? paragraph(problem, tokens.danger) : paragraph("Plan valid · area balance "
      + fmt(validation == null ? 0.0 : validation.areaBalanceErrorMm2) + " mm²", tokens.textPrimary)));
    final sheetUnit = selectedPiece == null ? stockSpec.lengthUnit : selectedPiece.lengthUnit;
    planningChildren.push(Keyed("layout", SheetDrawing(selectedPlan,
      SheetPlanValidator.millimetres(selectedPiece == null ? stockSpec.width : selectedPiece.width, sheetUnit),
      SheetPlanValidator.millimetres(selectedPiece == null ? stockSpec.height : selectedPiece.height, sheetUnit),
      validation)));
    planningChildren.push(Keyed("layout-key",
      paragraph("Numbered: blanks, listed below · red: saw cuts · green: remnants to keep · origin at the lower left",
      tokens.textSecondary)));
    for (index in 0...selectedPlan.placements.length) {
      final placement = selectedPlan.placements[index];
      planningChildren.push(Keyed("placement-line-" + placement.id,
        paragraph('${index + 1} · ${placement.id} · at (${fmt(placement.x)}, ${fmt(placement.y)}) · ${fmt(placement.width)} × ${fmt(placement.height)} ${selectedPlan.lengthUnit} · ${placement.rotation}°',
        tokens.textPrimary)));
    }
    final freeBlanks = selectedPlan.freePlacements;
    if (freeBlanks != null) {
      for (index in 0...freeBlanks.length) {
        planningChildren.push(Keyed("placement-line-"
          + freeBlanks[index].id, paragraph('${index + 1} · ${freeBlanks[index].id}', tokens.textPrimary)));
      }
    }
    if (validation != null) {
      for (region in validation.regions) {
        if (region.retained) {
          planningChildren.push(Keyed("remnant-" + region.id,
            paragraph('Remnant ${region.id} · ${fmt(region.widthMm)} × ${fmt(region.heightMm)} mm',
            tokens.textPrimary)));
        }
      }
    }
    planningChildren.push(Keyed("planning-actions",
      Row([Keyed("validate", button(app, state, Planning, "Validate", () -> {
        final result = inventory.preview(selectedPlanId, selectedPieceId);
        if (!result.valid) throw "Plan is invalid · " + result.messages.join(" · ");
        return "Plan is valid · area balance " + fmt(result.areaBalanceErrorMm2) + " mm²";
      })),
        Keyed("refresh", button(app, state, Planning, "Refresh references", () -> {
      inventory.revalidatePlan(selectedPlanId);
      return "References refreshed";
    })),
      Keyed("export-csv",
      Button("Export CSV…", null, () -> exportPlan(app, state, selectedPlanId, selectedPieceId, "csv"))),
      Keyed("export-svg",
      Button("Export SVG…", null, () -> exportPlan(app, state, selectedPlanId, selectedPieceId, "svg")))],
      EditorStyles.actionRowStyle())));
    pushResult(planningChildren, state, Planning, tokens);
  }

  static function buildOperationsChildren(ctx:SheetWorkflowContext, validation:Null<SheetPlanValidation>,
      problem:String):Array<Keyed> {
    final app = ctx.app;
    final state = ctx.state;
    final inventory = ctx.inventory;
    final selectedPlanId = ctx.selectedPlanId;
    final selectedPlan = ctx.selectedPlan;
    final selectedPieceId = ctx.selectedPieceId;
    final selectedPiece = ctx.selectedPiece;
    final stockSpec = ctx.stockSpec;
    final tokens = ctx.tokens;
    final operationsChildren:Array<Keyed> = [];
    final allocated = selectedPiece != null
      && selectedPiece.state == "allocated" && selectedPiece.allocationPlanId == selectedPlanId;
    final needsSheet = selectedPiece == null ? "Choose a registered sheet under Stock sheet, or register one, first."
      : null;
    final allocateReason = needsSheet
      ?? (if (selectedPiece == null || selectedPiece.state == "available"
      || allocated) null else if (selectedPiece.state == "allocated") "This sheet is allocated to "
      + selectedPiece.allocationPlanId + "." else "This sheet is " + selectedPiece.state + ".");
    final allocatedReason = needsSheet ?? (if (allocated) null else "Allocate this sheet to the plan first.");
    operationsChildren.push(Keyed("stock-actions",
      Row([Keyed("register", Button("Register sheet…", null, () -> {
        state.clear();
        state.sheetWidth = fmt(stockSpec.width);
        state.sheetHeight = fmt(stockSpec.height);
        state.sheetThickness = fmt(stockSpec.thickness);
        state.registering = true;
      }, !state.registering)),
        Keyed("allocate", button(app, state, Operations, "Allocate", () -> {
      inventory.allocate(selectedPieceId, selectedPlanId);
      return "Allocated " + selectedPieceId + " to " + selectedPlanId;
    }, allocateReason)),
      Keyed("release", button(app, state, Operations, "Release", () -> {
      inventory.cancelAllocation(selectedPieceId, selectedPlanId);
      return "Released " + selectedPieceId;
    }, allocatedReason))], EditorStyles.actionRowStyle())));
    if (state.registering) {
      operationsChildren.push(Keyed("register-sheet",
        registration(app, state, selectedPlan.stockSpecId, stockSpec.lengthUnit)));
    }
    else if (needsSheet != null) {
      operationsChildren.push(Keyed("needs-sheet",
        paragraph(needsSheet, tokens.textSecondary)));
    }

    final confirming = state.confirming;
    if (confirming != null && allocated && confirming.planId == selectedPlanId
      && confirming.pieceId == selectedPieceId) {
      operationsChildren.push(Keyed("confirm-cut",
        cutConfirmation(app, state, selectedPlan, selectedPieceId, validation, problem)));
    }
    else {
      final executions = inventory.record.executions;
      final lastCut = executions.length == 0 ? null : executions[executions.length - 1];
      operationsChildren.push(Keyed("confirm-actions",
        Row([Keyed("confirm", explained(Button("Confirm cut…", null, () -> {
          state.clear();
          state.confirming = {planId: selectedPlanId, pieceId: selectedPieceId};
        }, enabled: allocatedReason == null, accessibilityLabel: "Confirm completed cutting…"), allocatedReason)),
          Keyed("revert-cut", button(app, state, Operations, "Revert last cut", () -> {
        final reverted = inventory.revertLastExecution();
        return "Reverted " + reverted.id + ": " + reverted.consumedPieceId + " is allocated to " + reverted.planId
          + " again";
      }, lastCut == null ? "No cut has been recorded." : null)),
        Keyed("copy-bom", button(app, state, Operations, "Copy parts list", () -> {
        final lines = ["Part\tQuantity\tMaterial"];
        for (requirementReference in selectedPlan.requirements) {
          final item = inventory.requirement(requirementReference.id);
          lines.push(item.partId + "\t" + item.quantity + "\t" + item.materialId);
        }
        app.copyToClipboard(lines.join("\n") + "\n");
        return "Copied " + (lines.length - 1) + " finished parts to the clipboard";
      }))], EditorStyles.actionRowStyle())));
    }
    pushResult(operationsChildren, state, Operations, tokens);
    for (execution in inventory.record.executions) {
      if (execution.planId == selectedPlanId) {
        operationsChildren.push(Keyed("execution-" + execution.id,
          paragraph("Recorded cut " + execution.id + " · consumed " + execution.consumedPieceId, tokens.textPrimary)));
        for (blank in execution.blanks) {
          operationsChildren.push(Keyed("blank-" + blank.id,
            paragraph("Blank " + blank.partId + " · " + fmt(blank.widthMm) + " × " + fmt(blank.heightMm) + " mm · from "
            + blank.sourcePieceId, tokens.textPrimary)));
        }
        for (remnantId in execution.remnantPieceIds) {
          final remnant = inventory.piece(remnantId);
          operationsChildren.push(Keyed("output-remnant-" + remnantId,
            paragraph("Remnant " + remnant.id + " · " + fmt(remnant.width) + " × " + fmt(remnant.height) + " "
            + remnant.lengthUnit + " · " + remnant.state, tokens.textPrimary)));
        }
      }
    }
    return operationsChildren;
  }

  static function buildPlanProperties(app:WorkbenchHost, state:SheetWorkflowState, inventory:SheetInventory,
      selectedPlanId:String, selectedPlan:SheetCutPlan, planningChildren:Array<Keyed>):Array<PropertyDescriptor> {
    final properties:Array<PropertyDescriptor> = [];
    for (placement in selectedPlan.placements) {
      final placementId = placement.id;
      properties.push(planNumber(app, state, inventory, selectedPlanId, {
        id: "placement:" + placementId + ":x",
        label: placementId + " X",
        read: current -> placementValue(current, placementId, "x"),
        write: (current, value) -> setPlacement(current, placementId, "x", value),
        unit: selectedPlan.lengthUnit,
        minimum: 0,
        step: 1
      }));
      properties.push(planNumber(app, state, inventory, selectedPlanId, {
        id: "placement:" + placementId + ":y",
        label: placementId + " Y",
        read: current -> placementValue(current, placementId, "y"),
        write: (current, value) -> setPlacement(current, placementId, "y", value),
        unit: selectedPlan.lengthUnit,
        minimum: 0,
        step: 1
      }));
      properties.push(planNumber(app, state, inventory, selectedPlanId, {
        id: "placement:" + placementId + ":width",
        label: placementId + " blank width",
        read: current -> placementValue(current, placementId, "width"),
        write: (current, value) -> setPlacement(current, placementId, "width", value),
        unit: selectedPlan.lengthUnit,
        minimum: 0.001,
        step: 1
      }));
      properties.push(planNumber(app, state, inventory, selectedPlanId, {
        id: "placement:" + placementId + ":height",
        label: placementId + " blank height",
        read: current -> placementValue(current, placementId, "height"),
        write: (current, value) -> setPlacement(current, placementId, "height", value),
        unit: selectedPlan.lengthUnit,
        minimum: 0.001,
        step: 1
      }));
      final rotationOptions = PropertyDescriptorOptions {
        category = "Part placements",
        recordHistory = false,
        options = [PropertyOption("0", "0°"), PropertyOption("90", "90°")]
      };
      properties.push(PropertyDescriptor("sheet:" + selectedPlanId + ":placement:" + placementId + ":rotation",
        placementId + " rotation", PropertyType.Enum, () -> PropertyValue.Enum('${placement.rotation}'),
        writes(app, state, rotationOptions, (value, _) -> switch value {
          case PropertyValue.Enum(key):
            final rotation = switch Int.parse(key.trim()) {
              case Ok(v): (v:Null<Int>);
              case Err(_): null;
            };
            if (rotation == null) throw "Rotation requires a supported angle";
            final nextRotation = rotation;
            inventory.editPlan(selectedPlanId, plan -> withPlanPlacements(plan, [for (item in plan.placements)
              item.id == placementId ? {
                id: item.id,
                requirementId: item.requirementId,
                x: item.x,
                y: item.y,
                width: item.width,
                height: item.height,
                rotation: nextRotation,
                regionId: item.regionId
              } : item]));
          default:
            throw "Rotation requires a supported angle";
        }), rotationOptions));
    }
    for (index in 0...selectedPlan.cuts.length) {
      final cutId = selectedPlan.cuts[index].id;
      final cutIndex = index;
      properties.push(planNumber(app, state, inventory, selectedPlanId, {
        id: "cut:" + cutId + ":position",
        label: "Cut " + (index + 1) + " position",
        read: current -> cutPosition(current, cutId),
        write: (current, value) -> setCutPosition(current, cutId, value),
        unit: selectedPlan.lengthUnit,
        minimum: 0.001,
        step: 1
      }));
      planningChildren.push(Keyed("cut-order-" + cutId,
        Row([Keyed("cut-id", Text("Cut " + (index + 1) + " · " + cutId)),
        Keyed("move-up", button(app, state, Planning, "↑", () -> {
          moveCut(inventory, selectedPlanId, cutIndex, -1);
          return "Moved " + cutId + " up";
        }, cutIndex > 0 ? null : "This is the first cut.", "Move " + cutId + " up")),
          Keyed("move-down", button(app, state, Planning, "↓", () -> {
        moveCut(inventory, selectedPlanId, cutIndex, 1);
        return "Moved " + cutId + " down";
      }, cutIndex < selectedPlan.cuts.length - 1 ? null : "This is the last cut.", "Move " + cutId + " down"))],
        EditorStyles.actionRowStyle())));
    }
    for (requirementReference in selectedPlan.requirements) {
      final requirementId = requirementReference.id;
      final item = inventory.requirement(requirementId);
      properties.push(requirementNumber(app, state, inventory, {
        id: requirementId,
        field: "quantity",
        label: requirementId + " quantity",
        unit: "",
        minimum: 1,
        step: 1
      }));
      properties.push(requirementNumber(app, state, inventory, {
        id: requirementId,
        field: "blankWidth",
        label: requirementId + " blank width",
        unit: item.lengthUnit,
        minimum: 0.001,
        step: 1
      }));
      properties.push(requirementNumber(app, state, inventory, {
        id: requirementId,
        field: "blankHeight",
        label: requirementId + " blank height",
        unit: item.lengthUnit,
        minimum: 0.001,
        step: 1
      }));
      properties.push(requirementNumber(app, state, inventory, {
        id: requirementId,
        field: "thickness",
        label: requirementId + " thickness",
        unit: item.lengthUnit,
        minimum: 0.001,
        step: 0.1
      }));
      final materialOptions = PropertyDescriptorOptions {category = "Part requirements", recordHistory = false};
      for (material in MaterialLibrary.all()) {
        materialOptions.options.push(PropertyOption(material.id,
          material.name));
      }
      if (inventory.record.customMaterials != null) {
        for (material in inventory.record.customMaterials)
          materialOptions.options.push(PropertyOption(material.id, material.name));
      }
      properties.push(PropertyDescriptor("sheet:" + selectedPlanId + ":requirement:" + requirementId + ":material",
        requirementId + " material", PropertyType.Enum,
        () -> PropertyValue.Enum(inventory.requirement(requirementId).materialId),
        writes(app, state, materialOptions, (value, _) -> switch value {
          case PropertyValue.Enum(key):
            inventory.editRequirement(requirementId, current -> withRequirement(current, materialId: key));
          default:
            throw "Material requires a selection";
        }), materialOptions));
    }
    properties.push(planNumber(app, state, inventory, selectedPlanId, {
      id: "kerf",
      label: "Saw kerf",
      read: current -> current.kerf,
      write: (current, value) -> withPlanSettings(current, value, current.edgeMargin),
      unit: selectedPlan.lengthUnit,
      minimum: 0.001,
      step: 0.1
    }));
    properties.push(planNumber(app, state, inventory, selectedPlanId, {
      id: "edgeMargin",
      label: "Edge margin",
      read: current -> current.edgeMargin,
      write: (current, value) -> withPlanSettings(current, current.kerf, value),
      unit: selectedPlan.lengthUnit,
      minimum: 0,
      step: 1
    }));
    return properties;
  }

  public static function build(app:WorkbenchHost):Null<View> {
    final session = sessionOf(app);
    // The file itself cannot be observed.
    final _ = session.files.revision;
    final path = planPath(app);
    if (path == null) return null;
    if (!std.fs.Files.metadata(path).isOk()) return null;
    var opened:SheetWorkflowState;
    try {
      opened = open(session, path);
    } catch (error:Exception) {
      return Column([
        Keyed("heading", EditorStyles.sectionHeading("Sheet cutting plan", app.themeTokens())),
        Keyed("error", paragraph("Could not open sheet records: " + error.message,
          app.themeTokens().danger))
      ]);
    }
    final state = opened;
    final inventory = state.inventory;
    final tokens = app.themeTokens();
    if (inventory.record.plans.length == 0) return emptyState(app);
    var selectedPlanId = state.planId;
    var hasPlan = false;
    for (plan in inventory.record.plans) {
      if (plan.id == selectedPlanId) hasPlan = true;
    }
    if (!hasPlan) selectedPlanId = inventory.record.plans[0].id;
    final selectedPlan = inventory.plan(selectedPlanId);
    var selectedPieceId = state.pieceId;
    var hasPiece = selectedPieceId == "";
    for (piece in inventory.record.stockPieces) {
      if (piece.id == selectedPieceId) hasPiece = true;
    }
    if (!hasPiece) selectedPieceId = "";
    final selectedPiece:Null<materia.sheet.StockPiece> = selectedPieceId == ""
      ? null : inventory.piece(selectedPieceId);
    final stockSpec = inventory.stockSpec(selectedPlan.stockSpecId);

    final planningChildren:Array<Keyed> = [
      Keyed("heading", EditorStyles.sectionHeading("Cut planning", app.themeTokens())),
      Keyed("saving", paragraph("Changes are saved immediately.", tokens.textSecondary)),
      Keyed("history", historyActions(app, state))
    ];
    final ctx:SheetWorkflowContext = {
      app: app,
      state: state,
      inventory: inventory,
      selectedPlanId: selectedPlanId,
      selectedPlan: selectedPlan,
      selectedPieceId: selectedPieceId,
      selectedPiece: selectedPiece,
      stockSpec: stockSpec,
      tokens: tokens
    };
    appendPlanSelectors(ctx, path, planningChildren);

    var validation:Null<SheetPlanValidation> = null;
    var problem = "";
    try validation = inventory.preview(selectedPlanId, selectedPieceId) catch (error:Exception)
      problem = "Plan could not be validated: " + error.message;
    if (validation != null && !validation.valid) problem = "Plan invalid · " + validation.messages.join(" · ");
    appendLayoutAndActions(ctx, validation, problem, planningChildren);

    final operationsChildren = buildOperationsChildren(ctx, validation, problem);
    final properties = buildPlanProperties(app, state, inventory, selectedPlanId, selectedPlan, planningChildren);
    // Each plan has its own mount, so edited controls reset when another plan is selected.
    planningChildren.push(Keyed("numeric-editors:" + selectedPlanId,
      PropertyInspector(properties, null, null, null, null, "Placements, cuts, and part requirements")));

    final operationsSection:Array<Keyed> = [
      Keyed("operations-heading", EditorStyles.sectionHeading("Operations", app.themeTokens())),
      Keyed("operations-toggle", Button(state.operationsExpanded ? "Hide operations" : "Show operations", null,
        () -> state.operationsExpanded = !state.operationsExpanded))
    ];
    if (state.operationsExpanded) {
      operationsSection.push(Keyed("operations-content",
        Column(operationsChildren, sectionStyle())));
    }
    final children:Array<Keyed> = [
      Keyed("cut-planning-section", Column(planningChildren, sectionStyle())),
      Keyed("operations-section", Column(operationsSection, sectionStyle()))
    ];
    final scrollStyle = EditorStyles.fillStyle();
    scrollStyle.clipHorizontal = true;
    return historyKeys(app, state).modify(ScrollView(Column(children, sectionStyle()), scrollStyle));
  }

  /**
   * The state of the inventory at `path`, opened when the panel first shows it. Kept in the document session's
   * extension map so builds never write observed app fields and separate documents never share panel state.
   */
  static function open(session:SheetWorkflowSession, path:String):SheetWorkflowState {
    final current = session.workflow;
    if (current != null && current.path == path) return current;
    final created = SheetWorkflowState(path, SheetInventory.open(path));
    session.workflow = created;
    return created;
  }

  /**
   * A button that shows the text `action` returns, or the reason it failed, in `section`. `reason`, when there is one,
   * keeps it off and explains why on hover.
   */
  static function button(app:WorkbenchHost,
      state:SheetWorkflowState,
      section:SheetSection,
      label:String,
      action:() -> String,
      ?reason:String,
      ?accessibilityLabel:String):View
    return explained(Button(label, null, () -> attempt(app, state, section, action),
      enabled: reason == null, accessibilityLabel:), reason);

  /** Asks where to save the plan as `kind` ("csv" or "svg"), and shows the path it was saved to. */
  static function exportPlan(app:WorkbenchHost,
      state:SheetWorkflowState, planId:String, pieceId:String, kind:String):Void {
    state.clear();
    try _ = exported(state.inventory, planId, pieceId, kind) catch (error:Exception) {
      fail(app, state, Planning, error.message);
      return;
    }
    final chooser = app.files;
    if (chooser == null) {
      fail(app, state, Planning, "Exporting needs the desktop app's file chooser.");
      return;
    }
    chooser.chooseExport("Export cutting plan", planId + "." + kind, (path, error) -> {
      if (error != null) fail(app, state, Planning, error);
      else if (path != null) {
        final chosen = path;
        attempt(app, state, Planning, () -> {
          AtomicWrite.text(chosen, exported(state.inventory, planId, pieceId, kind));
          return "Saved " + chosen;
        });
      }
      app.invalidateView();
    });
  }

  static function exported(inventory:SheetInventory, planId:String, pieceId:String, kind:String):String {
    final current = inventory.preview(planId, pieceId);
    if (!current.valid) throw "Fix the plan before exporting · " + current.messages.join(" · ");
    final plan = inventory.plan(planId);
    final stock = inventory.stockSpec(plan.stockSpecId);
    final requirements = [for (reference in plan.requirements) inventory.requirement(reference.id)];
    final piece = pieceId == "" ? null : inventory.piece(pieceId);
    return kind == "svg" ? SheetPlanExporter.svg(plan, stock, requirements, current, piece)
      : SheetPlanExporter.csv(plan, stock, requirements, current, piece);
  }

  /** Asks for the measured size of a real sheet, starting from the nominal one. */
  static function registration(app:WorkbenchHost,
      state:SheetWorkflowState, stockSpecId:String, unit:String):Column {
    final tokens = app.themeTokens();
    function register():Void attempt(app, state, Operations, () -> {
      final inventory = state.inventory;
      final width = measured(state.sheetWidth, "width"), height = measured(state.sheetHeight, "height");
      final thickness = measured(state.sheetThickness, "thickness");
      var nextId = "sheet-" + (inventory.record.stockPieces.length + 1);
      while (containsPiece(inventory, nextId)) nextId += "-new";
      final sheet = inventory.registerSheet(nextId, stockSpecId, {
        width: width,
        height: height,
        thickness: thickness,
        lengthUnit: unit
      });
      state.pieceId = sheet.id;
      state.registering = false;
      return "Registered " + sheet.id;
    });
    final rows:Array<Keyed> = [Keyed("question",
      paragraph("Measure the sheet. The fields start at its nominal size.", tokens.textPrimary))];
    function measurement(key:String, label:String, value:String, change:(String) -> Void):Void {
      final name = label + " (" + unit + ")";
      final style = LayoutStyle();
      style.width = LayoutAxis.grow(0, 240);
      rows.push(Keyed(key + "-label", paragraph(name, tokens.textSecondary)));
      rows.push(Keyed(key, TextField(value, change, style, name, onSubmit: _ -> register())));
    }
    measurement("width", "Measured width", state.sheetWidth, value -> state.sheetWidth = value);
    measurement("height", "Measured height", state.sheetHeight, value -> state.sheetHeight = value);
    measurement("thickness", "Measured thickness", state.sheetThickness, value -> state.sheetThickness = value);
    rows.push(Keyed("actions",
      Row([Keyed("add", Button("Add sheet", null, register, variant: ButtonVariant.Primary)),
      Keyed("cancel", Button("Cancel", null, () -> {
        state.clear();
        state.registering = false;
      }))], EditorStyles.actionRowStyle())));
    return Column(rows, sectionStyle());
  }

  static function measured(text:String, name:String):Float {
    final value = Float.parse(text.trim().replace(",", ".")).unwrapOr(Math.NaN);
    if (!Math.isFinite(value) || value <= 0) throw "Enter a positive measured " + name + ".";
    return value;
  }

  static function selectStyle():LayoutStyle {
    final style = LayoutStyle {width = LayoutAxis.grow(0, 420), height = LayoutAxis.fixed(36)};
    return style;
  }

  static function attempt(app:WorkbenchHost,
      state:SheetWorkflowState, section:SheetSection, action:() -> String):Void {
    try {
      final result = action();
      succeed(app, state, section, result);
      app.log("Cutting plan: " + result);
    } catch (error:Exception) fail(app, state, section, error.message);
  }

  static function succeed(app:WorkbenchHost,
      state:SheetWorkflowState, section:SheetSection, result:String):Void {
    // The status bar would otherwise keep showing a failure that no longer holds.
    if (state.failed && app.lastFailureMessage() == "Cutting plan: " + state.message) app.clearFailure();
    state.clear();
    state.section = section;
    state.message = result;
  }

  static function fail(app:WorkbenchHost,
      state:SheetWorkflowState, section:SheetSection, reason:String):Void {
    state.clear();
    state.section = section;
    state.message = reason;
    state.failed = true;
    app.reportFailure("Cutting plan: " + reason);
  }

  static function pushResult(rows:Array<Keyed>,
      state:SheetWorkflowState, section:SheetSection, tokens:ThemeTokens):Void {
    if (state.message != "" && state.section == section) {
      rows.push(Keyed("result",
        paragraph(state.message, state.failed ? tokens.danger : tokens.textSecondary)));
    }
  }

  static function paragraph(text:String, color:Color):Text
    return Text(text, null, color, TextStyleOverride.paragraph(TextWrap.WordCharacter));

  static function explained(button:Button, reason:Null<String>):View
    return reason == null ? button : Tooltip(button, Text(reason), placement: TooltipPlacement.Below);

  static function historyActions(app:WorkbenchHost, state:SheetWorkflowState):Row {
    final undoLabel = state.inventory.undoLabel();
    final redoLabel = state.inventory.redoLabel();
    return Row([
      Keyed("undo", historyButton(app, state, "Undo", undoLabel, () -> undo(state.inventory))),
      Keyed("redo", historyButton(app, state, "Redo", redoLabel, () -> redo(state.inventory)))
    ], EditorStyles.actionRowStyle());
  }

  /** Undo or Redo with a step name short enough for a narrow dock. The full label, IDs included, shows on hover. */
  static function historyButton(app:WorkbenchHost,
      state:SheetWorkflowState, verb:String, step:Null<String>, action:() -> String):View {
    if (step == null) {
      return button(app, state, Planning, verb, action,
        "Nothing to " + verb.toLowerCase() + " in the cutting plan.", verb + " in the cutting plan");
    }
    final name = stepName(step);
    final short = isCutStep(step) ? name : step.split(" ")[0];
    return explained(Button(verb + ": " + short, null,
      () -> attempt(app, state, Planning, action), accessibilityLabel: verb + ": " + name), verb + ": " + step);
  }

  /** A history step as people name it. A recorded cut's ID is generated from the time, so it is left out. */
  static function stepName(step:String):String
    return isCutStep(step) ? step.split(" ")[0] + " cut" : step;

  static function isCutStep(step:String):Bool return step.startsWith("Record ") || step.startsWith("Revert ");

  static function undo(inventory:SheetInventory):String {
    final label = inventory.undoLabel();
    if (label == null) return "Nothing to undo in the cutting plan";
    inventory.undo();
    return "Undid: " + stepName(label);
  }

  static function redo(inventory:SheetInventory):String {
    final label = inventory.redoLabel();
    if (label == null) return "Nothing to redo in the cutting plan";
    inventory.redo();
    return "Redid: " + stepName(label);
  }

  /**
   * Inside the panel the undo keys belong to the cutting plan. They would otherwise change the open document. Escape
   * leaves the open form or confirmation as its Cancel does.
   */
  static function historyKeys(app:WorkbenchHost, state:SheetWorkflowState):RootModifier {
    function route(event:UiEvent):Void {
      if (event.key == UiKey.Escape && event.modifiers.isEmpty() && !event.defaultPrevented
        && (state.registering || state.confirming != null)) {
        state.clear();
        state.registering = false;
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      final command = event.modifiers.contains(UiModifier.Control) || event.modifiers.contains(UiModifier.Super);
      if (!command || event.defaultPrevented || (event.key != UiKey.Z && event.key != UiKey.Y)) return;
      final again = event.key == UiKey.Y || event.modifiers.contains(UiModifier.Shift);
      attempt(app, state, Planning, () -> again ? redo(state.inventory) : undo(state.inventory));
      event.preventDefault();
      event.stopPropagation();
    }
    return RootModifier().on(UiEventKind.KeyDown, route).on(UiEventKind.KeyRepeat, route);
  }

  /** Recording a cut consumes real stock, so it names what changes and takes a second press. */
  static function cutConfirmation(app:WorkbenchHost,
      state:SheetWorkflowState,
      plan:SheetCutPlan,
      pieceId:String,
      validation:Null<SheetPlanValidation>,
      problem:String):Column {
    final tokens = app.themeTokens();
    final blanks = [for (placement in plan.placements) placement.id];
    final remnants:Array<String> = [];
    if (validation != null) {
      for (region in validation.regions) {
        if (region.retained)
          remnants.push(region.id + " (" + fmt(region.widthMm) + " × " + fmt(region.heightMm) + " mm)");
      }
    }
    final rows:Array<Keyed> = [
      Keyed("question", paragraph("Record this cut as finished?", tokens.textPrimary)),
      Keyed("plan", paragraph("Plan: " + plan.id, tokens.textPrimary)),
      Keyed("sheet", paragraph("Stock sheet to consume: " + pieceId, tokens.textPrimary)),
      Keyed("blanks", paragraph("Blanks (" + blanks.length + "): " + blanks.join(", "), tokens.textPrimary)),
      Keyed("remnants", paragraph(remnants.length == 0 ? "Remnants: none"
        : "Remnants (" + remnants.length + "): " + remnants.join(", "), tokens.textPrimary))
    ];
    if (problem != "") rows.push(Keyed("problem", paragraph(problem, tokens.danger)));
    rows.push(Keyed("actions",
      Row([Keyed("cancel", Button("Cancel", null, () -> state.confirming = null)),
      Keyed("record", button(app, state, Operations, "Record cut", () -> {
        final id = "cut-" + plan.id + "-" + '${std.time.DateTime.now().unixSeconds() * 1000.0}';
        final execution = state.inventory.execute(plan.id, pieceId, id, true);
        return "Recorded " + execution.id + ": " + execution.blanks.length + " blanks, "
          + execution.remnantPieceIds.length + " remnants";
      }, problem == "" ? null : "Fix the plan first."))], EditorStyles.actionRowStyle())));
    return Column(rows, sectionStyle());
  }

  /**
   * Routes a property's edits to `apply` and reports refused ones in the panel. The second argument is the key that
   * the steps of one slider drag share.
   */
  static function writes(app:WorkbenchHost,
      state:SheetWorkflowState,
      options:PropertyDescriptorOptions,
      apply:(PropertyValue, Null<String>) -> Void):haxeon.ui.properties.PropertyDescriptor.PropertyWriter {
    options.commit = (_, value, key) -> {
      try apply(value, key) catch (error:Exception) {
        fail(app, state, Planning, error.message);
        return Rejected(error.message);
      }
      succeed(app, state, Planning, "");
      return Applied;
    };
    return (_, value) -> apply(value, null);
  }

  static function stockDescription(inventory:SheetInventory,
      plan:SheetCutPlan, piece:Null<materia.sheet.StockPiece>):String {
    final stock = inventory.stockSpec(plan.stockSpecId);
    if (piece == null) {
      return "Nominal size of " + stock.id + " · " + fmt(stock.width) + " × " + fmt(stock.height)
        + " × " + fmt(stock.thickness) + " " + stock.lengthUnit + " · " + stock.materialId;
    }
    return "Sheet " + piece.id + " · measured " + fmt(piece.width) + " × " + fmt(piece.height) + " × "
      + fmt(piece.thickness) + " " + piece.lengthUnit + " · specification " + stock.id + " · " + stock.materialId;
  }

  static function sectionStyle():LayoutStyle {
    final result = EditorStyles.fillStyle();
    result.height = LayoutAxis.fit();
    result.childGap = 6.0;
    return result;
  }

  static function planNumber(app:WorkbenchHost,
      state:SheetWorkflowState,
      inventory:SheetInventory,
      planId:String,
      spec:{
        id:String,
        label:String,
        read:(SheetCutPlan) -> Float,
        write:(SheetCutPlan, Float) -> SheetCutPlan,
        unit:String,
        minimum:Float,
        step:Float
      }):PropertyDescriptor {
    final id = spec.id;
    final label = spec.label;
    final read = spec.read;
    final write = spec.write;
    final unit = spec.unit;
    final minimum = spec.minimum;
    final step = spec.step;
    final options = PropertyDescriptorOptions {
      category = "Placements and cuts",
      recordHistory = false,
      minimum,
      maximum = 1000000,
      step,
      unit
    };
    return PropertyDescriptor("sheet:" + planId + ":" + id,
      label, PropertyType.Float, () -> PropertyValue.Float(read(inventory.plan(planId))),
      writes(app, state, options, (value, key) -> {
        final number:Float = switch (value) {
          case PropertyValue.Float(next):
            next;
          case PropertyValue.Int(next):
            next;
          default:
            throw label + " requires a number";
        };
        inventory.editPlan(planId, plan -> write(plan, number), key);
      }), options);
  }

  static function placementValue(plan:SheetCutPlan, id:String, field:String):Float {
    for (item in plan.placements) {
      if (item.id == id) {
        return switch field {
          case "x":
            item.x;
          case "y":
            item.y;
          case "width":
            item.width;
          default:
            item.height;
        };
      }
    }
    throw 'Missing placement "$id"';
  }
  static function setPlacement(plan:SheetCutPlan, id:String, field:String, value:Float):SheetCutPlan
    return withPlanPlacements(plan, [for (item in plan.placements) item.id == id ? {
      id: item.id,
      requirementId: item.requirementId,
      x: field == "x" ? value : item.x,
      y: field == "y" ? value : item.y,
      width: field == "width" ? value : item.width,
      height: field != "x" && field != "y" && field != "width" ? value : item.height,
      rotation: item.rotation,
      regionId: item.regionId
    } : item]);
  static function cutPosition(plan:SheetCutPlan, id:String):Float {
    for (item in plan.cuts) {
      if (item.id == id) return item.position;
    }
    throw 'Missing cut "$id"';
  }
  static function setCutPosition(plan:SheetCutPlan, id:String, value:Float):SheetCutPlan
    return withPlanCuts(plan, [for (item in plan.cuts) item.id == id ? {
      id: item.id,
      regionId: item.regionId,
      axis: item.axis,
      position: value,
      firstRegionId: item.firstRegionId,
      secondRegionId: item.secondRegionId
    } : item]);

  static function requirementNumber(app:WorkbenchHost,
      state:SheetWorkflowState,
      inventory:SheetInventory,
      spec:{
        id:String,
        field:String,
        label:String,
        unit:String,
        minimum:Float,
        step:Float
      }):PropertyDescriptor {
    final id = spec.id;
    final field = spec.field;
    final label = spec.label;
    final unit = spec.unit;
    final minimum = spec.minimum;
    final step = spec.step;
    final options = PropertyDescriptorOptions {
      category = "Part requirements",
      recordHistory = false,
      minimum,
      maximum = 1000000,
      step
    };
    if (unit != "") options.unit = unit;
    return PropertyDescriptor("sheet:requirement:" + id + ":" + field,
      label, PropertyType.Float, () -> PropertyValue.Float(requirementValue(inventory.requirement(id),
      field)), writes(app, state, options, (value, key) -> {
        final number:Float = switch (value) {
          case PropertyValue.Float(next):
            next;
          case PropertyValue.Int(next):
            next;
          default:
            throw label + " requires a number";
        };
        if (field == "quantity" && number != Math.ffloor(number)) throw "Quantity must be a whole number";
        inventory.editRequirement(id, item -> setRequirementValue(item, field, number), key);
      }), options);
  }

  static function requirementValue(item:SheetPartRequirement, field:String):Float return switch field {
    case "quantity":
      item.quantity;
    case "blankWidth":
      item.blankWidth;
    case "blankHeight":
      item.blankHeight;
    default:
      item.thickness;
  };
  static function setRequirementValue(item:SheetPartRequirement, field:String, value:Float):SheetPartRequirement
    return switch field {
      case "quantity":
        withRequirement(item, quantity: value.toInt());
      case "blankWidth":
        withRequirement(item, blankWidth: value);
      case "blankHeight":
        withRequirement(item, blankHeight: value);
      default:
        withRequirement(item, thickness: value);
    };

  static function withPlanSettings(plan:SheetCutPlan, kerf:Float, edgeMargin:Float):SheetCutPlan return {
    schemaVersion: plan.schemaVersion,
    id: plan.id,
    revision: plan.revision,
    stockSpecId: plan.stockSpecId,
    stockSpecRevision: plan.stockSpecRevision,
    stockSpecFingerprint: plan.stockSpecFingerprint,
    lengthUnit: plan.lengthUnit,
    kerf: kerf,
    edgeMargin: edgeMargin,
    requirements: plan.requirements,
    placements: plan.placements,
    cuts: plan.cuts,
    retainedRegionIds: plan.retainedRegionIds,
    layout: plan.layout,
    batchId: plan.batchId,
    sheetIndex: plan.sheetIndex,
    nestGap: plan.nestGap,
    freePlacements: plan.freePlacements,
    remnants: plan.remnants
  };

  static function withPlanPlacements(plan:SheetCutPlan,
      placements:Array<materia.sheet.SheetPartPlacement>):SheetCutPlan return {
        schemaVersion: plan.schemaVersion,
        id: plan.id,
        revision: plan.revision,
        stockSpecId: plan.stockSpecId,
        stockSpecRevision: plan.stockSpecRevision,
        stockSpecFingerprint: plan.stockSpecFingerprint,
        lengthUnit: plan.lengthUnit,
        kerf: plan.kerf,
        edgeMargin: plan.edgeMargin,
        requirements: plan.requirements,
        placements: placements,
        cuts: plan.cuts,
        retainedRegionIds: plan.retainedRegionIds,
        layout: plan.layout,
        batchId: plan.batchId,
        sheetIndex: plan.sheetIndex,
        nestGap: plan.nestGap,
        freePlacements: plan.freePlacements,
        remnants: plan.remnants
      };

  static function withPlanCuts(plan:SheetCutPlan, cuts:Array<materia.sheet.SheetCut>):SheetCutPlan return {
    schemaVersion: plan.schemaVersion,
    id: plan.id,
    revision: plan.revision,
    stockSpecId: plan.stockSpecId,
    stockSpecRevision: plan.stockSpecRevision,
    stockSpecFingerprint: plan.stockSpecFingerprint,
    lengthUnit: plan.lengthUnit,
    kerf: plan.kerf,
    edgeMargin: plan.edgeMargin,
    requirements: plan.requirements,
    placements: plan.placements,
    cuts: cuts,
    retainedRegionIds: plan.retainedRegionIds,
    layout: plan.layout,
    batchId: plan.batchId,
    sheetIndex: plan.sheetIndex,
    nestGap: plan.nestGap,
    freePlacements: plan.freePlacements,
    remnants: plan.remnants
  };

  static function withRequirement(item:SheetPartRequirement, ?quantity:Int, ?materialId:String, ?thickness:Float,
      ?blankWidth:Float, ?blankHeight:Float):SheetPartRequirement return {
        id: item.id,
        revision: item.revision,
        partId: item.partId,
        partRevision: item.partRevision,
        quantity: quantity ?? item.quantity,
        materialId: materialId ?? item.materialId,
        lengthUnit: item.lengthUnit,
        thickness: thickness ?? item.thickness,
        thicknessToleranceMinus: item.thicknessToleranceMinus,
        thicknessTolerancePlus: item.thicknessTolerancePlus,
        blankWidth: blankWidth ?? item.blankWidth,
        blankHeight: blankHeight ?? item.blankHeight,
        widthToleranceMinus: item.widthToleranceMinus,
        widthTolerancePlus: item.widthTolerancePlus,
        heightToleranceMinus: item.heightToleranceMinus,
        heightTolerancePlus: item.heightTolerancePlus,
        allowedRotations: item.allowedRotations,
        directionConstraint: item.directionConstraint,
        shape: item.shape,
        allowedAngles: item.allowedAngles
      };

  static function moveCut(inventory:SheetInventory,
      planId:String, index:Int, delta:Int):Void inventory.editPlan(planId, plan -> {
        final target = index + delta;
        if (target < 0 || target >= plan.cuts.length) return plan;
        final cuts = plan.cuts.copy();
        final cut = cuts.splice(index, 1)[0];
        cuts.insert(target, cut);
        return withPlanCuts(plan, cuts);
      });
  static function containsPiece(inventory:SheetInventory, id:String):Bool {
    for (piece in inventory.record.stockPieces) {
      if (piece.id == id) return true;
    }
    return false;
  }
  static function fmt(value:Float):String return '${value.roundTo(3)}';
}

private typedef SheetWorkflowContext = {
  app:WorkbenchHost,
  state:SheetWorkflowState,
  inventory:SheetInventory,
  selectedPlanId:String,
  selectedPlan:SheetCutPlan,
  selectedPieceId:String,
  selectedPiece:Null<materia.sheet.StockPiece>,
  stockSpec:materia.sheet.SheetStockSpec,
  tokens:ThemeTokens
}
