package materia.machine.pressbrake.ui;

import app.core.ui.EditorStyles;
import app.core.ui.EditorWorkspaceLayout;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.View;
import haxeon.ui.properties.PropertyInspector;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.scroll.ScrollView;
import materia.project.AtomicWrite;
import materia.sheet.SheetCutPlan;
import materia.sheet.SheetInventory;
import materia.sheet.SheetPlanExporter;
import materia.sheet.SheetPlanValidation;
import materia.sheet.SheetPlanValidator;
import materia.sheet.SheetProjectCodec;
import materia.sheet.SheetProjectRecord;
import std.Observable;
import app.core.ui.StudioPanel;
import materia.machine.pressbrake.ui.SheetWorkflowState;
import materia.machine.pressbrake.ui.SheetCutPlanCanvas.SheetDrawing;
import materia.machine.pressbrake.ui.SheetOperationsSection.SheetWorkflowContext;
import materia.machine.pressbrake.ui.SheetOperationsSection;

/** Counts the plan files created or read again here, so that views of them are built again. */
private class SheetPlanFiles implements Observable {
  public var revision = 0;

  public function new() {}
}

/** What the panel keeps per document session between frames. */
class SheetWorkflowSession implements std.Disposable {
  internal var workflow:Null<SheetWorkflowState> = null;
  public final files = SheetPlanFiles();

  public function new() {}

