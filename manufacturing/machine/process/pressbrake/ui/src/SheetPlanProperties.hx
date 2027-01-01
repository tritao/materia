package materia.machine.pressbrake.ui;

import app.core.ui.EditorStyles;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;
import materia.sheet.SheetCutPlan;
import materia.sheet.SheetInventory;
import materia.sheet.SheetPartRequirement;
import materia.material.MaterialLibrary;
import materia.machine.pressbrake.ui.SheetWorkflowState;

internal class SheetPlanProperties {
  public static function buildPlanProperties(app:WorkbenchHost, state:SheetWorkflowState, inventory:SheetInventory,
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
        Keyed("move-up", SheetWorkflowFeedback.button(app, state, Planning, "↑", () -> {
          moveCut(inventory, selectedPlanId, cutIndex, -1);
          return "Moved " + cutId + " up";
        }, cutIndex > 0 ? null : "This is the first cut.", "Move " + cutId + " up")),
          Keyed("move-down", SheetWorkflowFeedback.button(app, state, Planning, "↓", () -> {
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
        SheetWorkflowFeedback.fail(app, state, Planning, error.message);
        return Rejected(error.message);
      }
      SheetWorkflowFeedback.succeed(app, state, Planning, "");
      return Applied;
    };
    return (_, value) -> apply(value, null);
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
}
