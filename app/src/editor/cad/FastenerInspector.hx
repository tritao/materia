package app.editor.cad;

import app.blueprint.RecipeProject;
import app.project.ProjectDocumentSession;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.text.Text;
import machinekit.authoring.MotorMountEdit;

/** Screw or through bolt placement on the selected motor plate, according to its motor's flange. */
class FastenerInspector {
  public static function append(rows:Array<Keyed>, session:ProjectDocumentSession, project:RecipeProject,
      blocked:() -> Bool):Void {
    if (!session.canSaveRecipeAssembly()) return;
    final view = project.current;
    final scene = session.scene;
    final selected = scene.selectedId;
    final plate = view.memberOf(selected);
    if (plate == null) return;
    final mounts = view.motorMounts();
    if (!mounts.isPlate(plate)) return;
    function available():Bool return !blocked() && session.mechanical == project && project.current == view
      && scene.selectedId == selected;
    function field():LayoutStyle {
      final style = LayoutStyle();
      style.width = LayoutAxis.grow();
      return style;
    }
    if (mounts.throughBolted(plate)) {
      appendBolts(rows, session, mounts, plate, available, field);
      return;
    }
    rows.push(Keyed("screw-heading", Text("Socket head cap screw")));
    final seats = switch mounts.screwSeats(plate) {
      case Ok(value): value;
      case Err(reason):
        rows.push(Keyed("screw-unsupported", Text(reason, null, null,
          TextStyleOverride.paragraph(TextWrap.WordCharacter))));
        return;
    };
    final free = seats.filter(seat -> seat.occupant == null);
    if (free.length == 0) {
      rows.push(Keyed("screw-full", Text("Every screw seat is occupied")));
      return;
    }
    final seat = free.find(candidate -> candidate.connector == session.screwSeatChoice) ?? free[0];
    final chosen = session.screwLengthChoice;
    final length = chosen != null && seat.lengths.contains(chosen) ? chosen : seat.lengths[0];
    final key = "screw-" + plate + "-";
    rows.push(Keyed(key + "seat",
      Select<String>([for (candidate in free) SelectOption(candidate.connector, "Seat · " + candidate.connector,
      candidate.connector)],
      seat.connector, value -> {
        session.screwSeatChoice = value;
      }, field(), available(), "Screw seat")));
    rows.push(Keyed(key + "size",
      Select<String>([SelectOption(seat.size, "Size · " + seat.size + " (flange thread)", seat.size)],
      seat.size, _ -> {}, field(), available(), "Screw size")));
    rows.push(Keyed(key + "length", Select<String>([for (value in seat.lengths) SelectOption("" + value,
      "Length · " + value + " mm", "" + value)],
      "" + length, value -> {
        session.screwLengthChoice = Float.parse(value).unwrapOr(Math.NaN);
      }, field(), available(), "Screw length")));
    rows.push(Keyed(key + "place", Button("Place screw", null, () -> {
      if (!available()) return;
      switch session.placeScrew(mounts.source, plate, seat.connector, seat.size, length) {
        case Ok(_): session.placementError = null;
        case Err(reason): session.placementError = reason;
      }
    }, available())));
  }

  static function appendBolts(rows:Array<Keyed>, session:ProjectDocumentSession,
      mounts:MotorMountEdit, plate:String, available:() -> Bool, field:() -> LayoutStyle):Void {
    rows.push(Keyed("bolt-heading", Text("Through bolt and nut")));
    function note(key:String, text:String):Void
      rows.push(Keyed(key, Text(text, null, null, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    final seats = switch mounts.boltSeats(plate) {
      case Ok(value): value;
      case Err(reason):
        note("bolt-unsupported", reason);
        return;
    };
    final free = seats.filter(seat -> seat.occupant == null);
    if (free.length == 0) {
      note("bolt-full", "Every bolt seat is occupied");
      return;
    }
    final seat = free.find(candidate -> candidate.connector == session.screwSeatChoice) ?? free[0];
    final hardware = seat.hardware;
    final key = "bolt-" + plate + "-";
    rows.push(Keyed(key + "seat",
      Select<String>([for (candidate in free) SelectOption(candidate.connector, "Seat · " + candidate.connector,
      candidate.connector)],
      seat.connector, value -> {
        session.screwSeatChoice = value;
      }, field(), available(), "Bolt seat")));
    note(key + "hardware", '${hardware.size} x ${hardware.length} mm socket head screw, two washers and a nut');
    rows.push(Keyed(key + "place", Button("Place bolt stack", null, () -> {
      if (!available()) return;
      switch session.placeBoltStack(mounts.source, plate, seat.connector) {
        case Ok(_): session.placementError = null;
        case Err(reason): session.placementError = reason;
      }
    }, available())));
  }
}
