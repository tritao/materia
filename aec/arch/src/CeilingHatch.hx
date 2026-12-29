package materia.arch;

/** A flush access panel. It is faced with the ceiling's own board, so it changes no lining quantity. */
struct CeilingHatch {
  /** Height above the ceiling board that stays clear, so hands and tools reach the connections. */
  public static inline final headroom = 200.0;

  public final id:String;
  public final label:String;
  public final level:String;
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final width:Float;
  public final depth:Float;

  public static function resolve(plan:Plan):Result<Array<CeilingHatch>, String> {
    final result:Array<CeilingHatch> = [];
    for (h in plan.binding.value.ceilingHatch) {
      final id = try Plan.identity(h.header);
      final width = try Plan.mm(h.width, id, true);
      final depth = try Plan.mm(h.depth, id, true);
      final level = plan.levels.find(l -> l.spaces.exists(s -> s.id == h.space));
      final room = level?.spaces?.find(s -> s.id == h.space);
      if (level == null || room == null) return Err('Unknown space #${h.space} for ceiling hatch #$id');
      final ceiling = (plan.building.roomCeilings.get(room.id) ?? [])[0];
      if (ceiling == null) return Err('Ceiling hatch #$id needs a finished ceiling in #${room.id}');
      final x = room.parts[0].x + (try Plan.mm(h.x, id));
      final y = room.parts[0].y + (try Plan.mm(h.y, id));
      if (!room.parts.exists(p -> x >= p.x && y >= p.y && x + width <= p.east() && y + depth <= p.north()))
        return Err('Ceiling hatch #$id does not fit in #${room.id}');
      final other = result.find(o -> o.level == level.id && x < o.x + o.width && o.x < x + width && y < o.y + o.depth
        && o.y < y + depth);
      if (other != null) return Err('Ceiling hatches #${other.id} and #$id overlap');
      result.push(CeilingHatch(id, h.header.labels[0], level.id, x, y, ceiling.bottom, width, depth));
    }
    return Ok(result);
  }

  /** The hatches of a plan already accepted by `resolve`. */
  internal static function of(plan:Plan):Array<CeilingHatch> return switch resolve(plan) {
    case Ok(found): found;
    case Err(error): throw Exception('Invalid hatches in a resolved plan: $error');
  }
}
