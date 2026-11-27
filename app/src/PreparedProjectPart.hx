package app;

import app.PortableCadGeometry.PreparedCadGeometry;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalPart;

typedef PreparedProjectPart = {
  var id:String;
  var geometry:PreparedCadGeometry;
  var physical:AssemblyPhysicalPart;
};
