package app.editor;

import app.HxonPartProject;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import std.expression.Units;

class PartInspector {
  /**
   * The dimensions of the shown steps. A name that several sections use is led by its section, as in
   * "Body: Amount", so that every field can be told apart by name; the step the view stands at keeps its plain names.
   */
  public static function rows(project:HxonPartProject):Array<PropertyDescriptor> {
    final session = project.current;
    final revision = project.revision;
    final fields:Array<{id:String, label:String, current:Bool, value:Float, options:PropertyDescriptorOptions}> = [];
    final uses = new Map<String, Int>();
    final focus = project.focusedStep;
    final shown = project.shownIndex;
    final currentId = focus != null ? focus.id
      : shown >= 0 && shown < project.timeline.length ? project.timeline[shown].id : null;
    // Scene nodes are in preorder. Inherit visibility through nested sketch constraints.
    final included = new Map<String, Bool>();
    if (project.rolledBack)
      for (index in (project.shownIndex + 1)...project.timeline.length) included.set(project.timeline[index].id, false);
    for (node in session.sceneTree()) {
      final parent = node.parentId;
      final visible = focus?.id == node.id || (included.get(node.id) != false
        && (parent == null ? focus == null : included.get(parent) == true));
      included.set(node.id, visible);
      if (!visible) continue;
      // Solver seeds are not driving dimensions.
      if (node.kind == "point" || node.kind == "circle") continue;
      if (cadkit.parametric.HxonSketch.dimensionField(node.kind) != null
        && session.isReferenceDimension(node.id)) continue;
      for (row in session.inspectorRows(node.id)) {
        if (!row.isSet) continue;
        switch row.evaluatedValue {
          case Number(amount, dimension) if (dimension == Units.LENGTH || ((node.kind == "angle" || node.kind == "hole"
            || node.kind == "draft" || node.kind == "revolve") && dimension == Units.ANGLE)):
            final angular = dimension == Units.ANGLE;
            final displayed = angular ? amount * 180 / Math.PI : amount;
            final options = new PropertyDescriptorOptions {
              category = node.label == "" ? node.kind + " #" + node.id : node.label,
              unit = angular ? "deg" : "mm",
              readOnly = project.rolledBack || project.editingFeature || !row.isEditableLiteral,
              recordHistory = false
            };
            final field = row.fieldName;
            options.commit = (_, value, _) -> switch value {
              case Float(entered): switch project.edit(node.id, field,
                angular ? Units.angleDeg(entered) : Units.lengthMm(entered), revision) {
                  case Ok(true): Applied;
                  case Ok(false): Unchanged;
                  case Err(reason): Rejected(reason);
                };
              default: Rejected(angular ? "Enter an angle in degrees" : "Enter a length in mm");
            };
            final title = switch field {
              case "origin_x": "Origin X";
              case "origin_y": "Origin Y";
              case "origin_z": "Origin Z";
              case "recess_diameter": "Recess Ø";
              case "recess_depth": "Recess depth";
              case "included_angle": "Angle";
              case "length" if (node.kind == "radius"): "Radius";
              case "length" if (node.kind == "diameter"): "Diameter";
              default:
                if (field == "") "" else {
                  final next = field.indexAfter(field.startIndex());
                  field.slice(field.startIndex(), next).toUpperCase() + field.slice(next);
                }
            };
            final label = title + (row.isFormula ? " (fx)" : "");
            final name = nameKey(label, options);
            uses.set(name, (uses.get(name) ?? 0) + 1);
            fields.push({
              id: "part." + node.id + "." + field,
              label: label,
              current: node.id == currentId,
              value: displayed,
              options: options
            });
          default:
        }
      }
    }
    return [for (field in fields) {
      final value = field.value;
      final repeated = (uses.get(nameKey(field.label, field.options)) ?? 0) > 1;
      new PropertyDescriptor(field.id, repeated && !field.current ? field.options.category + ": " + field.label
        : field.label, PropertyType.Float, () -> PropertyValue.Float(value), (_, _) -> {}, field.options);
    }];
  }

  /** What the inspector shows as the field's name: its label and unit. */
  static function nameKey(label:String, options:PropertyDescriptorOptions):String
    return label + " (" + options.unit + ")";
}
