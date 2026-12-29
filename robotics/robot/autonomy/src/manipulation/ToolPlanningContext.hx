package materia.robot.manipulation;

import materia.collision.CollisionDescription;
import materia.collision.CollisionWorld;
import materia.robot.tool.Tool;

/** Mounted tool and an authored map-frame collision scene for work planning. */
class ToolPlanningContext {
  public final obstacles:CollisionDescription;
  public final maxJointStep:Null<Float>;

  public function new(public final tool:Tool,
      obstacles:CollisionDescription,
      public final makeWorld:() -> CollisionWorld,
      public final clearance:Float = 0.0,
      ?maxJointStep:Float,
      public final maxToolStep:Float = 0.005) {
    if (tool == null || obstacles == null
      || makeWorld == null || !Math.isFinite(clearance) || clearance < 0 || !Math.isFinite(maxToolStep)
      || maxToolStep <= 0 || (maxJointStep != null && (!Math.isFinite(maxJointStep) || maxJointStep
      <= 0))) {
      throw "Tool planning requires a tool, collision scene, backend and valid clearance settings";
    }
    if (obstacles.objects.length > 0
      && tool.collision.length == 0) {
      throw "Tool planning requires collision geometry for a mounted tool";
    }
    this.obstacles = obstacles.copy();
    this.maxJointStep = maxJointStep;
  }
}
