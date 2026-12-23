package app.editor;

import haxeon.ui.Path;

import haxeon.ui.LayoutAxis;
import haxeon.ui.Color;
import haxeon.ui.LayoutStyle;
import haxeon.ui.theme.ThemeTokens;
import materia.project.MaterialLibrary;
import materia.sheet.SheetCutPlan;
import materia.sheet.SheetInventory;
import materia.sheet.SheetPartRequirement;
import materia.sheet.SheetPlanExporter;
import materia.sheet.SheetPlanValidation;
import materia.sheet.SheetPlanValidator;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import haxeon.ui.properties.PropertyValue.PropertyType;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.properties.PropertyInspector;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import materia.project.AtomicWrite;
import app.Main.ReferenceEditorApp;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiKey;
import haxeon.ui.properties.PropertyDescriptor.PropertyEditResult;
import std.Observable;

/** Where an action's button is, and so where its result shows. */
private enum SheetSection {
  Planning;
  Operations;
}

/** What the panel shows beside its actions for one opened inventory. */
private class SheetWorkflowState implements Observable {
  public final path:String;
  public final inventory:SheetInventory;

  /** The chosen plan and sheet. The first plan and nominal stock stand in for one that is not there. */
  public var planId = "";
  public var pieceId = "";
  public var operationsExpanded = false;
  public var section:SheetSection = Planning;
  public var message = "";
  public var failed = false;

  /** The plan and sheet whose finished cut waits for "Record cut". */
  public var confirming:Null<{planId:String, pieceId:String}> = null;

  public function new(path:String, inventory:SheetInventory) {
    this.path = path;
    this.inventory = inventory;
  }

  public function clear():Void {
    message = "";
    failed = false;
    confirming = null;
  }
}

