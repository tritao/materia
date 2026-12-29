import materia.spatial.Vec3;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.SetupStock;

/** Broad stock for geometry round-trip fixtures; focused tests use real bounds. */
class CamTestSetup {
  public static function standard():Setup return Setup("1",
    Vec3(0, 0, 0),
    SetupStock({minX: -1.0, maxX: 1.0, minY: -1.0, maxY: 1.0, top: 0.0, bottom: -1.0, safeZ: 0.005}));
}