  public function dispose():Void workflow = null;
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
    return StudioPanel.card([
      Keyed("heading", StudioPanel.sectionBar("Sheet cutting plan", app.themeTokens())),
      Keyed("empty", SheetWorkflowFeedback.paragraph("This project has no cutting plan.", tokens.textPrimary)),
      Keyed("how", SheetWorkflowFeedback.paragraph(path == null
        ? "A cutting plan is a file beside its project. Save the project first, then create the plan here."
        : "Creates " + path + " with one birch plywood sheet to start from.", tokens.textSecondary)),
      Keyed("action", action)
    ]);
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
    planningChildren.push(Keyed("plan-label", SheetWorkflowFeedback.paragraph("Cutting plan", tokens.textSecondary)));
    planningChildren.push(Keyed("plan-select", Select<String>(planOptions, selectedPlanId, value -> {
      state.planId = value;
      state.clear();
    }, selectStyle(), accessibilityLabel: "Cutting plan")));
    final pieceOptions:Array<SelectOption<String>> = [SelectOption<String>("nominal",
      "Nominal stock · " + SheetWorkflowFeedback.fmt(stockSpec.width) + " × "
      + SheetWorkflowFeedback.fmt(stockSpec.height) + " " + stockSpec.lengthUnit, "")];
    for (piece in inventory.record.stockPieces) {
      pieceOptions.push(SelectOption<String>(piece.id,
        piece.id + " · " + piece.state + " · measured " + SheetWorkflowFeedback.fmt(piece.width) + " × "
        + SheetWorkflowFeedback.fmt(piece.height) + " "
        + piece.lengthUnit, piece.id));
    }
    planningChildren.push(Keyed("source-label", SheetWorkflowFeedback.paragraph("Stock sheet", tokens.textSecondary)));
    planningChildren.push(Keyed("source-select", Select<String>(pieceOptions, selectedPieceId, value -> {
      state.pieceId = value;
      state.clear();
    }, selectStyle(), accessibilityLabel: "Stock sheet")));
    planningChildren.push(Keyed("stock-description",
      SheetWorkflowFeedback.paragraph(stockDescription(inventory, selectedPlan, selectedPiece), tokens.textSecondary)));
    for (requirementReference in selectedPlan.requirements) {
      final item = inventory.requirement(requirementReference.id);
      planningChildren.push(Keyed("finished-bom-" + item.id,
        SheetWorkflowFeedback.paragraph("Finished part · " + item.partId + " rev " + item.partRevision + " · quantity "
        + item.quantity,
        tokens.textPrimary)));
    }
    if (selectedPlan.requirements.length == 0) {
      planningChildren.push(Keyed("no-parts",
        SheetWorkflowFeedback.paragraph("This plan has no parts yet. Add requirements and placements to " + path
        + ", then reload it.",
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
      problem != "" ? SheetWorkflowFeedback.paragraph(problem, tokens.danger)
      : SheetWorkflowFeedback.paragraph("Plan valid · area balance "
      + SheetWorkflowFeedback.fmt(validation == null ? 0.0 : validation.areaBalanceErrorMm2) + " mm²",
      tokens.textPrimary)));
    final sheetUnit = selectedPiece == null ? stockSpec.lengthUnit : selectedPiece.lengthUnit;
    planningChildren.push(Keyed("layout", SheetDrawing(selectedPlan,
      SheetPlanValidator.millimetres(selectedPiece == null ? stockSpec.width : selectedPiece.width, sheetUnit),
      SheetPlanValidator.millimetres(selectedPiece == null ? stockSpec.height : selectedPiece.height, sheetUnit),
      validation)));
    planningChildren.push(Keyed("layout-key",
      SheetWorkflowFeedback.paragraph("Numbered: blanks, listed below · red: saw cuts · green: remnants to keep · origin at the lower left",
      tokens.textSecondary)));
    for (index in 0...selectedPlan.placements.length) {
      final placement = selectedPlan.placements[index];
      planningChildren.push(Keyed("placement-line-" + placement.id,
        SheetWorkflowFeedback.paragraph('${index + 1} · ${placement.id} · at (${SheetWorkflowFeedback.fmt(placement.x)}, ${SheetWorkflowFeedback.fmt(placement.y)}) · ${SheetWorkflowFeedback.fmt(placement.width)} × ${SheetWorkflowFeedback.fmt(placement.height)} ${selectedPlan.lengthUnit} · ${placement.rotation}°',
        tokens.textPrimary)));
    }
    final freeBlanks = selectedPlan.freePlacements;
    if (freeBlanks != null) {
      for (index in 0...freeBlanks.length) {
        planningChildren.push(Keyed("placement-line-"
          + freeBlanks[index].id,
          SheetWorkflowFeedback.paragraph('${index + 1} · ${freeBlanks[index].id}', tokens.textPrimary)));
      }
    }
    if (validation != null) {
      for (region in validation.regions) {
        if (region.retained) {
          planningChildren.push(Keyed("remnant-" + region.id,
            SheetWorkflowFeedback.paragraph('Remnant ${region.id} · ${SheetWorkflowFeedback.fmt(region.widthMm)} × ${SheetWorkflowFeedback.fmt(region.heightMm)} mm',
            tokens.textPrimary)));
        }
      }
    }
    planningChildren.push(Keyed("planning-actions",
      Row([Keyed("validate", SheetWorkflowFeedback.button(app, state, Planning, "Validate", () -> {
        final result = inventory.preview(selectedPlanId, selectedPieceId);
        if (!result.valid) throw "Plan is invalid · " + result.messages.join(" · ");
        return "Plan is valid · area balance " + SheetWorkflowFeedback.fmt(result.areaBalanceErrorMm2) + " mm²";
      })),
        Keyed("refresh", SheetWorkflowFeedback.button(app, state, Planning, "Refresh references", () -> {
      inventory.revalidatePlan(selectedPlanId);
      return "References refreshed";
    })),
      Keyed("export-csv",
      Button("Export CSV…", null, () -> exportPlan(app, state, selectedPlanId, selectedPieceId, "csv"))),
      Keyed("export-svg",
      Button("Export SVG…", null, () -> exportPlan(app, state, selectedPlanId, selectedPieceId, "svg")))],
      EditorStyles.actionRowStyle())));
    SheetWorkflowFeedback.pushResult(planningChildren, state, Planning, tokens);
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
        Keyed("heading", StudioPanel.sectionBar("Sheet cutting plan", app.themeTokens())),
        Keyed("error", SheetWorkflowFeedback.paragraph("Could not open sheet records: " + error.message,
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
      Keyed("heading", StudioPanel.sectionBar("Cut planning", app.themeTokens())),
      Keyed("saving", SheetWorkflowFeedback.paragraph("Changes are saved immediately.", tokens.textSecondary)),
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

    final operationsChildren = SheetOperationsSection.buildOperationsChildren(ctx, validation, problem);
    final properties = SheetPlanProperties.buildPlanProperties(app, state, inventory, selectedPlanId, selectedPlan,
      planningChildren);
    // Each plan has its own mount, so edited controls reset when another plan is selected.
    planningChildren.push(Keyed("numeric-editors:" + selectedPlanId,
      PropertyInspector(properties, null, null, null, null, "Placements, cuts, and part requirements")));

    final operationsSection:Array<Keyed> = [
      Keyed("operations-heading", StudioPanel.sectionBar("Operations", app.themeTokens())),
      Keyed("operations-toggle", Button(state.operationsExpanded ? "Hide operations" : "Show operations", null,
        () -> state.operationsExpanded = !state.operationsExpanded))
    ];
    if (state.operationsExpanded) {
      operationsSection.push(Keyed("operations-content",
        StudioPanel.card(operationsChildren)));
    }
    final children:Array<Keyed> = [
      Keyed("cut-planning-section", Column(planningChildren, SheetWorkflowFeedback.sectionStyle())),
      Keyed("operations-section", Column(operationsSection, SheetWorkflowFeedback.sectionStyle()))
    ];
    final scrollStyle = EditorStyles.fillStyle();
    scrollStyle.clipHorizontal = true;
    return historyKeys(app,
      state).modify(ScrollView(Column(children, SheetWorkflowFeedback.sectionStyle()), scrollStyle));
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

  /** Asks where to save the plan as `kind` ("csv" or "svg"), and shows the path it was saved to. */
  static function exportPlan(app:WorkbenchHost,
      state:SheetWorkflowState, planId:String, pieceId:String, kind:String):Void {
    state.clear();
    try _ = exported(state.inventory, planId, pieceId, kind) catch (error:Exception) {
      SheetWorkflowFeedback.fail(app, state, Planning, error.message);
      return;
    }
    final chooser = app.files;
    if (chooser == null) {
      SheetWorkflowFeedback.fail(app, state, Planning, "Exporting needs the desktop app's file chooser.");
      return;
    }
    chooser.chooseExport("Export cutting plan", planId + "." + kind, (path, error) -> {
      if (error != null) SheetWorkflowFeedback.fail(app, state, Planning, error);
      else if (path != null) {
        final chosen = path;
        SheetWorkflowFeedback.attempt(app, state, Planning, () -> {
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

  static function selectStyle():LayoutStyle {
    final style = LayoutStyle {width = LayoutAxis.grow(0, 420), height = LayoutAxis.fixed(36)};
    return style;
  }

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
      return SheetWorkflowFeedback.button(app, state, Planning, verb, action,
        "Nothing to " + verb.toLowerCase() + " in the cutting plan.", verb + " in the cutting plan");
    }
    final name = stepName(step);
    final short = isCutStep(step) ? name : step.split(" ")[0];
    return SheetWorkflowFeedback.explained(Button(verb + ": " + short, null,
      () -> SheetWorkflowFeedback.attempt(app, state, Planning, action), accessibilityLabel: verb + ": " + name),
      verb + ": " + step);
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
      SheetWorkflowFeedback.attempt(app, state, Planning, () -> again ? redo(state.inventory) : undo(state.inventory));
      event.preventDefault();
      event.stopPropagation();
    }
    return RootModifier().on(UiEventKind.KeyDown, route).on(UiEventKind.KeyRepeat, route);
  }

  static function stockDescription(inventory:SheetInventory,
      plan:SheetCutPlan, piece:Null<materia.sheet.StockPiece>):String {
    final stock = inventory.stockSpec(plan.stockSpecId);
    if (piece == null) {
      return "Nominal size of " + stock.id + " · " + SheetWorkflowFeedback.fmt(stock.width) + " × "
        + SheetWorkflowFeedback.fmt(stock.height)
        + " × " + SheetWorkflowFeedback.fmt(stock.thickness) + " " + stock.lengthUnit + " · " + stock.materialId;
    }
    return "Sheet " + piece.id + " · measured " + SheetWorkflowFeedback.fmt(piece.width) + " × "
      + SheetWorkflowFeedback.fmt(piece.height) + " × "
      + SheetWorkflowFeedback.fmt(piece.thickness) + " " + piece.lengthUnit + " · specification " + stock.id + " · "
      + stock.materialId;
  }
}
