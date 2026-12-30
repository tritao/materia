package materia.bim.core;

import std.collections.ReadonlyArray;

/** Closed unit kind for one cabinet slot within a straight wall-hosted `CabinetRun`. */
enum CabinetSlotKind:String {
  Base = "base";
  Drawer = "drawer";
  Sink = "sink";
  Hob = "hob";
  Tall = "tall";
  Wall = "wall";
}

/** One typed cabinet slot within a straight wall-hosted cabinet run. */
struct CabinetSlot implements Equatable {
  public final id:String;
  public final label:String;
  /** Typed unit kind within the cabinet run. */
  public final kind:CabinetSlotKind = CabinetSlotKind.Base;
  public final widthMm:Int = 600;
  public final drawers:Int = 0;
  public final shelves:Int = 1;
}

/** A straight row of cabinets authored against a wall baseline (floor base/tall run or elevated wall run). */
struct CabinetRun {
  public final id:String;
  public final label:String;
  public final along:Int;
  public final count:Int;
  public final positiveSide:Bool;
  public final slots:ReadonlyArray<CabinetSlot> = [];
  public final elevationMm:Int = 0;

  public static inline final DEFAULT_SLOT_WIDTH_MM = 600;
  public static inline final BASE_HEIGHT_MM = 720;
  public static inline final WALL_HEIGHT_MM = 720;
  public static inline final TALL_HEIGHT_MM = 2100;

  /** True when this run is wall-mounted above floor level (`elevationMm > 0`). */
  public function isWallRun():Bool return elevationMm > 0;

  /** Number of cabinet units in this run (explicit `slots` when authored, otherwise `count`). */
  public function slotCount():Int return slots.length > 0 ? slots.length : count;

  /** Resolved ordered slots for this run: explicit `slots` copy, or `count` uniform default slots. */
  public function resolvedSlots():Array<CabinetSlot> {
    if (slots.length > 0) return [for (s in slots) s];
    final defaultKind = isWallRun() ? CabinetSlotKind.Wall : CabinetSlotKind.Base;
    final prefix = label != "" ? label : id;
    return [
      for (i in 0...count) CabinetSlot('$id/slot_${i + 1}', '$prefix #${i + 1}', defaultKind,
        DEFAULT_SLOT_WIDTH_MM, 0, 1)
    ];
  }

  /** Total horizontal span along the host wall in millimetres. */
  public function spanMm():Int {
    if (slots.length == 0) return count * DEFAULT_SLOT_WIDTH_MM;
    var total = 0;
    for (s in slots) total += s.widthMm;
    return total;
  }

  /** Maximum carcass height across the run's slots in millimetres (`2100` for tall, `720` for base/wall). */
  public function maxHeightMm():Int {
    if (slots.length == 0) return isWallRun() ? WALL_HEIGHT_MM : BASE_HEIGHT_MM;
    var maxH = 0;
    for (s in slots) {
      final h = slotHeightMm(s.kind);
      if (h > maxH) maxH = h;
    }
    return maxH > 0 ? maxH : BASE_HEIGHT_MM;
  }

  /** Nominal vertical height in millimetres for one cabinet slot `kind`. */
  public static function slotHeightMm(kind:CabinetSlotKind):Int return switch kind {
    case Tall: TALL_HEIGHT_MM;
    case Wall: WALL_HEIGHT_MM;
    case Base | Drawer | Sink | Hob: BASE_HEIGHT_MM;
  };
}
