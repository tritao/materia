package tests;

import collisionkit.native.NativeCollisionWorld;
import robotkit.planning.KinematicCell;
import robotkit.tool.SimulatedChangerLock;
import robotkit.tool.Tool;
import robotkit.tool.ToolChangeTransaction;
import robotkit.tool.ToolRuntime;
import robotkit.tool.ToolRuntimeSelection;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.Int64;

class KinematicCellTests {
  static function pose(x:Float, y:Float, z:Float):Transform3 return Transform3.fromTranslation(x, y, z);

  static function box(x:Float, y:Float, z:Float):Array<Array<Float>> return [
    [for (a in [-1, 1]) for (b in [-1, 1]) for (c in [-1, 1]) for (v in [a * x, b * y, c * z]) v]
  ];

  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  static function rejects(action:Void->Void, message:String):Void {
    var refused = false;
    try action() catch (_:Exception) refused = true;
    check(refused, message);
  }

  public static function run():Void {
    var cell = new KinematicCell(new NativeCollisionWorld(), 0.001);
    try {
      cell.add("master", pose(0, 0, 0.3));
      cell.add("gripper", pose(0, 0, 0.3), box(0.02, 0.02, 0.02));
      cell.add("gripper-dock", pose(0.1, 0, 0.3), null, true);
      cell.add("driver", pose(0.3, 0, 0.3), box(0.01, 0.01, 0.04));
      cell.add("driver-dock", pose(0.3, 0, 0.3), null, true);
      cell.add("controller", pose(0, 0, 0.1), box(0.046, 0.035, 0.014), true);
      cell.attach("gripper", "master", Transform3.identity(), Transform3.identity(), 0.0001, 0.001);
      cell.attach("driver", "driver-dock", Transform3.identity(), Transform3.identity(), 0.0001, 0.001);
      var lock = new SimulatedChangerLock("gripper", "planning-cell");
      var gripper = new ToolRuntime(new Tool("gripper", "Gripper", Transform3.identity()), null, null, null, null, null,
        lock, "gripper");
      var driver = new ToolRuntime(new Tool("driver", "Driver", Transform3.identity()), null, null, null, null, null,
        lock, "driver");
      var selected = new ToolRuntimeSelection();
      selected.select(gripper, Int64.ofInt(0), "planning-cell");
      var transaction = new ToolChangeTransaction(selected, [gripper, driver], Int64.ofInt(100000000));
      function now():Int64 return Int64.fromFloat(cell.timeSeconds * 1e9);
      // Carry the outgoing tool to its dock continuously, then use the existing
      // lock/identity transaction around pose-preserving ownership transfers.
      cell.translate("master", pose(0.1, 0, 0.3), 1, 0.01);
      lock.lock(now());
      transaction.begin("driver", now(), "planning-cell");
      transaction.confirmUnlocked(now());
      var before = cell.pose("gripper"), clock = cell.timeSeconds;
      cell.attach("gripper", "gripper-dock", Transform3.identity(), Transform3.identity(), 0.0001, 0.001);
      check(cell.pose("gripper").translation().sub(before.translation()).norm() < 1e-12 && cell.timeSeconds == clock,
        "Docking must preserve pose and shared clock");
      lock.detachTool(now());
      transaction.confirmDetached(now());
      rejects(() -> cell.attach("driver", "master", Transform3.identity(), Transform3.identity(), 0.0001, 0.001),
        "A distant incoming tool cannot be attached");
      check(cell.parent("driver") == "driver-dock", "Capture refusal must preserve ownership");
      cell.translate("master", pose(0.3, 0, 0.3), 2, 0.01);
      cell.attach("driver", "master", Transform3.identity(), Transform3.identity(), 0.0001, 0.001);
      lock.attachTool("driver", now());
      transaction.confirmAttached(now());
      transaction.confirmLocked(now());
      check(selected.active() == driver && cell.parent("driver") == "master",
        "Incoming runtime follows confirmed physical identity");
      cell.translate("master", pose(0.4, 0, 0.3), 1, 0.01);
      check(Math.abs(cell.pose("driver").x - 0.4) < 1e-9 && Math.abs(cell.pose("gripper").x - 0.1) < 1e-9,
        "Selected tool follows; outgoing tool stays parked");
      var time = cell.timeSeconds;
      cell.observe("master",
        Transform3.from(new Vec3(0.5, 0, 0.3), Quat.fromAxisAngle(new Vec3(0, 0, 1), Math.PI / 2)));
      check(Math.abs(cell.pose("driver").x - 0.5) < 1e-9 && cell.timeSeconds == time,
        "An external FK observation must update attached bodies without inventing elapsed time");
      rejects(() -> cell.observeAll([{id: "master", pose: pose(0.6, 0, 0.3)}, {id: "driver", pose: pose(0.6, 0, 0.3)}]),
        "An observation batch containing an attached body must be refused atomically");
      check(Math.abs(cell.pose("master").x - 0.5) < 1e-9,
        "A refused observation batch must preserve its valid roots too");
      rejects(() -> cell.attach("master", "driver", Transform3.identity(), Transform3.identity(), 1, 1),
        "Attachment cycles must be refused");
      cell.check();
      cell.dispose();
    } catch (error:Exception) {
      cell.dispose();
      throw error;
    }
    var blocked = new KinematicCell(new NativeCollisionWorld(), 0);
    try {
      blocked.add("moving", pose(-1, 0, 0), box(0.01, 0.01, 0.01));
      blocked.add("thin-wall", pose(0, 0, 0), box(0.0001, 0.1, 0.1), true);
      rejects(() -> blocked.translate("moving", pose(1, 0, 0), 1, 3),
        "A thin obstacle between endpoint samples must block motion");
      check(blocked.timeSeconds == 0 && blocked.pose("moving").x == -1,
        "A refused first edge must not advance the scene");
      rejects(() -> blocked.translate("moving", Transform3.from(new Vec3(1, 0, 0), new Quat(0, 0, 1, 0)), 1, 0.1),
        "Uncertified attitude changes must be refused");
      blocked.dispose();
    } catch (error:Exception) {
      blocked.dispose();
      throw error;
    }
    var observed = new KinematicCell(new NativeCollisionWorld(), 0);
    try {
      observed.add("master", pose(-1, 0, 0));
      observed.add("held", pose(-1, 0, 0), box(0.01, 0.01, 0.01));
      observed.add("obstacle", pose(0, 0, 0), box(0.1, 0.1, 0.1), true);
      observed.attach("held", "master", Transform3.identity(), Transform3.identity(), 0.0001, 0.001);
      observed.check();
      observed.observe("master", pose(0, 0, 0));
      check(observed.pose("held").translation().norm() == 0 && observed.timeSeconds == 0,
        "An observed attachment pose must be current before any collision query, without inventing time");
      rejects(() -> observed.check(), "A query must see the latest observed root and its attached child");
      observed.detach("held");
      observed.observe("master", pose(-1, 0, 0));
      rejects(() -> observed.check(), "A detached child must stay at its observed world pose and remain collidable");
      observed.observe("held", pose(1, 0, 0));
      observed.check();
      rejects(() -> observed.translate("held", pose(-1, 0, 0), 1, 3),
        "Swept queries must remain conservative after deferred observations");
      check(observed.pose("held").x == 1 && observed.timeSeconds == 0,
        "A refused sweep after observation must preserve accepted pose and clock");
      observed.dispose();
    } catch (error:Exception) {
      observed.dispose();
      throw error;
    }
    var cable = new KinematicCell(new NativeCollisionWorld(), 0);
    try {
      rejects(() -> cable.add("route", pose(0, 0, 0), null, false,
        [{pose: Transform3.identity(), geometry: Capsule(-0.01, 0.1)}]),
        "Invalid capsule dimensions must refuse before reserving the identity");
      cable.add("support", pose(0, 0, 0));
      cable.add("route", pose(0, 0, 0), null, false, [{pose: Transform3.identity(), geometry: Capsule(0.01, 0.1)}]);
      cable.add("end-obstacle", pose(0, 0, 0.109), box(0.001, 0.001, 0.001), true);
      cable.attach("route", "support", Transform3.identity(), Transform3.identity(), 1e-9, 1e-9);
      rejects(() -> cable.check(), "A capsule endcap must collide beyond the centre segment");
      cable.observe("support", pose(0.1, 0, 0));
      cable.check();
      check(cable.pose("route").x == 0.1 && cable.timeSeconds == 0,
        "Analytic route geometry follows its canonical attachment");
      cable.dispose();
    } catch (error:Exception) {
      cable.dispose();
      throw error;
    }
    println("Kinematic cell: continuous tool exchange, capture/cycle refusals and swept collision passed.");
  }
}
