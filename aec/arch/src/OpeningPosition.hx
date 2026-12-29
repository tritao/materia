package materia.arch;

/** Offsets follow the host baseline, west to east or south to north.
    A centre may fall between millimetres. The authored jamb never does. */
struct OpeningPosition {
  public final length:Int;
  public final width:Int;
  public final along:Int;

  public function distance(end:Bool, centre:Bool):Float
    return (end ? length - along - width : along) + (centre ? width / 2 : 0.0);

  public function offset(mm:Float, end:Bool, centre:Bool):Result<Int, String> {
    final gap = mm - (centre ? width / 2 : 0.0);
    if (!Math.isFinite(gap) || gap < 0 || gap > length - width) return Err("Outside wall");
    if (gap != Math.fround(gap)) {
      return Err(centre && width % 2 != 0
        ? "Centre distance must end in .5 mm" : "Enter whole millimetres");
    }
    return Ok(end ? length - width - (gap).toInt() : (gap).toInt());
  }

  public static function reference(end:Bool, centre:Bool):String
    return if (centre)(if (end) "centreEnd" else "centreOffset") else if (end) "end" else "offset";

  public static function lockAt(plan:Plan, id:String, end:Bool):String {
    if (DimensionLock.pinned(plan, id, "centred")) return "centred";
    for (centre in [false, true]) {
      final name = reference(end, centre);
      if (DimensionLock.pinned(plan, id, name)) return name;
    }
    return "";
  }

  /** Changing a driving dimension replaces just its own lock, in one candidate. */
  public function edit(base:Plan, index:Int, target:String, at:Int, previous:String, next:String,
      ?placement:OpeningSpec):Result<Plan, String> {
    if (placement != null) {
      final placed = try placement.place(base, target, at);
      if (next == "") return Ok(placed);
      for (wall in placed.levels[index].walls) {
        for (cut in wall.openings) {
          if (base.binding.document.byId(cut.id) == null)
            return DimensionLock.pin(placed, index, cut.id, next, true);
        }
      }
      return Err("Missing placed opening");
    }
    if (at == along && previous == next) return Ok(base);
    final released = previous == "" ? base : try DimensionLock.pin(base, index, target, previous, false);
    final moved = at == along ? released : try released.setLength(target, "along", at);
    return next == "" ? Ok(moved) : DimensionLock.pin(moved, index, target, next, true);
  }
}
