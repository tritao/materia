package app.editor;

import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.text.Text;

/** Socket head cap screw placement on the selected motor plate. */
class FastenerInspector {
  public static function append(rows:Array<Keyed>, session:ProjectDocumentSession, project:RecipeProject,
      blocked:Void->Bool):Void {
    if (!session.canSaveRecipeAssembly()) return;
    final view = project.current;
    final source = view.source;
    final scene = session.scene;
    final selected = scene.selectedId;
    final plate = view.memberOf(selected);
    if (plate == null) return;
    final block = source.document.byId(plate);
    if (block == null || source.binding.family(block.kind)?.recipe != machinekit.assembly.MotorPlate.recipeType())
      return;
    rows.push(new Keyed("screw-heading", new Text("Socket head cap screw")));
    final seats = switch source.screwSeats(plate) {
      case Ok(value): value;
      case Err(reason):
        rows.push(new Keyed("screw-unsupported", new Text(reason, null, null,
          TextStyleOverride.paragraph(TextWrap.WordCharacter))));
        return;
    };
    final free = seats.filter(seat -> seat.occupant == null);
    if (free.length == 0) {
      rows.push(new Keyed("screw-full", new Text("Every screw seat is occupied")));
      return;
    }
    final seat = free.find(candidate -> candidate.connector == session.screwSeatChoice) ?? free[0];
    final chosen = session.screwLengthChoice;
    final length = chosen != null && seat.lengths.contains(chosen) ? chosen : seat.lengths[0];
    function available():Bool return !blocked() && session.mechanical == project && project.current == view
      && scene.selectedId == selected;
    function field():LayoutStyle {
      final style = new LayoutStyle();
      style.width = LayoutAxis.grow();
      return style;
    }
    final key = "screw-" + plate + "-";
    rows.push(new Keyed(key + "seat",
      new Select<String>([for (candidate in free) new SelectOption(candidate.connector, "Seat · " + candidate.connector,
      candidate.connector)],
      seat.connector, value -> {
        session.screwSeatChoice = value;
      }, field(), available(), "Screw seat")));
    rows.push(new Keyed(key + "size",
      new Select<String>([new SelectOption(seat.size, "Size · " + seat.size + " (flange thread)", seat.size)],
      seat.size, _ -> {}, field(), available(), "Screw size")));
    rows.push(new Keyed(key + "length", new Select<String>([for (value in seat.lengths) new SelectOption("" + value,
      "Length · " + value + " mm", "" + value)],
      "" + length, value -> {
        session.screwLengthChoice = Float.parse(value).unwrapOr(Math.NaN);
      }, field(), available(), "Screw length")));
    rows.push(new Keyed(key + "place", new Button("Place screw", null, () -> {
      if (!available()) return;
      switch session.placeScrew(source, plate, seat.connector, seat.size, length) {
        case Ok(_): session.placementError = null;
        case Err(reason): session.placementError = reason;
      }
    }, available())));
  }
}
