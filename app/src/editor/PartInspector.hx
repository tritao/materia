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
    for (node in session.sceneTree()) {
      // Solver seeds are not driving dimensions.
      if (node.kind == "point" || node.kind == "circle") continue;
      for (row in session.inspectorRows(node.id)) {
        if (!row.isSet) continue;
        switch row.evaluatedValue {
          case Number(mm, dimension) if (dimension == Units.LENGTH):
            final options = new PropertyDescriptorOptions();
            options.category = node.label == "" ? node.kind + " #" + node.id : node.label;
            options.unit = "mm";
            options.readOnly = project.editingDimensions || !row.isEditableLiteral;
            options.recordHistory = false;
            final field = row.fieldName;
            options.commit = (_, value, _) -> switch value {
              case Float(amount): switch project.edit(node.id, field, Units.lengthMm(amount), revision) {
                case Ok(true): Applied;
                case Ok(false): Unchanged;
                case Err(reason): Rejected(reason);
              };
              default: Rejected("Enter a length in mm");
            };
            final label = field.substr(0, 1).toUpperCase() + field.substr(1) + (row.isFormula ? " (fx)" : "");
            properties.push(new PropertyDescriptor("part." + node.id + "." + field, label, PropertyType.Float,
              () -> PropertyValue.Float(mm), (_, _) -> {}, options));
          default:
        }
      }
    }
    return properties;
  }
}
