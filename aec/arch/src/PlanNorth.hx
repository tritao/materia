package materia.arch;

/** Grid north in display coordinates, clockwise from the top of the plan. */
class PlanNorth {
  public static function degrees(plan:Plan, placing:Bool = false):Float {
    final site = plan.building.terrain;
    if (site == null) return plan.binding.value.northAngle;
    return site.frame.degrees - (placing ? site.placement.degrees : 0);
  }

  public static function set(plan:Plan, angle:Float):Result<Plan, String> {
    if (plan.building.terrain != null) return Err("Grid north follows the survey and building placement");
    if (!angle.isFinite() || Math.abs(angle) > 360) return Err("Enter a north angle between -360 and 360 degrees");
    return Authoring.option(plan, plan.id, "northAngle", Number(angle, ""));
  }

  public static function arrow(degrees:Float, x:Float, y:Float, r:Float):Array<{x:Float, y:Float}> {
    final radians = degrees * Math.PI / 180;
    final dx = Math.sin(radians) * r, dy = -Math.cos(radians) * r;
    return [
      {x: x + dx, y: y + dy},
      {x: x - 0.8 * dx - 0.5 * dy, y: y - 0.8 * dy + 0.5 * dx},
      {x: x - 0.37 * dx, y: y - 0.37 * dy},
      {x: x - 0.8 * dx + 0.5 * dy, y: y - 0.8 * dy - 0.5 * dx}
    ];
  }
}
