package materia.bim.examples;

import materia.bim.core.Assembly;
import materia.bim.core.Building;
import materia.bim.core.Layer;
import materia.bim.core.Opening;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.bim.geometry.LiveModel;

/** Minimal straight-wall hosting example backed by `materia.bim.core.Building` + `LiveModel`. */
class HostedWall {
  public static function build():LiveModel {
    final assembly = Assembly("ext", "Exterior wall", 200, [Layer("core", "Masonry", 200)]);
    final window = Opening("win-1", "Window 1", "window", 1800, 1200, 1500, 900, 80);
    final wall = Wall("wall-1", "Exterior wall", "", "", "", assembly, 0, 0, false, 6000, [window], 0, 0);
    final storey = Storey("ground", "Ground", 0, 3000, 3000, [], [], [], [wall]);
    final building = switch Building.create("hosted-wall", "Hosted Wall", [storey]) {
      case Ok(b): b;
      case Err(e): throw Exception(e);
    };
    return LiveModel(building);
  }
}
