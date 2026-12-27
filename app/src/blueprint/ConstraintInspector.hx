package app.blueprint;

import app.bim.ArchitectureSession;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import haxeon.ui.properties.PropertyValue.PropertyType;

class ConstraintInspector {
  static function picker(state:ArchitectureSession, property:String, prompt:String, drivers:Array<PropertyOption>,
      capture:(String) -> Result<archkit.Plan, String>, result:Array<PropertyDescriptor>):Void {
    if (drivers.length == 0) return;
    final plan = state.plan;
    final options = new PropertyDescriptorOptions {
      category = "Constraints",
      recordHistory = false,
      readOnly = state.draft != state.accepted
    };
    options.options.push(new PropertyOption("none", prompt));
    for (driver in drivers) options.options.push(driver);
    options.commit = (_, value, _) -> switch value {
      case Enum(driver) if (plan == state.plan && state.draft == state.accepted):
        state.create(capture(driver)) ? Applied : Rejected(state.message);
      default: Rejected("Select the object again");
    };
    result.push(new PropertyDescriptor(property, "Lock gap to", PropertyType.Enum,
      () -> PropertyValue.Enum("none"), (_, _) -> {}, options));
  }

  public static function wallDriver(state:ArchitectureSession, level:bimkit.core.Storey, wall:bimkit.core.Wall,
      result:Array<PropertyDescriptor>):Void {
    if (!wall.independent()) return;
    final plan = state.plan;
    for (input in plan.binding.value.level) {
      if (input.wallDistance.exists(item -> item.target == wall.id)) return;
    }
    final drivers = [for (other in level.walls) if (archkit.WallDistance.parallel(other, wall))
      new PropertyOption(other.id, other.label + " #" + other.id)];
    picker(state, "constraint.wall." + wall.id, "Choose wall", drivers,
      driver -> archkit.WallDistance.capture(plan, wall.id, driver), result);
  }

  public static function openingDriver(state:ArchitectureSession, wall:bimkit.core.Wall, cut:bimkit.core.Opening,
      result:Array<PropertyDescriptor>):Void {
    final plan = state.plan;
    if (plan.constraints().positionConflict(cut.id) != null) return;
    final drivers = [for (other in wall.openings) if (other.along + other.width <= cut.along)
      new PropertyOption(other.id, other.label + " #" + other.id)];
    picker(state, "constraint.opening." + cut.id, "Choose opening", drivers,
      driver -> archkit.OpeningAlignment.captureGap(plan, cut.id, driver), result);
  }

  public static function append(state:ArchitectureSession, id:String, result:Array<PropertyDescriptor>):Void {
    final plan = state.plan;
    final index = plan.constraints();
    for (entry in index.entries(id)) {
      final options = new PropertyDescriptorOptions {
        category = "Constraints",
        recordHistory = false,
        readOnly = state.draft != state.accepted
      };
      final key = entry.id;
      var property = "constraint." + key;
      final title = switch entry.role {
        case Locked(name, mm):
          final dimension = switch name {
            case "opening": "Opening width";
            case "centreOffset": "Centre from start";
            case "centreEnd": "Centre from end";
            case "offset": "Start gap";
            case "end": "End gap";
            default: name;
          };
          name == "centred" ? "Centred" : '$dimension · $mm mm';
        case EqualSpacing(count):
          property = "opening.array." + id;
          'Equal spacing ($count)';
        case Follows(face, driver, side): face == side ? 'Follows #$driver · $face' : '$face follows #$driver $side';
        case Drives(side, target, face): side == face ? 'Drives #$target · $face' : '$side drives #$target $face';
      };
      options.commit = (_, value, _) -> switch value {
        case Bool(false) if (plan == state.plan && state.draft == state.accepted):
          state.create(index.release(key)) ? Applied : Rejected(state.message);
        default: Rejected("Select the object again");
      };
      result.push(new PropertyDescriptor(property, title, PropertyType.Bool, () -> PropertyValue.Bool(true),
        (_, _) -> {}, options));
      final offset = entry.offset;
      if (offset == null) continue;
      final amount:Float = offset;
      final distance = new PropertyDescriptorOptions {category = "Constraints", recordHistory = false,
        readOnly = options.readOnly || !archkit.DrivingDimension.editable(plan, key),
        commit = (_, value, _) -> switch value {
          case Float(mm) if (plan == state.plan && state.draft == state.accepted):
            state.create(archkit.DrivingDimension.setOffset(plan, key, mm)) ? Applied : Rejected(state.message);
          default: Rejected("Select the object again");
        }
      };
      final label = switch entry.role {
        case Follows("start", _, "end"), Drives("end", _, "start"): "Gap (mm)";
        case Follows("low", _, _), Follows("high", _, _), Drives("low", _, _), Drives("high", _, _): "Clear gap (mm)";
        default: "Offset (mm)";
      };
      result.push(new PropertyDescriptor("constraint.offset." + key, label, PropertyType.Float,
        () -> PropertyValue.Float(amount), (_, _) -> {}, distance));
    }
  }
}
