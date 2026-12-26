package framingkit;

/** Deterministic, globally unique physical piece identities for generated framing and sheathing.
    Host-local marks stay as drawing and shop labels; physical piece IDs identify each occurrence
    across storeys, hosts, shop-cut steel, bought-in roof steel, service frames and boards. */
class PieceIdentity {
  /** Format a physical millimetre coordinate to micrometre (0.001 mm) precision without arithmetic noise. */
  public static function coord(value:Float):String {
    if (!value.isFinite()) throw new Exception("Non-finite coordinate in piece identity");
    final scaled = Math.fround(value * 1000);
    final normalized = scaled == 0 ? 0.0 : scaled;
    final abs = Math.abs(normalized);
    final whole = Math.ffloor(abs / 1000);
    final frac = Math.round(abs - whole * 1000);
    final sign = normalized < 0 ? "-" : "";
    if (frac == 0) return '$sign${whole.toInt()}';
    var text = '$frac'.padStart(3, "0");
    while (text.endsWith("0")) text = text.slice(text.startIndex(), text.indexBefore(text.endIndex()));
    return '$sign${whole.toInt()}.$text';
  }

  /** Coordinate-anchored host-local component ID for a wall sheathing board or cavity infill piece.
      Decoupled from running band/part counters so unchanged boards keep their exact ID across
      panel splits, workshop setbacks and edits elsewhere on the wall. */
  public static function boardComponentId(layerId:String, along:Float, base:Float, width:Float,
      height:Float, rise:Float = 0):String {
    final baseId = 'sheathing/$layerId/x${coord(along)}/z${coord(base)}/${coord(width)}x${coord(height)}';
    return Math.abs(rise) > 0.0005 ? '$baseId/r${coord(rise)}' : baseId;
  }

  /** Coordinate-anchored host-local component ID for a ceiling or floor lining/insulation piece. */
  public static function ceilingComponentId(role:String, x:Float, y:Float, width:Float, depth:Float):String
    return '$role/x${coord(x)}/y${coord(y)}/${coord(width)}x${coord(depth)}';

  /** Globally unique physical piece ID for a shop-cut steel member (wall, floor or roof cassette). */
  public static function steelMember(storey:String, host:String, memberId:String):String
    return '$storey/$host/$memberId';

  /** Globally unique physical piece ID for a bought-in roof steel member (purlin, girder, post or carrier). */
  public static function roofSteel(storey:String, roofId:String, partId:String):String
    return '$storey/$roofId/$partId';

  /** Globally unique physical piece ID for a service frame steel member. */
  public static function serviceSteel(storey:String, frameId:String, partId:String):String
    return '$storey/$frameId/$partId';

  /** Globally unique physical piece ID for a wall or ceiling sheathing/infill board. */
  public static function board(storey:String, host:String, componentId:String):String
    return '$storey/$host/$componentId';

  /** Path-segment-safe encoding for flat occurrence namespaces that forbid `/`. */
  public static function segment(pieceId:String):String return pieceId.replace("/", "::");
}
