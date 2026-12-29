package materia.arch;

import materia.arch.ConstructionContext.BuildingParts;
import materia.bim.core.Building;

/** The building on its surveyed site, with grading, earthwork and drainage. */
internal class ConstructionSite {
  public static function createBuildingWithSite(id:String, input:BuildingInput,
      parts:BuildingParts):Result<Building, String> {
    final survey = try Survey.resolve(input);
    final site = input.terrain.length > 0 ? input.terrain[0] : null;
    final platforms:Array<materia.terrain.Grading.Platform> = [];
    if (site != null) {
      for (p in site.platform) {
        final shape = try Survey.footprint(p.platformRings);
        if (shape == null) return Err("Draw an outline for " + p.header.labels[0]);
        final spec = materia.terrain.Grading(true, 0, 0, 0, 0, p.slopeX, p.slopeY, p.platformEdge, p.platformBatter,
          p.wallThickness.amount, 0, shape,
          p.wallBase ? materia.terrain.Grading.WallBaseSpec(p.wallBaseThickness.amount, p.wallToe.amount,
          p.wallHeel.amount) : null);
        final platformId = try Plan.identity(p.header);
        if (site.gradeSite
          && site.boundedGrade) {
          platforms.push(materia.terrain.Grading.Platform(platformId, p.gradeLevel.amount, spec));
        }
      }
    }
    return Building.create(id, input.header.labels[0], parts.storeys, {
      members: parts.columns,
      spans: parts.beams,
      covers: parts.roofs,
      flights: parts.stairs,
      strip: parts.strip,
      mat: parts.mat,
      terrain: survey,
      clearance: site != null && site.excavate ? site.clearance.amount : null,
      grade: site != null && site.gradeSite ? site.gradeLevel.amount : null,
      grading: site == null ? null : materia.terrain.Grading(site.gradeSite && site.boundedGrade, site.platformX.amount,
        site.platformY.amount, site.platformWidth.amount, site.platformDepth.amount, site.slopeX, site.slopeY,
        site.platformEdge, site.platformBatter, site.wallThickness.amount, site.excavate ? site.pitBatter : 0,
        try Survey.footprint(site.platformRings),
        site.wallBase ? materia.terrain.Grading.WallBaseSpec(site.wallBaseThickness.amount, site.wallToe.amount,
        site.wallHeel.amount) : null),
      platforms: platforms,
      earthworkStage: site?.earthworkStage ?? "excavation",
      drains: site != null && (site.showRunoff || site.cutChannels)
        ? materia.terrain.Drainage.DrainSpec(site.drainOutlets,
        site.drainChannels,
        site.cutChannels ? materia.terrain.ChannelCut.ChannelProfile(site.channelWidth.amount, site.channelDepth.amount,
        site.channelBatter) : null,
        site.showRunoff) : null
    });
  }
}
