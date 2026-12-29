package materia.project.scene;

import materia.assembly.AssemblyPhysical.AssemblyPhysicalPart;
import materia.project.scene.PortableCadGeometry.PreparedCadGeometry;

typedef PreparedProjectPart = {
  var id:String;
  var geometry:PreparedCadGeometry;
  var physical:AssemblyPhysicalPart;
};
