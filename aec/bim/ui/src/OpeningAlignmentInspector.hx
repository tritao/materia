package materia.bim.ui;

import materia.arch.OpeningAlignment;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import haxeon.ui.properties.PropertyValue.PropertyType;

/** Keep the saved link accessible even if a different underlay is visible. */
class OpeningAlignmentInspector {
  public static function append(state:ArchitectureSession, levelId:String, vertical:Bool, target:String,
      result:Array<PropertyDescriptor>):Void {
    final plan = state.plan;
    final current = OpeningAlignment.find(plan, target);
    if (current != null && current.driverSide != "") return;
    final reference = state.referenceFloor();
    final selected = current == null ? "none" : current.header.labels[0] + ":" + current.driver;
    final options = PropertyDescriptorOptions {
      category = "Storey alignment",
      readOnly = state.draft != state.accepted,
      recordHistory = false
    };
    options.options.push(PropertyOption("none", "Unlinked"));
    for (level in plan.levels) {
      if (level.id == levelId) continue;
      for (wall in level.walls) {
        if (wall.vertical == vertical) {
          for (cut in wall.openings) {
            if (reference != null && reference.id != level.id && current?.driver != cut.id) continue;
            final mark = plan.openingTag(cut.id);
            final title = level.label + " · " + (mark == "" ? "#" + cut.id : mark);
            for (side in ["centre", "start", "end"]) {
              final edge = if (side == "centre") "Centre" else if (side == "start")(if (vertical) "South" else "West")
                else if (vertical) "North" else "East";
              options.options.push(PropertyOption(side + ":" + cut.id, title + " · " + edge));
            }
          }
        }
      }
    }
    if (options.options.length == 1) return;
    options.commit = (_, value, _) -> switch value {
      case Enum(key) if (state.plan == plan && state.referenceFloor()?.id == reference?.id):
        final pair = key.splitOnce(":");
        final change = key == "none" || pair == null ? OpeningAlignment.unlink(plan, target)
          : OpeningAlignment.link(plan, target, pair.after, pair.before);
        state.create(change) ? Applied : Rejected(state.message);
      default: Rejected("Select the opening again");
    };
    result.push(PropertyDescriptor("opening.align." + target, "Follow", PropertyType.Enum,
      () -> PropertyValue.Enum(selected), (_, _) -> {}, options));
  }
}
