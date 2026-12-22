class ToolExchangeTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  public static function run():Void {
    var assets = CabinetToolExchange.prepare(), exchange = new CabinetToolExchange(assets);
    try {
      var initial = exchange.cell.pose("work/controller"), driver = exchange.cell.pose("arm/tool/tool/half");
      exchange.run();
      check(exchange.active == "driver" && exchange.cell.parent("gripper/half") == "dock/gripper"
        && exchange.cell.parent("arm/tool/tool/half") == "arm/tool/robot/master",
        "Both real CAD tools must transfer to their actual next owner");
      check(exchange.cell.pose("work/controller").translation().sub(initial.translation()).norm() < 1e-12,
        "Tool exchange must preserve the seated controller");
      check(exchange.cell.pose("arm/tool/tool/half").translation().sub(driver.translation()).norm() > 0.04
        && exchange.cell.timeSeconds == exchange.planner.timeSeconds && exchange.cell.timeSeconds > 0,
        "Picked driver must follow the arm on the same continuous scene clock");
      println('Actual CAD gripper-to-driver exchange passed in ${exchange.cell.timeSeconds} planning seconds.');
      exchange.dispose();
    } catch (error:Exception) {
      exchange.dispose();
      throw error;
    }
    var def = assets.scene.assemblyDefinition;
    if (def == null) throw "Missing tool exchange definition";
    var nominal = CabinetToolExchange.metric(new cadkit.modeling.AssemblyState(def,
      assets.scene.assemblyState).worldPose("work/controller"));
    var refused = false;
    try new CabinetToolExchange(assets,
      spatialkit.Transform3.from(nominal.translation().add(new spatialkit.Vec3(0.002, 0, 0)), nominal.rotation()))
    catch (_:Exception) refused = true;
    check(refused, "A mis-seated controller must refuse tool exchange before movement");
    var blocked = new CabinetToolExchange(assets);
    try {
      var before = blocked.planner.coordinates(), clock = blocked.cell.timeSeconds;
      var cube =
        [for (x in [-0.001, 0.001]) for (y in [-0.001, 0.001]) for (z in [-0.001, 0.001]) for (v in [x, y, z]) v];
      blocked.planner.obstacle("unexpected-fixture", cube, blocked.cell.pose("gripper/half"));
      var reason:Null<String> = null;
      try blocked.run() catch (error:Exception) reason = '${error}';
      check(reason != null && reason.indexOf("unexpected-fixture") >= 0 && blocked.cell.timeSeconds == clock,
        'A new fixture must survive tool observation overlays and refuse movement: $reason');
      for (i in 0...6) check(blocked.planner.coordinates()[i] == before[i],
        "A blocked exchange must preserve the accepted arm pose");
      println("Tool exchange faults: mis-seating and newly observed obstruction refused.");
      blocked.dispose();
    } catch (error:Exception) {
      blocked.dispose();
      throw error;
    }
  }
  static function main():Void run();
}