/** Stock selection, manual plan editing, validation, exports, and cut confirmation in Materia. */
@:access(app.Main.ReferenceEditorApp) class SheetWorkflowPanel {
  static var workflow:Null<SheetWorkflowState> = null;

  public static function build(app:ReferenceEditorApp):Null<haxeon.ui.core.View> {
    var projectReference = app.session.projectReference;
    if (projectReference == null) return null;
    var path = projectReference + ".sheet.json";
    if (!std.fs.Files.metadata(path).isOk()) return null;
    var opened:SheetWorkflowState;
    try {
      opened = open(path);
    } catch (error:Exception) {
      return new Column([
        new Keyed("heading", new Text("SHEET CUTTING PLAN")),
        new Keyed("error", paragraph("Could not open sheet records: " + error.message,
          app.appearance.theme.tokens.danger))
      ]);
    }
    var state = opened, inventory = state.inventory;
    var tokens = app.appearance.theme.tokens;
    if (inventory.record.plans.length == 0) return new Column([
      new Keyed("heading", new Text("SHEET CUTTING PLAN")),
      new Keyed("empty", new Text("This project has no cutting plans."))
    ]);
    var selectedPlanId = state.planId;
    var hasPlan = false;
    for (plan in inventory.record.plans) if (plan.id == selectedPlanId) hasPlan = true;
    if (!hasPlan) selectedPlanId = inventory.record.plans[0].id;
    var selectedPlan = inventory.plan(selectedPlanId);
    var selectedPieceId = state.pieceId;
    var hasPiece = selectedPieceId == "";
    for (piece in inventory.record.stockPieces) if (piece.id == selectedPieceId) hasPiece = true;
    if (!hasPiece) selectedPieceId = "";
    var selectedPiece:Null<materia.sheet.StockPiece> = selectedPieceId == "" ? null : inventory.piece(selectedPieceId);

    var planningChildren:Array<Keyed> = [
      new Keyed("heading", new Text("Cut planning")),
      new Keyed("saving", paragraph("Changes are saved immediately.", tokens.textSecondary)),
      new Keyed("history", historyActions(app, state))
    ];
    var operationsChildren:Array<Keyed> = [];
    var planOptions = [for (plan in inventory.record.plans) new SelectOption<String>(plan.id, plan.id, plan.id)];
    planningChildren.push(new Keyed("plan-select",
      new Select<String>(planOptions, selectedPlanId, value -> {
        state.planId = value;
        state.clear();
      })));
    var pieceOptions:Array<SelectOption<String>> = [];
    var stockSpec = inventory.stockSpec(selectedPlan.stockSpecId);
    pieceOptions.push(new SelectOption<String>("nominal",
      "Nominal stock · " + fmt(stockSpec.width) + " × " + fmt(stockSpec.height) + " " + stockSpec.lengthUnit,
      ""));
    for (piece in inventory.record.stockPieces) pieceOptions.push(new SelectOption<String>(piece.id,
      piece.id
      + " · " + piece.state + " · measured " + fmt(piece.width) + " × " + fmt(piece.height) + " " + piece.lengthUnit,
      piece.id));
    planningChildren.push(new Keyed("source-select",
      new Select<String>(pieceOptions, selectedPieceId, value -> {
        state.pieceId = value;
        state.clear();
      })));
    planningChildren.push(new Keyed("stock-description",
      new Text(stockDescription(inventory,
      selectedPlan,
      selectedPieceId == "" ? null : inventory.piece(selectedPieceId)))));
    for (requirementReference in selectedPlan.requirements) {
      var item = inventory.requirement(requirementReference.id);
      planningChildren.push(new Keyed("finished-bom-" + item.id,
        new Text("Finished-part BOM · " + item.partId + " rev " + item.partRevision + " · quantity " + item.quantity)));
    }
    var canAllocate = selectedPiece != null && (selectedPiece.state == "available"
      || (selectedPiece.state == "allocated" && selectedPiece.allocationPlanId == selectedPlanId));
    var canRelease = selectedPiece != null
      && selectedPiece.state == "allocated" && selectedPiece.allocationPlanId == selectedPlanId;
    var canComplete = canRelease;
    operationsChildren.push(new Keyed("stock-actions",
      new Row([new Keyed("register", button(app, state, Operations, "Register sheet", () -> {
        var nextId = "sheet-" + (inventory.record.stockPieces.length + 1);
        while (containsPiece(inventory, nextId)) nextId += "-new";
        var sheet = inventory.registerSheet(nextId, selectedPlan.stockSpecId);
        state.pieceId = sheet.id;
        return "Registered " + sheet.id;
      })),
        new Keyed("allocate", button(app, state, Operations, "Allocate", () -> {
      inventory.allocate(selectedPieceId, selectedPlanId);
      return "Allocated " + selectedPieceId + " to " + selectedPlanId;
    }, canAllocate)),
      new Keyed("release", button(app, state, Operations, "Release", () -> {
      inventory.cancelAllocation(selectedPieceId, selectedPlanId);
      return "Released " + selectedPieceId;
    }, canRelease))], ReferenceEditorApp.actionRowStyle())));

    var validation:Null<SheetPlanValidation> = null;
    var problem = "";
    try validation = inventory.preview(selectedPlanId, selectedPieceId) catch (error:Exception)
      problem = "Plan could not be validated: " + error.message;
    if (validation != null && !validation.valid) problem = "Plan invalid · " + validation.messages.join(" · ");
    planningChildren.push(new Keyed("validation",
      problem != "" ? paragraph(problem, tokens.danger) : new Text("Plan valid · area balance "
      + fmt(validation == null ? 0.0 : validation.areaBalanceErrorMm2) + " mm²")));
    if (validation != null) for (region in validation.regions) if (region.retained)
      planningChildren.push(new Keyed("remnant-" + region.id,
      new Text('Remnant ${region.id} · ${fmt(region.widthMm)} × ${fmt(region.heightMm)} mm')));
    if (validation != null) planningChildren.push(new Keyed("layout-preview",
      new Text(layoutPreview(selectedPlan, stockSpec,
      selectedPieceId == "" ? null : inventory.piece(selectedPieceId)))));
    for (placement in selectedPlan.placements) planningChildren.push(new Keyed("placement-line-" + placement.id,
      new Text('${placement.id} · (${fmt(placement.x)}, ${fmt(placement.y)}) · ${fmt(placement.width)} × ${fmt(placement.height)} ${selectedPlan.lengthUnit} · ${placement.rotation}°')));

    planningChildren.push(new Keyed("planning-actions",
      new Row([new Keyed("validate", button(app, state, Planning, "Validate", () -> {
        var result = inventory.preview(selectedPlanId, selectedPieceId);
        if (!result.valid) throw "Plan is invalid · " + result.messages.join(" · ");
        return "Plan is valid · area balance " + fmt(result.areaBalanceErrorMm2) + " mm²";
      })),
        new Keyed("refresh", button(app, state, Planning, "Refresh references", () -> {
      inventory.revalidatePlan(selectedPlanId);
      return "References refreshed";
    })),
      new Keyed("export", button(app, state, Planning, "Export CSV + SVG", () -> {
      var current = inventory.preview(selectedPlanId, selectedPieceId);
      if (!current.valid) throw "Fix the plan before exporting · " + current.messages.join(" · ");
      var stock = inventory.stockSpec(selectedPlan.stockSpecId);
      var requirements =
        [for (requirementReference in selectedPlan.requirements) inventory.requirement(requirementReference.id)];
      var folder = std.fs.Path.of(path).parent();
      var prefix = std.fs.Path.of(folder == null ? "" : folder.toString()).join(selectedPlan.id).toString();
      AtomicWrite.text(prefix + ".csv",
        SheetPlanExporter.csv(selectedPlan, stock, requirements, current, selectedPiece));
      AtomicWrite.text(prefix + ".svg",
        SheetPlanExporter.svg(selectedPlan, stock, requirements, current, selectedPiece));
      return "Exported " + prefix + ".csv and .svg";
    }))], ReferenceEditorApp.actionRowStyle())));
    pushResult(planningChildren, state, Planning, tokens);

    var confirming = state.confirming;
    if (confirming != null && canComplete && confirming.planId == selectedPlanId
      && confirming.pieceId == selectedPieceId) operationsChildren.push(new Keyed("confirm-cut",
      cutConfirmation(app, state, selectedPlan, selectedPieceId, validation, problem)));
    else {
      var executions = inventory.record.executions;
      var lastCut = executions.length == 0 ? null : executions[executions.length - 1];
      operationsChildren.push(new Keyed("confirm-actions",
        new Row([new Keyed("confirm", new Button("Confirm completed cutting…", null, () -> {
          state.clear();
          state.confirming = {planId: selectedPlanId, pieceId: selectedPieceId};
        }, enabled: canComplete)),
          new Keyed("revert-cut", button(app, state, Operations, "Revert last cut", () -> {
        var reverted = inventory.revertLastExecution();
        return "Reverted " + reverted.id + ": " + reverted.consumedPieceId + " is allocated to " + reverted.planId
          + " again";
      }, lastCut != null)),
        new Keyed("revalidate-bom", button(app, state, Operations, "Copy finished BOM to log", () -> {
        var lines:Array<String> = [];
        for (requirementReference in selectedPlan.requirements) {
          var item = inventory.requirement(requirementReference.id);
          lines.push(item.partId + "," + item.quantity + "," + item.materialId);
        }
        return "Finished BOM (part, quantity, material): " + lines.join(" · ");
      }))], ReferenceEditorApp.actionRowStyle())));
    }
    pushResult(operationsChildren, state, Operations, tokens);

    var properties:Array<PropertyDescriptor> = [];
    for (placement in selectedPlan.placements) {
      var placementId = placement.id;
      properties.push(planNumber(app,
        state,
        inventory,
        selectedPlanId,
        "placement:" + placementId + ":x",
        placementId + " X",
        current -> placementValue(current, placementId, "x"),
        (current, value) -> setPlacement(current, placementId, "x", value),
        selectedPlan.lengthUnit,
        0,
        1));
      properties.push(planNumber(app,
        state,
        inventory,
        selectedPlanId,
        "placement:" + placementId + ":y",
        placementId + " Y",
        current -> placementValue(current, placementId, "y"),
        (current, value) -> setPlacement(current, placementId, "y", value),
        selectedPlan.lengthUnit,
        0,
        1));
      properties.push(planNumber(app,
        state,
        inventory,
        selectedPlanId,
        "placement:" + placementId + ":width",
        placementId + " blank width",
        current -> placementValue(current, placementId, "width"),
        (current, value) -> setPlacement(current, placementId, "width", value),
        selectedPlan.lengthUnit,
        0.001,
        1));
      properties.push(planNumber(app,
        state,
        inventory,
        selectedPlanId,
        "placement:" + placementId + ":height",
        placementId + " blank height",
        current -> placementValue(current, placementId, "height"),
        (current, value) -> setPlacement(current, placementId, "height", value),
        selectedPlan.lengthUnit,
        0.001,
        1));
      var rotationOptions = new PropertyDescriptorOptions();
      rotationOptions.category = "Part placements";
      rotationOptions.recordHistory = false;
      rotationOptions.options = [new PropertyOption("0", "0°"), new PropertyOption("90", "90°")];
      properties.push(new PropertyDescriptor("sheet:" + selectedPlanId + ":placement:" + placementId + ":rotation",
        placementId + " rotation",
        PropertyType.Enum, () -> PropertyValue.Enum('${placement.rotation}'),
        writes(app, state, rotationOptions, (value, _) -> switch (value) {
          case PropertyValue.Enum(key):
            var rotation = (switch Int.parse(key.trim()) {
              case Ok(v): (v:Null<Int>);
              case Err(_): null;
            });
            if (rotation == null) throw "Rotation requires a supported angle";
            final nextRotation = rotation;
            inventory.editPlan(selectedPlanId, plan -> {
              for (item in plan.placements) if (item.id == placementId) item.rotation = nextRotation;
            });

          default:
            throw "Rotation requires a supported angle";
        }), rotationOptions));
    }
    for (index in 0...selectedPlan.cuts.length) {
      var cutId = selectedPlan.cuts[index].id, cutIndex = index;
      properties.push(planNumber(app,
        state,
        inventory,
        selectedPlanId,
        "cut:" + cutId + ":position",
        "Cut " + (index + 1) + " position",
        current -> cutPosition(current, cutId),
        (current, value) -> setCutPosition(current, cutId, value),
        selectedPlan.lengthUnit,
        0.001,
        1));
      planningChildren.push(new Keyed("cut-order-" + cutId,
        new Row([new Keyed("cut-id", new Text((index + 1) + " · " + cutId)),
        new Keyed("move-up",
        button(app, state, Planning, "↑", () -> {
          moveCut(inventory, selectedPlanId, cutIndex, -1);
          return "Moved " + cutId + " up";
        }, cutIndex > 0)),
          new Keyed("move-down",
          button(app, state, Planning, "↓", () -> {
        moveCut(inventory, selectedPlanId, cutIndex, 1);
        return "Moved " + cutId + " down";
      }, cutIndex < selectedPlan.cuts.length - 1))],
        ReferenceEditorApp.actionRowStyle())));
    }
    for (requirementReference in selectedPlan.requirements) {
      var requirementId = requirementReference.id;
      var item = inventory.requirement(requirementId);
      planningChildren.push(new Keyed("requirement-link-" + requirementId,
        new Text(item.partId + " · part revision " + item.partRevision + " · quantity " + item.quantity)));
      properties.push(requirementNumber(app,
        state,
        inventory,
        requirementId,
        "quantity",
        requirementId + " quantity",
        "",
        1,
        1));
      properties.push(requirementNumber(app,
        state,
        inventory,
        requirementId,
        "blankWidth",
        requirementId + " blank width",
        item.lengthUnit,
        0.001,
        1));
      properties.push(requirementNumber(app,
        state,
        inventory,
        requirementId,
        "blankHeight",
        requirementId + " blank height",
        item.lengthUnit,
        0.001,
        1));
      properties.push(requirementNumber(app,
        state,
        inventory,
        requirementId,
        "thickness",
        requirementId + " thickness",
        item.lengthUnit,
        0.001,
        0.1));
      var materialOptions = new PropertyDescriptorOptions();
      materialOptions.category = "Part requirements";
      materialOptions.recordHistory = false;
      for (material in MaterialLibrary.all()) materialOptions.options.push(new PropertyOption(material.id,
        material.name));
      if (inventory.record.customMaterials
        != null) for (material in inventory.record.customMaterials)
        materialOptions.options.push(new PropertyOption(material.id,
        material.name));
      properties.push(new PropertyDescriptor("sheet:" + selectedPlanId + ":requirement:" + requirementId + ":material",
        requirementId + " material", PropertyType.Enum,
        () -> PropertyValue.Enum(inventory.requirement(requirementId).materialId),
        writes(app, state, materialOptions, (value, _) -> switch (value) {
          case PropertyValue.Enum(key):
            inventory.editRequirement(requirementId, current -> current.materialId = key);
          default:
            throw "Material requires a selection";
        }), materialOptions));
    }
    properties.push(planNumber(app,
      state,
      inventory,
      selectedPlanId,
      "kerf",
      "Saw kerf",
      current -> current.kerf,
      (current, value) -> current.kerf = value,
      selectedPlan.lengthUnit,
      0.001,
      0.1));
    properties.push(planNumber(app,
      state,
      inventory,
      selectedPlanId,
      "edgeMargin",
      "Edge margin",
      current -> current.edgeMargin,
      (current, value) -> current.edgeMargin = value,
      selectedPlan.lengthUnit,
      0,
      1));
    // Each plan has its own mount, so edited controls reset when another plan is selected.
    planningChildren.push(new Keyed("numeric-editors:" + selectedPlanId,
      new PropertyInspector(properties,
      null,
      null,
      null,
      null,
      "Placements, cuts, and part requirements")));
    for (execution in inventory.record.executions) if (execution.planId == selectedPlanId) {
      operationsChildren.push(new Keyed("execution-" + execution.id,
        new Text("Execution " + execution.id + " · consumed " + execution.consumedPieceId)));
      for (blank in execution.blanks) operationsChildren.push(new Keyed("blank-" + blank.id,
        new Text("Blank "
        + blank.partId + " · " + blank.widthMm + " × " + blank.heightMm + " mm · from " + blank.sourcePieceId)));
      for (remnantId in execution.remnantPieceIds) {
        var remnant = inventory.piece(remnantId);
        operationsChildren.push(new Keyed("output-remnant-" + remnantId,
          new Text("Remnant " + remnant.id
          + " · " + fmt(remnant.width) + " × " + fmt(remnant.height) + " " + remnant.lengthUnit + " · "
          + remnant.state)));
      }
    }
    var operationsSection:Array<Keyed> = [
      new Keyed("operations-heading", new Text("Operations")),
      new Keyed("operations-toggle",
        new Button(state.operationsExpanded ? "Hide operations" : "Show operations",
        null,
        () -> state.operationsExpanded = !state.operationsExpanded))
    ];
    if (state.operationsExpanded) operationsSection.push(new Keyed("operations-content",
      new Column(operationsChildren, sectionStyle())));
    var children:Array<Keyed> = [
      new Keyed("cut-planning-section", new Column(planningChildren, sectionStyle())),
      new Keyed("operations-section", new Column(operationsSection, sectionStyle()))
    ];
    var contentStyle = sectionStyle();
    var scrollStyle = ReferenceEditorApp.fillStyle();
    scrollStyle.clipHorizontal = true;
    return historyKeys(app, state).modify(new ScrollView(new Column(children, contentStyle), scrollStyle));
  }

  /**
   * The state of the inventory at `path`, opened when the panel first shows it. A build may not write what it observes,
   * so this keeps its state here and never in the app's fields.
   */
  static function open(path:String):SheetWorkflowState {
    var current = workflow;
    if (current != null && current.path == path) return current;
    var created = new SheetWorkflowState(path, SheetInventory.open(path));
    workflow = created;
    return created;
  }

  /** A button that shows the text `action` returns, or the reason it failed, in `section`. */
  static function button(app:ReferenceEditorApp,
      state:SheetWorkflowState,
      section:SheetSection,
      label:String,
      action:Void->String,
      enabled:Bool = true):Button return new Button(label, null, () -> attempt(app, state, section, action),
    enabled: enabled);

  static function attempt(app:ReferenceEditorApp,
      state:SheetWorkflowState, section:SheetSection, action:Void->String):Void {
    try {
      var result = action();
      succeed(app, state, section, result);
      app.log("Cutting plan: " + result);
    } catch (error:Exception) fail(app, state, section, error.message);
  }

  static function succeed(app:ReferenceEditorApp,
      state:SheetWorkflowState, section:SheetSection, result:String):Void {
    // The status bar would otherwise keep showing a failure that no longer holds.
    if (state.failed && app.lastFailure == "Cutting plan: " + state.message) app.lastFailure = null;
    state.clear();
    state.section = section;
    state.message = result;
  }

  static function fail(app:ReferenceEditorApp,
      state:SheetWorkflowState, section:SheetSection, reason:String):Void {
    state.clear();
    state.section = section;
    state.message = reason;
    state.failed = true;
    app.reportFailure("Cutting plan: " + reason);
  }

  static function pushResult(rows:Array<Keyed>,
      state:SheetWorkflowState, section:SheetSection, tokens:ThemeTokens):Void {
    if (state.message != "" && state.section == section) rows.push(new Keyed("result",
      paragraph(state.message, state.failed ? tokens.danger : tokens.textSecondary)));
  }

  static function paragraph(text:String, color:Color):Text
    return new Text(text, null, color, TextStyleOverride.paragraph(TextWrap.WordCharacter));

  static function historyActions(app:ReferenceEditorApp, state:SheetWorkflowState):Row {
    var undoLabel = state.inventory.undoLabel(), redoLabel = state.inventory.redoLabel();
    return new Row([
      new Keyed("undo", button(app, state, Planning, undoLabel == null ? "Undo" : "Undo: " + undoLabel,
        () -> undo(state.inventory), undoLabel != null)),
      new Keyed("redo", button(app, state, Planning, redoLabel == null ? "Redo" : "Redo: " + redoLabel,
        () -> redo(state.inventory), redoLabel != null))
    ], ReferenceEditorApp.actionRowStyle());
  }

  static function undo(inventory:SheetInventory):String {
    var label = inventory.undoLabel();
    if (label == null) return "Nothing to undo in the cutting plan";
    inventory.undo();
    return "Undid: " + label;
  }

  static function redo(inventory:SheetInventory):String {
    var label = inventory.redoLabel();
    if (label == null) return "Nothing to redo in the cutting plan";
    inventory.redo();
    return "Redid: " + label;
  }

  /** Inside the panel the undo keys belong to the cutting plan. They would otherwise change the open document. */
  static function historyKeys(app:ReferenceEditorApp, state:SheetWorkflowState):RootModifier {
    function route(event:UiEvent):Void {
      var command = event.modifiers.contains(UiModifier.Control) || event.modifiers.contains(UiModifier.Super);
      if (!command || event.defaultPrevented || (event.key != UiKey.Z && event.key != UiKey.Y)) return;
      var again = event.key == UiKey.Y || event.modifiers.contains(UiModifier.Shift);
      attempt(app, state, Planning, () -> again ? redo(state.inventory) : undo(state.inventory));
      event.preventDefault();
      event.stopPropagation();
    }
    return new RootModifier().on(UiEventKind.KeyDown, route).on(UiEventKind.KeyRepeat, route);
  }

  /** Recording a cut consumes real stock, so it names what changes and takes a second press. */
  static function cutConfirmation(app:ReferenceEditorApp,
      state:SheetWorkflowState,
      plan:SheetCutPlan,
      pieceId:String,
      validation:Null<SheetPlanValidation>,
      problem:String):Column {
    var tokens = app.appearance.theme.tokens;
    var blanks = [for (placement in plan.placements) placement.id];
    var remnants:Array<String> = [];
    if (validation != null) for (region in validation.regions) if (region.retained)
      remnants.push(region.id + " (" + fmt(region.widthMm) + " × " + fmt(region.heightMm) + " mm)");
    var rows:Array<Keyed> = [
      new Keyed("question", paragraph("Record this cut as finished?", tokens.textPrimary)),
      new Keyed("plan", paragraph("Plan: " + plan.id, tokens.textPrimary)),
      new Keyed("sheet", paragraph("Stock sheet to consume: " + pieceId, tokens.textPrimary)),
      new Keyed("blanks", paragraph("Blanks (" + blanks.length + "): " + blanks.join(", "), tokens.textPrimary)),
      new Keyed("remnants", paragraph(remnants.length == 0 ? "Remnants: none"
        : "Remnants (" + remnants.length + "): " + remnants.join(", "), tokens.textPrimary))
    ];
    if (problem != "") rows.push(new Keyed("problem", paragraph(problem, tokens.danger)));
    rows.push(new Keyed("actions",
      new Row([new Keyed("cancel", new Button("Cancel", null, () -> state.confirming = null)),
      new Keyed("record", button(app, state, Operations, "Record cut", () -> {
        var id = "cut-" + plan.id + "-" + '${std.time.DateTime.now().unixSeconds() * 1000.0}';
        var execution = state.inventory.execute(plan.id, pieceId, id, true);
        return "Recorded " + execution.id + ": " + execution.blanks.length + " blanks, "
          + execution.remnantPieceIds.length + " remnants";
      }, problem == ""))], ReferenceEditorApp.actionRowStyle())));
    return new Column(rows, sectionStyle());
  }

  /**
   * Routes a property's edits to `apply` and reports refused ones in the panel. The second argument is the key that
   * the steps of one slider drag share.
   */
  static function writes(app:ReferenceEditorApp,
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

  static function layoutPreview(plan:SheetCutPlan,
      stock:materia.sheet.SheetStockSpec,
      piece:Null<materia.sheet.StockPiece>):String {
    var scale = SheetPlanValidator.millimetres(1, plan.lengthUnit);
    var stockUnit = piece == null ? stock.lengthUnit : piece.lengthUnit;
    var widthMm = SheetPlanValidator.millimetres(piece == null ? stock.width : piece.width, stockUnit);
    var heightMm = SheetPlanValidator.millimetres(piece == null ? stock.height : piece.height, stockUnit);
    var columns = 32, rows = 12;
    var cells:Array<Array<String>> = [];
    for (_ in 0...rows) {
      var row:Array<String> = [];
      for (_ in 0...columns) row.push(" ");
      cells.push(row);
    }
    var symbols = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789";
    for (placementIndex in 0...plan.placements.length) {
      var placement = plan.placements[placementIndex];
      var x0 = placement.x * scale, y0 = placement.y * scale;
      var x1 = x0 + placement.width * scale, y1 = y0 + placement.height * scale;
      var symbol = symbols.charAt(placementIndex % symbols.length);
      for (row in 0...rows) for (column in 0...columns) {
        var x = (column + 0.5) * widthMm / columns;
        var y = heightMm - (row + 0.5) * heightMm / rows;
        if (x >= x0 && x < x1 && y >= y0 && y < y1) cells[row][column] = symbol;
      }
    }
    var border = "+";
    for (_ in 0...columns) border += "-";
    border += "+";
    var lines:Array<String> = [
      "LAYOUT PREVIEW · " + (piece == null ? "Nominal stock"
        : "Physical sheet " + piece.id) + " · lower-left origin · " + fmt(widthMm) + " × " + fmt(heightMm) + " mm",
      border
    ];
    for (row in cells) lines.push("|" + row.join("") + "|");
    lines.push(border);
    for (index in 0...plan.placements.length) lines.push(symbols.charAt(index
      % symbols.length) + " = " + plan.placements[index].id);
    lines.push("Dimensions shown in " + plan.lengthUnit + " for placement values; preview grid is proportional.");
    return lines.join("\n");
  }

  static function stockDescription(inventory:SheetInventory,
      plan:SheetCutPlan, piece:Null<materia.sheet.StockPiece>):String {
    var stock = inventory.stockSpec(plan.stockSpecId);
    if (piece == null) return "Input · Nominal stock · " + stock.id + " specification dimensions · " + stock.width
      + " × " + stock.height + " × " + stock.thickness + " " + stock.lengthUnit + " · " + stock.materialId;
    return "Input · Physical sheet " + piece.id + " · measured " + piece.width + " × " + piece.height
      + " × " + piece.thickness + " " + piece.lengthUnit + " · specification " + stock.id + " · " + stock.materialId;
  }

  static function sectionStyle():LayoutStyle {
    var result = ReferenceEditorApp.fillStyle();
    result.height = LayoutAxis.fit();
    result.childGap = 6.0;
    return result;
  }

  static function planNumber(app:ReferenceEditorApp,
      state:SheetWorkflowState,
      inventory:SheetInventory,
      planId:String,
      id:String,
      label:String,
      read:SheetCutPlan->Float,
      write:(SheetCutPlan, Float) -> Void,
      unit:String,
      minimum:Float,
      step:Float):PropertyDescriptor {
    var options = new PropertyDescriptorOptions();
    options.category = "Placements and cuts";
    options.recordHistory = false;
    options.minimum = minimum;
    options.maximum = 1000000;
    options.step = step;
    options.unit = unit;
    return new PropertyDescriptor("sheet:" + planId + ":" + id,
      label, PropertyType.Float, () -> PropertyValue.Float(read(inventory.plan(planId))),
      writes(app, state, options, (value, key) -> {
        var number:Float = switch (value) {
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
    for (item in plan.placements) if (item.id == id) return switch field {
      case "x":
        item.x;
      case "y":
        item.y;
      case "width":
        item.width;
      default:
        item.height;
    };
    throw 'Missing placement "$id"';
  }
  static function setPlacement(plan:SheetCutPlan,
      id:String, field:String, value:Float):Void for (item in plan.placements) if (item.id == id) switch field {
    case "x":
      item.x = value;
    case "y":
      item.y = value;
    case "width":
      item.width = value;
    default:
      item.height = value;
  }
  static function cutPosition(plan:SheetCutPlan, id:String):Float {
    for (item in plan.cuts) if (item.id == id) return item.position;
    throw 'Missing cut "$id"';
  }
  static function setCutPosition(plan:SheetCutPlan,
      id:String, value:Float):Void for (item in plan.cuts) if (item.id == id) item.position = value;

  static function requirementNumber(app:ReferenceEditorApp,
      state:SheetWorkflowState,
      inventory:SheetInventory,
      id:String,
      field:String,
      label:String,
      unit:String,
      minimum:Float,
      step:Float):PropertyDescriptor {
    var options = new PropertyDescriptorOptions();
    options.category = "Part requirements";
    options.recordHistory = false;
    options.minimum = minimum;
    options.maximum = 1000000;
    options.step = step;
    if (unit != "") options.unit = unit;
    return new PropertyDescriptor("sheet:requirement:" + id + ":" + field,
      label, PropertyType.Float, () -> PropertyValue.Float(requirementValue(inventory.requirement(id),
      field)), writes(app, state, options, (value, key) -> {
        var number:Float = switch (value) {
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
  static function setRequirementValue(item:SheetPartRequirement, field:String, value:Float):Void switch field {
    case "quantity":
      item.quantity = value.toInt();
    case "blankWidth":
      item.blankWidth = value;
    case "blankHeight":
      item.blankHeight = value;
    default:
      item.thickness = value;
  }

  static function moveCut(inventory:SheetInventory,
      planId:String, index:Int, delta:Int):Void inventory.editPlan(planId, plan -> {
        var target = index + delta;
        if (target < 0 || target >= plan.cuts.length) return;
        var cut = plan.cuts.splice(index, 1)[0];
        plan.cuts.insert(target, cut);
      });
  static function containsPiece(inventory:SheetInventory, id:String):Bool {
    for (piece in inventory.record.stockPieces) if (piece.id == id) return true;
    return false;
  }
  static function fmt(value:Float):String return '${Math.round(value * 1000) / 1000}';
}
