package motionkit.trajectory;

/** Independently owned provenance captured by certification. The pure plan
 * owns its context without depending on RobotKit or worker-layer classes.
 */
interface ExecutionPlanContext {
  function retain():ExecutionPlanContext;
  function dispose():Void;
}
