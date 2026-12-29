package materia.motion.robot;

/** Worker-owned compilation advanced by the threaded and cooperative planners. */
interface ProgramPlanningWork extends std.Disposable {
  function workerCompiler():ProgramCompiler;
  function step():Bool;
}
