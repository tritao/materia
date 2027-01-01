package materia.building.delivery;

import materia.arch.BuildingExtension;
import materia.building.BuildingDomains;
import materia.framing.authoring.FramingAuthoring;
import materia.mep.MepAuthoring;

/** Steel framing, cabinetry and the Portuguese rules: what the command line, the web viewer and the editor ship with. */
class AecBuildingDefaults {
  /** MEP routing, which building sources are loaded with next to structural framing. */
  public static function extensions():Array<BuildingExtension> return MepAuthoring.extensions();

  public static function domains():BuildingDomains
    return BuildingDomains(FramingAuthoring.extension(), MepAuthoring.extension(), [PortugueseCodeRules()],
      FramingSteel(), CabinetryMillwork());
}
