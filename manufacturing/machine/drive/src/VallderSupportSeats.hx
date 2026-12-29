package materia.machine.motion;

/** Audited inner rings and seal sleeves of the pinned Vallder supports, raw shaft frame; on BK units +Z points to the
 * retaining nut. No preload is inferred. Re-audit when the supplier bytes change.
 * - BK15: inner rings solids 11/7, Z -7.5..1.5 / 1.5..10.5; rear sleeve solid 25, -14..-7.5; front sleeve solid 26, 10.5..20.
 * - BF15: inner ring solid 7, -4.5..4.5.
 * - BK25: inner rings solids 1/11, Z -12..3 / 3..18; rear sleeve solid 24, -21.5..-12; front sleeve solid 25, 18..34.
 * - BF25: inner ring solid 0, -7.5..7.5.
 */
class VallderSupportSeats {
  public static function auditedHash(model:String):String return switch model {
    case "BK15": "4bf21bcf811deb78fac8c841b85de437c651159b853b34170e8f0a56f4aa6a80";
    case "BF15": "ee201fb90dedf7814587e7471a753d4cc4da496806839f8f7bd154b8c1690e91";
    case "BK25": "806d91f5556cb9e8ec3c917b76cfb137ad244069ebe8a43d86120a6be4df6fd2";
    case "BF25": "5acf9b26f57837103e1e7ee15936089797cc2fb3d41aa028f43eccaec321897a";
    default: throw "No seating audit for " + model;
  };
  public static function datums(model:String, hash:String):Array<{name:String, z:Float}> {
    final rows:Array<{name:String, z:Float}> = switch model {
      case "BK15": [
        {name: "raceShoulder", z: -14.0},
        {name: "retainingNutSeat", z: 20.0},
        {name: "bearingRear", z: -7.5},
        {name: "bearingFront", z: 10.5}
      ];
      case "BF15": [{name: "bearingFront", z: -4.5}, {name: "bearingBack", z: 4.5}];
      case "BK25": [
        {name: "raceShoulder", z: -21.5},
        {name: "retainingNutSeat", z: 34.0},
        {name: "bearingRear", z: -12.0},
        {name: "bearingFront", z: 18.0}
      ];
      case "BF25": [{name: "bearingFront", z: -7.5}, {name: "bearingBack", z: 7.5}];
      default: return [];
    };
    if (hash != auditedHash(model)) throw model + " seating needs a fresh CAD audit";
    return rows;
  }
  /** One audited datum of `model`, checked against the pinned supplier bytes. */
  public static function datum(model:String, name:String):Float {
    for (row in datums(model, VallderSupportData.get(model).sha256)) {
      if (row.name == name) return row.z;
    }
    throw 'No $name datum for $model';
  }
}
