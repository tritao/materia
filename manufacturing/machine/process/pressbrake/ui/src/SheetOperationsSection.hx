package materia.machine.pressbrake.ui;

import app.core.ui.EditorStyles;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.View;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.TextField;
import materia.sheet.SheetCutPlan;
import materia.sheet.SheetInventory;
import materia.sheet.SheetPlanValidation;
import app.core.ui.StudioPanel;
import materia.machine.pressbrake.ui.SheetWorkflowState;

internal typedef SheetWorkflowContext = {
  app:WorkbenchHost,
  state:SheetWorkflowState,
  inventory:SheetInventory,
  selectedPlanId:String,
  selectedPlan:SheetCutPlan,
  selectedPieceId:String,
  selectedPiece:Null<materia.sheet.StockPiece>,
  stockSpec:materia.sheet.SheetStockSpec,
  tokens:ThemeTokens
} internal class SheetOperationsSection {
  public static function buildOperationsChildren(ctx:SheetWorkflowContext, validation:Null<SheetPlanValidation>,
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
        state.sheetWidth = SheetWorkflowFeedback.fmt(stockSpec.width);
        state.sheetHeight = SheetWorkflowFeedback.fmt(stockSpec.height);
        state.sheetThickness = SheetWorkflowFeedback.fmt(stockSpec.thickness);
        state.registering = true;
      }, !state.registering)),
        Keyed("allocate", SheetWorkflowFeedback.button(app, state, Operations, "Allocate", () -> {
      inventory.allocate(selectedPieceId, selectedPlanId);
      return "Allocated " + selectedPieceId + " to " + selectedPlanId;
    }, allocateReason)),
      Keyed("release", SheetWorkflowFeedback.button(app, state, Operations, "Release", () -> {
      inventory.cancelAllocation(selectedPieceId, selectedPlanId);
      return "Released " + selectedPieceId;
    }, allocatedReason))], EditorStyles.actionRowStyle())));
    if (state.registering) {
      operationsChildren.push(Keyed("register-sheet",
        registration(app, state, selectedPlan.stockSpecId, stockSpec.lengthUnit)));
    }
    else if (needsSheet != null) {
      operationsChildren.push(Keyed("needs-sheet",
        SheetWorkflowFeedback.paragraph(needsSheet, tokens.textSecondary)));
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
        Row([Keyed("confirm", SheetWorkflowFeedback.explained(Button("Confirm cut…", null, () -> {
          state.clear();
          state.confirming = {planId: selectedPlanId, pieceId: selectedPieceId};
        }, enabled: allocatedReason == null, accessibilityLabel: "Confirm completed cutting…"), allocatedReason)),
          Keyed("revert-cut", SheetWorkflowFeedback.button(app, state, Operations, "Revert last cut", () -> {
        final reverted = inventory.revertLastExecution();
        return "Reverted " + reverted.id + ": " + reverted.consumedPieceId + " is allocated to " + reverted.planId
          + " again";
      }, lastCut == null ? "No cut has been recorded." : null)),
        Keyed("copy-bom", SheetWorkflowFeedback.button(app, state, Operations, "Copy parts list", () -> {
        final lines = ["Part\tQuantity\tMaterial"];
        for (requirementReference in selectedPlan.requirements) {
          final item = inventory.requirement(requirementReference.id);
          lines.push(item.partId + "\t" + item.quantity + "\t" + item.materialId);
        }
        app.copyToClipboard(lines.join("\n") + "\n");
        return "Copied " + (lines.length - 1) + " finished parts to the clipboard";
      }))], EditorStyles.actionRowStyle())));
    }
    SheetWorkflowFeedback.pushResult(operationsChildren, state, Operations, tokens);
    for (execution in inventory.record.executions) {
      if (execution.planId == selectedPlanId) {
        operationsChildren.push(Keyed("execution-" + execution.id,
          SheetWorkflowFeedback.paragraph("Recorded cut " + execution.id + " · consumed " + execution.consumedPieceId,
          tokens.textPrimary)));
        for (blank in execution.blanks) {
          operationsChildren.push(Keyed("blank-" + blank.id,
            SheetWorkflowFeedback.paragraph("Blank " + blank.partId + " · " + SheetWorkflowFeedback.fmt(blank.widthMm)
            + " × " + SheetWorkflowFeedback.fmt(blank.heightMm) + " mm · from "
            + blank.sourcePieceId, tokens.textPrimary)));
        }
        for (remnantId in execution.remnantPieceIds) {
          final remnant = inventory.piece(remnantId);
          operationsChildren.push(Keyed("output-remnant-" + remnantId,
            SheetWorkflowFeedback.paragraph("Remnant " + remnant.id + " · " + SheetWorkflowFeedback.fmt(remnant.width)
            + " × " + SheetWorkflowFeedback.fmt(remnant.height) + " "
            + remnant.lengthUnit + " · " + remnant.state, tokens.textPrimary)));
        }
      }
    }
    return operationsChildren;
  }

  /** Asks for the measured size of a real sheet, starting from the nominal one. */
  static function registration(app:WorkbenchHost,
      state:SheetWorkflowState, stockSpecId:String, unit:String):View {
    final tokens = app.themeTokens();
    function register():Void SheetWorkflowFeedback.attempt(app, state, Operations, () -> {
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
      SheetWorkflowFeedback.paragraph("Measure the sheet. The fields start at its nominal size.", tokens.textPrimary))];
    function measurement(key:String, label:String, value:String, change:(String) -> Void):Void {
      final name = label + " (" + unit + ")";
      final style = LayoutStyle();
      style.width = LayoutAxis.grow(0, 240);
      rows.push(Keyed(key + "-label", SheetWorkflowFeedback.paragraph(name, tokens.textSecondary)));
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
    return StudioPanel.card(rows);
  }

  static function measured(text:String, name:String):Float {
    final value = Float.parse(text.trim().replace(",", ".")).unwrapOr(Math.NaN);
    if (!Math.isFinite(value) || value <= 0) throw "Enter a positive measured " + name + ".";
    return value;
  }

  static function containsPiece(inventory:SheetInventory, id:String):Bool {
    for (piece in inventory.record.stockPieces) {
      if (piece.id == id) return true;
    }
    return false;
  }

  /** Recording a cut consumes real stock, so it names what changes and takes a second press. */
  static function cutConfirmation(app:WorkbenchHost,
      state:SheetWorkflowState,
      plan:SheetCutPlan,
      pieceId:String,
      validation:Null<SheetPlanValidation>,
      problem:String):View {
    final tokens = app.themeTokens();
    final blanks = [for (placement in plan.placements) placement.id];
    final remnants:Array<String> = [];
    if (validation != null) {
      for (region in validation.regions) {
        if (region.retained) {
          remnants.push(region.id + " (" + SheetWorkflowFeedback.fmt(region.widthMm) + " × "
            + SheetWorkflowFeedback.fmt(region.heightMm) + " mm)");
        }
      }
    }
    final rows:Array<Keyed> = [
      Keyed("question", SheetWorkflowFeedback.paragraph("Record this cut as finished?", tokens.textPrimary)),
      Keyed("plan", SheetWorkflowFeedback.paragraph("Plan: " + plan.id, tokens.textPrimary)),
      Keyed("sheet", SheetWorkflowFeedback.paragraph("Stock sheet to consume: " + pieceId, tokens.textPrimary)),
      Keyed("blanks",
        SheetWorkflowFeedback.paragraph("Blanks (" + blanks.length + "): " + blanks.join(", "), tokens.textPrimary)),
      Keyed("remnants", SheetWorkflowFeedback.paragraph(remnants.length == 0 ? "Remnants: none"
        : "Remnants (" + remnants.length + "): " + remnants.join(", "), tokens.textPrimary))
    ];
    if (problem != "") rows.push(Keyed("problem", SheetWorkflowFeedback.paragraph(problem, tokens.danger)));
    rows.push(Keyed("actions",
      Row([Keyed("cancel", Button("Cancel", null, () -> state.confirming = null)),
      Keyed("record", SheetWorkflowFeedback.button(app, state, Operations, "Record cut", () -> {
        final id = "cut-" + plan.id + "-" + '${std.time.DateTime.now().unixSeconds() * 1000.0}';
        final execution = state.inventory.execute(plan.id, pieceId, id, true);
        return "Recorded " + execution.id + ": " + execution.blanks.length + " blanks, "
          + execution.remnantPieceIds.length + " remnants";
      }, problem == "" ? null : "Fix the plan first."))], EditorStyles.actionRowStyle())));
    return StudioPanel.card(rows);
  }
}
