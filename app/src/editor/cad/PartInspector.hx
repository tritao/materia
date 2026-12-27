package app.editor.cad;

import app.cad.HxonPartProject;
import app.editor.blueprint.HxonSchemaInspector;
import app.editor.blueprint.HxonSchemaInspector.HxonSchemaFieldPolicy;
import cadkit.parametric.DocumentHxonSchema.HxonPart;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyEditResult;
import haxeon.ui.properties.PropertyValue;
import std.document.Block;
import std.expression.Units;
import std.schema.HxonDocument;

class PartInspector {
  static function isAngularKind(kind:String):Bool
    return kind == "angle" || kind == "hole" || kind == "draft" || kind == "revolve";

  static function includedDimension(hxon:HxonDocument<HxonPart>, block:Block, name:String):Null<String> {
    if (block.field(name) == null) return null;
    final key = hxon.blockPath(block) + "." + name;
    if (!hxon.model.hasBinding(key)) return null;
    return switch hxon.model.resolve(key) {
      case Ok(Number(_, dimension)) if (dimension == Units.LENGTH
        || (isAngularKind(block.kind) && dimension == Units.ANGLE)):
        dimension;
      default: null;
    };
  }

  static function fieldTitle(kind:String, field:String):String {
    return switch field {
      case "origin_x": "Origin X";
      case "origin_y": "Origin Y";
      case "origin_z": "Origin Z";
      case "recess_diameter": "Recess Ø";
      case "recess_depth": "Recess depth";
      case "included_angle": "Angle";
      case "length" if (kind == "radius"): "Radius";
      case "length" if (kind == "diameter"): "Diameter";
      default: HxonSchemaInspector.humanize(field);
    };
  }

  /**
   * The dimensions of the shown steps. A name that several sections use is led by its section, as in
   * "Body: Amount", so that every field can be told apart by name; the step the view stands at keeps its plain names.
   */
  public static function rows(project:HxonPartProject):Array<PropertyDescriptor> {
    final session = project.current;
    final partDoc = session.partDocument;
    if (partDoc == null) return [];
    final hxon = partDoc.hxon;
    final revision = project.revision;
    final focus = project.focusedStep;
    final shown = project.shownIndex;
    final currentId = focus != null ? focus.id
      : shown >= 0 && shown < project.timeline.length ? project.timeline[shown].id : null;

    // Scene nodes are in preorder. Inherit visibility through nested sketch constraints.
    final included = new Map<String, Bool>();
    if (project.rolledBack) {
      for (index in (project.shownIndex + 1)...project.timeline.length) included.set(project.timeline[index].id, false);
    }

    final visible:Array<Block> = [];
    final nodeIds = new Map<String, String>();
    final nodeCategories = new Map<String, String>();
    final uses = new Map<String, Int>();
    for (node in session.sceneTree()) {
      final parent = node.parentId;
      final isVisible = focus?.id == node.id || (included.get(node.id) != false
        && (parent == null ? focus == null : included.get(parent) == true));
      included.set(node.id, isVisible);
      if (!isVisible) continue;
      // Solver seeds are not driving dimensions.
      if (node.kind == "point" || node.kind == "circle") continue;
      if (cadkit.parametric.HxonSketch.dimensionField(node.kind) != null
        && session.isReferenceDimension(node.id)) {
        continue;
      }
      final block = hxon.findBlock(node.id);
      if (block == null) continue;
      final path = hxon.blockPath(block);
      nodeIds.set(path, node.id);
      nodeCategories.set(path, node.label == "" ? node.kind + " #" + node.id : node.label);
      visible.push(block);
      for (f in block.fields) {
        final dim = includedDimension(hxon, block, f.name);
        if (dim == null) continue;
        final label = fieldTitle(block.kind, f.name)
          + (HxonSchemaInspector.isEditableExpression(f.expression) ? "" : " (fx)");
        final nameKey = label + " (" + (dim == Units.ANGLE ? "deg" : "mm") + ")";
        uses.set(nameKey, (uses.get(nameKey) ?? 0) + 1);
      }
    }

    final policy = new HxonSchemaFieldPolicy(hxon.schema, hxon.document, hxon.model, hxon.context, hxon.blockPath,
      (block, field, _, value) -> {
        final angular = includedDimension(hxon, block, field) == Units.ANGLE;
        final nodeId = nodeIds.get(hxon.blockPath(block)) ?? block.id ?? "";
        return switch value {
          case Float(entered): switch project.edit(nodeId, field,
            angular ? Units.angleDeg(entered) : Units.lengthMm(entered), revision) {
              case Ok(true): PropertyEditResult.Applied;
              case Ok(false): PropertyEditResult.Unchanged;
              case Err(reason): PropertyEditResult.Rejected(reason);
            };
          default: PropertyEditResult.Rejected(angular ? "Enter an angle in degrees" : "Enter a length in mm");
        };
      }) {readOnlyAll = project.rolledBack || project.editingFeature,
        referencePickers = false,
        fieldOrder = (b, _) -> [for (f in b.fields) f.name],
        includeField = (b, name, _) -> includedDimension(hxon, b, name) != null,
        descriptorIdFor = (b, name, _) -> "part." + (nodeIds.get(hxon.blockPath(b)) ?? b.id ?? "") + "." + name,
        categoryFor = (b, _, _) -> nodeCategories.get(hxon.blockPath(b))
        ?? (b.labels.length > 0 && b.labels[0] != "" ? b.labels[0] : b.kind + " #" + (b.id ?? "")),
        unitFor = (b, name, _) -> includedDimension(hxon, b, name) == Units.ANGLE ? "deg" : "mm",
        valueFor = (b, name, _, resolved, _) -> switch resolved {
      case Number(amount, dim) if (dim == Units.ANGLE): PropertyValue.Float(amount * 180 / Math.PI);
      default: null;
    },
      labelFor = (b, name, _, _, isFormula) -> {
      final base = fieldTitle(b.kind, name) + (isFormula ? " (fx)" : "");
      final unit = includedDimension(hxon, b, name) == Units.ANGLE ? "deg" : "mm";
      final repeated = (uses.get(base + " (" + unit + ")") ?? 0) > 1;
      final path = hxon.blockPath(b);
      final nodeId = nodeIds.get(path) ?? b.id ?? "";
      final category = nodeCategories.get(path) ?? "";
      return repeated && nodeId != currentId ? category + ": " + base : base;
    }
    };

    final result:Array<PropertyDescriptor> = [];
    for (block in visible) HxonSchemaInspector.blockDescriptors(block, policy, result);
    return result;
  }
}
