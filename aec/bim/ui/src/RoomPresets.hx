package materia.bim.ui;

import materia.bim.core.Storey;
import std.collections.ReadonlyArray;

/** What the Room tool draws next: a name, a use, and the size in mm that a click without a drag places. */
struct RoomPreset {
  public final name:String;
  public final use:String;
  public final width:Int;
  public final depth:Int;

  /** Whether the preset sets nothing, so that rooms are numbered and take the size that is drawn or typed. */
  public function custom():Bool return width == 0;

  /** The name for a new room on `level`: numbered from 2 when the level already has one. */
  public function nameOn(level:Storey):String {
    final used = [for (room in level.spaces) room.label.trim().toLowerCase()];
    var result = name;
    var number = 2;
    while (used.contains(result.toLowerCase())) result = name + " " + number++;
    return result;
  }
}

class RoomPresets {
  public static final CUSTOM = RoomPreset("Custom", "room", 0, 0);

  public static final ALL:ReadonlyArray<RoomPreset> = [
    CUSTOM,
    RoomPreset("Living", "living", 5000, 4000),
    RoomPreset("Bedroom", "bedroom", 4000, 3500),
    RoomPreset("Kitchen", "kitchen", 3500, 3000),
    RoomPreset("Bath", "bath", 2500, 2000),
    RoomPreset("Hall", "hall", 3000, 1500)
  ];
}
