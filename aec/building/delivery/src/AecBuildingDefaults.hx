package materia.building.delivery;

import materia.building.BuildingDomains;
import materia.framing.authoring.FramingAuthoring;

/** Steel framing, cabinetry and the Portuguese rules: what the command line, the web viewer and the editor ship with. */
class AecBuildingDefaults {
  public static function domains():BuildingDomains
    return BuildingDomains(FramingAuthoring.extension(), [PortugueseCodeRules()], FramingSteel(), CabinetryMillwork());
}
