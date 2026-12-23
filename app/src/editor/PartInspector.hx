package app.editor;

import app.HxdPartProject;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import std.expression.Units;

class PartInspector {
  public static function rows(project:HxdPartProject):Array<PropertyDescriptor> {
    final session = project.current;
    final revision = project.revision;
    final properties:Array<PropertyDescriptor> = [];
    final focus = project.focusedStep;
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
      if (cadkit.parametric.HxdSketch.dimensionField(node.kind) != null
        && session.isReferenceDimension(node.id)) continue;
      for (row in session.inspectorRows(node.id)) {
        if (!row.isSet) continue;
        switch row.evaluatedValue {
          case Number(amount, dimension) if (dimension == Units.LENGTH || ((node.kind == "angle" || node.kind == "hole"
            || node.kind == "draft" || node.kind == "revolve") && dimension == Units.ANGLE)):
            final angular = dimension == Units.ANGLE;
            final displayed = angular ? amount * 180 / Math.PI : amount;
            final options = new PropertyDescriptorOptions();
            options.category = node.label == "" ? node.kind + " #" + node.id : node.label;
            options.unit = angular ? "deg" : "mm";
            options.readOnly = project.rolledBack || project.editingFeature || !row.isEditableLiteral;
            options.recordHistory = false;
            final field = row.fieldName;
            options.commit = (_, value, _) -> switch value {
              case Float(amount): switch project.edit(node.id, field,
                angular ? Units.angleDeg(amount) : Units.lengthMm(amount), revision) {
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
              default: field.substr(0, 1).toUpperCase() + field.substr(1);
            };
            final label = title + (row.isFormula ? " (fx)" : "");
            properties.push(new PropertyDescriptor("part." + node.id + "." + field, label, PropertyType.Float,
              () -> PropertyValue.Float(displayed), (_, _) -> {}, options));
          default:
        }
      }
    }
    return properties;
  }
}
