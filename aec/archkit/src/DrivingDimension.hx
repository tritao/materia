package archkit;

/** Identity and feature survive a rebuild. The solver supplies the motion
    key, since several features can move together (a jamb or a shared seam). */
struct DimensionReference {
  public final objectId:String;
  public final feature:String;
  public final key:String;
}

/** Signed separation measured in the reference's local direction.
    The graph has no dependency on the shape or orientation of a host. */
struct DrivingDimension {
  public final id:String;
  public final driver:DimensionReference;
  public final target:DimensionReference;
  public final offset:Float;

  public function desired(driverStation:Float):Float return driverStation + offset;

  public static function ordered(items:Array<DrivingDimension>):Result<Array<DrivingDimension>, String> {
    final incoming = new Map<String, DrivingDimension>();
    for (item in items) {
      final previous = incoming.get(item.target.key);
      if (previous != null)
        return Err('Dimensions #${previous.id} and #${item.id} both drive #${item.target.objectId} ${item.target.feature}');
      incoming.set(item.target.key, item);
    }
    final result:Array<DrivingDimension> = [];
    final done = new Map<String, Bool>();
    for (item in items) {
      final chain:Array<DrivingDimension> = [];
      var step:Null<DrivingDimension> = item;
      while (step != null && !done.exists(step.target.key)) {
        if (chain.length >= items.length)
          return Err('Cyclic dimension #${step.id} between #${step.driver.objectId} and #${step.target.objectId}');
        chain.push(step);
        step = incoming.get(step.driver.key);
      }
      chain.reverse();
      for (link in chain) {
        result.push(link);
        done.set(link.target.key, true);
      }
    }
    return Ok(result);
  }

  public static function editable(plan:Plan, id:String):Bool {
    final field = plan.binding.document.byId(id)?.field("offset");
    if (field == null) return true;
    return switch field.expression {
      case Decimal(_, _), Negative(Decimal(_, _)): true;
      default: false;
    };
  }

  /** Materialise an omitted zero without rewriting the surrounding block. */
  public static function setOffset(plan:Plan, id:String, mm:Float):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || (block.kind != "openingAlign" && block.kind != "align" && block.kind != "wallDistance"))
      return Err("Missing dimension");
    if (!Math.isFinite(mm) || Math.abs(mm) > 2147483647.0) return Err("Invalid offset");
    if (!editable(plan, id)) return Err('Edit the formula driving dimension #$id in Source');
    final field = block.field("offset");
    if (field != null) return plan.edited(try plan.binding.edit([{field: field, value: Number(mm, "length")}]));
    if (mm == 0) return Ok(plan);
    final at = block.fields[block.fields.length - 1].end;
    final bytes = std.bytes.Bytes.ofString(plan.binding.document.source);
    final source = bytes.getString(0, at) + ' offset = ${mm}mm' + bytes.getString(at, bytes.length - at);
    return plan.edited(try Plan.bindSource(source));
  }
}
