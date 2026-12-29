package materia.machine.structural;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.parametric.HoleSpec.HoleKind;
import materia.machine.component.ComponentDetail;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import std.text.StringBuilder;

/** Where something mounts on a plate: a connector frame and the through-holes it bolts through, in plate coordinates. */
typedef PlateSeat = {
  var name:String;
  var frame:AssemblyFrame;
  var holes:Array<{x:Float, y:Float, diameter:Float}>;
}

typedef PlateSlot = {
  x:Float,
  y:Float,
  length:Float,
  width:Float
}

typedef SeatedPlateOptions = {
  ?slots:Array<PlateSlot>,
  ?material:String
}

/**
 * A flat plate lying on its base (z = 0), centred on its origin. It owns the layout of what mounts on it: each seat is a
 * connector and the holes for its fasteners, so moving a seat moves both, and a part mounted on a seat sits where the seat
 * says (its own connector mated to the seat), never the other way round. Slots (centre x, centre y, length along X,
 * width along Y) are cut clean through.
 */
class SeatedPlate extends MachineComponent {
  public final slots:Array<PlateSlot>;

  public function new(drawing:String,
      public final length:Float,
      public final width:Float,
      public final thickness:Float,
      name:String,
      public final seats:Array<PlateSeat>,
      ?options:SeatedPlateOptions) {
    if (!(length > 0) || !(width > 0) || !(thickness > 0)) throw "A seated plate needs positive dimensions";
    final slotList = options?.slots ?? [];
    final material = options?.material ?? "aluminium 6061";
    this.slots = slotList;
    super('${name.toUpperCase()}-${Dimension.format(length)}x${Dimension.format(width)}x${Dimension.format(thickness)}'
      + layoutTag(seats,
      slotList),
      name,
      material,
      true);
    declareDrawingNumber(drawing);
    addFacet(materia.machine.component.ProcurementIntent(Make("CNC machining")));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    for (seat in seats) addConnector(seat.name, Mount, seat.frame);
  }

  /**
   * A short tag for the plate's layout: plates of one size whose seats, holes or slots differ are different parts (their
   * holes are geometry, their seats connectors), so they must not share a designation and with it a definition.
   */
  static function layoutTag(seats:Array<PlateSeat>, slots:Array<{x:Float, y:Float, length:Float, width:Float}>):String {
    if (seats.length == 0 && slots.length == 0) return "";
    final text = StringBuilder();
    function number(value:Float):Void text.append('${(value * 1000.0).round().toInt64()}' + ",");
    for (seat in seats) {
      text.append(seat.name + ":");
      for (value in [
        seat.frame.x,
        seat.frame.y,
        seat.frame.z,
        seat.frame.qx,
        seat.frame.qy,
        seat.frame.qz,
        seat.frame.qw
      ]) {
        number(value);
      }
      for (hole in seat.holes) {
        for (value in [hole.x, hole.y, hole.diameter]) number(value);
      }
      text.append(";");
    }
    for (slot in slots) {
      for (value in [slot.x, slot.y, slot.length, slot.width]) number(value);
    }
    // FNV-1a, 32 bits: stable across runs and targets.
    var hash = 0x811c9dc5;
    final source = text.toString();
    final bytes = source.utf8Bytes();
    for (index in 0...bytes.length) {
      hash = hash ^ (bytes.get(index) & 0xff);
      hash = hash * 0x01000193;
    }
    return "-S" + std.text.Format.hex(hash, 8).toUpperCase();
  }

  /** Seat frame on the top face at (x, y), facing up. */
  public static function onTop(x:Float, y:Float, thickness:Float):AssemblyFrame return AssemblyFrames.axial(x, y,
    thickness);

  /** Seat frame on the underside at (x, y), facing up like the parts hung from it. */
  public static function underneath(x:Float, y:Float):AssemblyFrame return AssemblyFrames.axial(x, y, 0);

  override public function revisionFingerprint():Null<String> {
    final number = materia.machine.component.ComponentNumberKey.encode;
    final inputs = [drawingNumber, materialSpec(), number(length), number(width), number(thickness)];
    for (seat in seats) {
      inputs.push(seat.name);
      inputs.push(MachinedPlate.frameKey(seat.frame));
      for (hole in seat.holes) {
        for (value in [hole.x, hole.y, hole.diameter]) inputs.push(number(value));
      }
    }
    for (slot in slots) {
      for (value in [slot.x, slot.y, slot.length, slot.width]) inputs.push(number(value));
    }
    return materia.machine.component.BomRevision.fingerprint(inputs.join("|"), 1);
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final plate = b.label(b.boxBetween(-length / 2, length / 2, -width / 2, width / 2, 0, thickness), "Plate");
    if (detail == Envelope) return plate;
    var result:materia.cad.parametric.Feature = plate;
    if (slots.length > 0) {
      result = b.label(b.cutAll(result,
        [for (slot in slots) b.boxBetween(slot.x - slot.length / 2, slot.x + slot.length / 2,
        slot.y - slot.width / 2, slot.y + slot.width / 2, -1, thickness + 1)],
        [for (k in 0...slots.length) 'Slot ${k + 1}']), "Slots");
    }
    final holes:Array<materia.cad.parametric.HoleSpec> = [];
    for (seat in seats) {
      for (k => hole in seat.holes) {
        holes.push({
          frame: AssemblyFrames.identity(),
          x: hole.x,
          y: hole.y,
          diameter: hole.diameter,
          depth: thickness,
          through: true,
          kind: Clearance({}),
          name: '${seat.name}-${k + 1}'
        });
      }
    }
    return holes.length == 0 ? result : b.label(b.holes(result, holes), "Seat holes");
  }
}
