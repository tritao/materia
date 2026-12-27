package projectkit.scene;

import materia.assembly.AssemblyPhysical.AssemblyPhysicalPart;
import projectkit.scene.PortableCadGeometry.PreparedCadGeometry;

typedef PreparedProjectPart = {
  var id:String;
  var geometry:PreparedCadGeometry;
  var physical:AssemblyPhysicalPart;
};
