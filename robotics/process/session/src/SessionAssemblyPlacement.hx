package materia.process.session;

import materia.assembly.AssemblyRecord.AssemblyFrame;

/** The project's assembly in its saved state: joint coordinates and occurrence poses, in CAD units. */
interface SessionAssemblyPlacement {
  /** The saved coordinate of joint `id`. */
  function joint(id:String):Float;

  /** The world pose of occurrence `id`. */
  function worldPose(id:String):AssemblyFrame;
}
