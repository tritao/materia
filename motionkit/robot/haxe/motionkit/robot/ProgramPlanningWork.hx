package motionkit.robot;

/** Worker-owned compilation advanced by the threaded and cooperative planners. */
interface ProgramPlanningWork {
  function workerCompiler():ProgramCompiler;
  function step():Bool;
  function dispose():Void;
}
