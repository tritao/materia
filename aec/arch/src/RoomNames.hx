package materia.arch;

import materia.bim.core.Space;
import materia.bim.core.Storey;

/** Per-storey names. Older automatic labels are presented without changing their HXON blocks. */
class RoomNames {
  final used = Map<String, Bool>();
  final aliases = Map<String, String>();
  var number = 1;

  public function new(level:Storey) {
    for (room in level.spaces) used.set(room.label.trim().toLowerCase(), true);
    for (room in level.spaces) {
      if (room.label == "Room " + room.id && automaticId(room.id))
        aliases.set(room.id, next());
    }
  }

  static function automaticId(id:String):Bool {
    final bytes = id.utf8Bytes();
    if (bytes.length < 2 || bytes.get(0) != "a".code) return false;
    for (i in 1...bytes.length) {
      final code = bytes.get(i);
      if (code < 48 || code > 57) return false;
    }
    return true;
  }

  public function label(room:Space):String return aliases.get(room.id) ?? room.label;

  public function next():String {
    while (used.exists("room " + number)) number++;
    return "Room " + number++;
  }
}
