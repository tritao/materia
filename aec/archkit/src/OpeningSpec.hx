package archkit;

/** Resolved dimensions for one placement. Only the type ID is persisted for
    typed instances, so a placement never freezes inherited dimensions. */
struct OpeningSpec {
  public final kind:String;
  public final typeId:String;
  public final name:String;
  public final width:Int;
  public final height:Int;
  public final sill:Int;

  public static function individual(door:Bool):OpeningSpec
    return door ? new OpeningSpec("door", "", "Individual", 900, 2100, 0)
      : new OpeningSpec("window", "", "Individual", 1200, 1200, 900);

  public static function choices(plan:Plan, door:Bool):Array<OpeningSpec> {
    final result = [individual(door)];
    if (door) {
      for (spec in plan.binding.value.doorType) {
        result.push(new OpeningSpec("door", spec.header.id ?? "", spec.header.labels[0],
          Math.round(spec.width.amount), Math.round(spec.height.amount), 0));
      }
    }
    else {
      for (spec in plan.binding.value.windowType) {
        result.push(new OpeningSpec("window", spec.header.id ?? "", spec.header.labels[0],
          Math.round(spec.width.amount), Math.round(spec.height.amount), Math.round(spec.sill.amount)));
      }
    }
    return result;
  }

  public static function resolve(plan:Plan, door:Bool, id:String):Result<OpeningSpec, String> {
    if (id == "") return Ok(individual(door));
    if (door) {
      for (spec in plan.binding.value.doorType) {
        if (spec.header.id == id) {
          return Ok(new OpeningSpec("door", id, spec.header.labels[0],
            Math.round(spec.width.amount), Math.round(spec.height.amount), 0));
        }
      }
    } else {
      for (spec in plan.binding.value.windowType) {
        if (spec.header.id == id) {
          return Ok(new OpeningSpec("window", id, spec.header.labels[0],
            Math.round(spec.width.amount), Math.round(spec.height.amount), Math.round(spec.sill.amount)));
        }
      }
    }
    return Err('Missing or incompatible type #$id. Choose another type.');
  }

  internal function check(plan:Plan):Result<Void, String> {
    final current = try resolve(plan, kind == "door", typeId);
    if (kind != current.kind || width != current.width || height != current.height || sill != current.sill)
      return Err("Opening dimensions changed. Preview the opening again.");
    return Ok();
  }

  public function place(plan:Plan, wall:String, along:Int):Result<Plan, String> {
    _ = try check(plan);
    return Authoring.insertOpenings(plan, wall, this, along, 1);
  }
}
