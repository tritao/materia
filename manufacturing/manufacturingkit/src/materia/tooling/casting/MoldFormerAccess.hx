package materia.tooling.casting;

import materia.assembly.AssemblyFrames as F;
import materia.casting.CastingDraftSections;
import materia.casting.CastingFeature;
import materia.casting.CastingProfileGeometry;
import materia.casting.CastingRegion;
import materia.tooling.ToolingDocument;
import materia.tooling.ToolingEnums.MachiningSide;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.casting.CastingMoldPlan.MoldVolume;
import materia.tooling.casting.CastingMoldPlan.MoldVolumeProfile;
import materia.tooling.panel.PanelCodec;
import materia.tooling.panel.PanelContours;
import materia.tooling.panel.PanelJoints;

typedef FormerWithdrawal = {
  var x:Float;
  var y:Float;
  var z:Float;
}

/** Source-section access through a planar panel wall. Source dimensions remain
 * finished geometry; cutter compensation belongs to CamKit.
 */
class MoldFormerAccess {
  static inline final EPS = 1e-7;

  static function sectionFeature(d:ToolingDocument, feature:CastingFeature, direction:FormerWithdrawal):CastingFeature {
    final copy = materia.casting.CastingFeatureCodec.copy([feature])[0];
    if (copy.draft.degrees != 0) return copy;
    return {
      id: copy.id,
      kind: copy.kind,
      geometry: copy.geometry,
      openings: copy.openings,
      draft: {
        degrees: copy.draft.degrees,
        axis: F.transformVector(F.inverse(d.setup.sourceToMold), direction.x, direction.y, direction.z)
      },
      cornerRadius: copy.cornerRadius,
      owner: copy.owner,
      adjustable: copy.adjustable
    };
  }

  public static function supported(d:ToolingDocument, feature:CastingFeature, direction:FormerWithdrawal):Bool {
    if (Math.abs(direction.z) > 1 - EPS) return true;
    if (Math.abs(direction.z) > EPS
      || (Math.abs(direction.x) < 1 - EPS && Math.abs(direction.y) < 1 - EPS)) {
      return false;
    }
    final source = sectionFeature(d, feature, direction);
    // Without draft the authored radius belongs to the original XY prism.
    // A transverse pull needs a true section, never a reoriented fillet.
    if (feature.draft.degrees == 0 && feature.cornerRadius > 0) {
      final local = F.transformVector(F.inverse(feature.geometry.pose),
        source.draft.axis.x,
        source.draft.axis.y,
        source.draft.axis.z);
      if (Math.abs(local.z) < 1 - EPS) return false;
    }
    if (CastingDraftSections.unsupportedReason(d.input.envelope, source) != null) return false;
    final normal = F.transformVector(d.setup.sourceToMold, source.draft.axis.x, source.draft.axis.y,
      source.draft.axis.z);
    if (normal.x * direction.x + normal.y * direction.y + normal.z * direction.z < 1 - EPS) return false;
    return feature.openings.count(opening -> opening.kind == CastingOpeningKind.BodyFace) == 1;
  }

  public static function add(plan:CastingMoldPlan,
      feature:CastingFeature,
      direction:FormerWithdrawal,
      volume:MoldVolume,
      exclusions:Array<CastingRegion>,
      registeredEPS:Bool = false):Array<CastingRegion> {
    // Rigid bed-facing tools leave after the bed is removed. Registered
    // EPS uses registeredBedAccess explicitly, before its material conversion.
    if (Math.abs(direction.z) > 1 - EPS) return [];
    try return build(plan, feature, direction, volume,
      exclusions, registeredEPS) catch (error:Exception) throw "Former access " + feature.id + ": " + '$error';
  }

  /** Bed access lives entirely outside the source envelope. A rectangular
   * removable neck can therefore include front-face backing without rounding
   * or enlarging the casting cavity. It uses the existing relieved profile.
   */
  public static function registeredBedAccess(plan:CastingMoldPlan,
      feature:CastingFeature,
      volume:MoldVolume,
      exclusions:Array<CastingRegion>):Array<CastingRegion> {
    final d = plan.document;
    final r = d.recipe;
    var bedIndex = -1;
    for (i in 0...plan.panels.members.length) {
      if (plan.panels.members[i].panel.id == "bed") {
        bedIndex = i;
        break;
      }
    }
    final bed = plan.panels.members[bedIndex];
    final bounds = MoldRegions.exactBounds(MoldRegions.feature(d, feature.id), feature.id);
    final inner = bed.pose.z + r.panel.measuredThickness;
    if (bounds.z < inner - EPS) throw "Source opening is below the mold bed: " + feature.id;
    final margin = r.minimumLigament;
    final cx = bounds.x + bounds.width / 2;
    final cy = bounds.y + bounds.depth / 2;
    final width = Math.max(bounds.width + 2 * margin, r.routerDiameter + 2 * margin);
    final height = Math.max(bounds.depth + 2 * margin, r.routerDiameter + 2 * margin);
    final contour = PanelContours.relievedRectangle(cx - bed.pose.x,
      cy - bed.pose.y, width, height, r.routerDiameter / 2);
    // The through-bed profile may enter a wall's dry bottom rebate.
    // Above the bed it stops at the actual inner wall planes instead.
    final neck:Null<CastingRegion> = bounds.z > inner + EPS ? Intersection([
      Placed({
        solid: Prism(contour, bounds.z - inner),
        pose: F.compose(bed.pose, F.translation(0, 0, r.panel.measuredThickness))
      }),
      MoldRegions.box(plan.cavity)
    ]) : null;
    if (neck != null && MoldRegions.volume(Intersection([neck, MoldRegions.envelope(d)]),
      feature.id) > EPS) {
      throw "Bed access would change source casting geometry: " + feature.id;
    }
    final operation = PanelJoints.operation(materia.tooling.ToolingIds.derive("access-", feature.id),
      InsideProfile,
      contour,
      r.panel.measuredThickness,
      r.routerDiameter, {
        side: MachiningSide.PositiveZ,
        through: true,
        relief: r.routerDiameter
      });
    bed.panel.operations.push(operation);
    bed.panel.contactOpenings.push(operation.id);
    plan.panels.members[bedIndex] = {panel: PanelCodec.copy(bed.panel), pose: bed.pose, withdrawal: bed.withdrawal};
    final profile:MoldVolumeProfile = {
      panelId: bed.panel.id,
      operationId: operation.id,
      contour: operation.contour,
      pose: bed.pose,
      depth: operation.depth,
      subtract: exclusions.copy()
    };
    volume.profiles.push(profile);
    final flange:CastingRegion = Placed({
      solid: Cut(materia.casting.CastingSolid.Box(width + 2 * r.hardware.formerFlangeMargin,
        height + 2 * r.hardware.formerFlangeMargin,
        r.hardware.formerFlangeThickness)),
      pose: F.translation(cx, cy, bed.pose.z - r.hardware.formerFlangeThickness)
    });
    final extensions:Array<CastingRegion> = [flange];
    if (neck != null) extensions.unshift(neck);
    for (region in extensions) volume.regions.push(Difference(region, exclusions.copy()));
    plan.openings.push({
      panelId: bed.panel.id,
      operationId: operation.id,
      kind: ToolingOpening,
      sealingIds: [volume.id],
      protection: null,
      sealSpec: r.hardware.sealMaterial
    });
    return extensions.concat([MoldRegions.profile(profile)]);
  }

  static function build(plan:CastingMoldPlan,
      feature:CastingFeature,
      direction:FormerWithdrawal,
      volume:MoldVolume,
      exclusions:Array<CastingRegion>,
      registeredEPS:Bool):Array<CastingRegion> {
    final d = plan.document;
    final r = d.recipe;
    if (!supported(d, feature, direction)) throw "Unsupported source opening or withdrawal";
    final section = CastingDraftSections.derive(d.input.envelope, sectionFeature(d, feature, direction));
    final opening = F.compose(d.setup.sourceToMold, F.compose(section.pose, F.translation(0, 0, section.depth)));
    final wallId = if (Math.abs(direction.x)
      > 0.9)(if (direction.x > 0) "east" else "west") else if (direction.y > 0) "north" else "south";
    var wallIndex = -1;
    for (i in 0...plan.panels.members.length) {
      if (plan.panels.members[i].panel.id == wallId) {
        wallIndex = i;
        break;
      }
    }
    final wall = plan.panels.members[wallIndex];
    final local = F.compose(F.inverse(wall.pose), opening);
    final normal = F.transformVector(local, 0, 0, 1);
    final u = F.transformVector(local, 1, 0, 0);
    if (Math.abs(local.z) > EPS
      || normal.z < 1 - EPS || Math.abs(u.z) > EPS) {
      throw "Source withdrawal section is not on its panel contact plane";
    }
    var contour = PanelContours.placed(section.opening, Math.atan2(u.y, u.x), local.x, local.y);
    if (registeredEPS) {
      // A dry registration neck occupies the wall thickness outside the
      // source envelope. Its relief belongs to the matched EPS neck and
      // panel opening, never the finished casting cavity.
      final sourceBounds = CastingProfileGeometry.bounds(contour);
      final margin = r.minimumLigament;
      contour = PanelContours.relievedRectangle(sourceBounds.x + sourceBounds.width / 2,
        sourceBounds.y + sourceBounds.height / 2,
        sourceBounds.width + 2 * margin,
        sourceBounds.height + 2 * margin,
        r.routerDiameter / 2);
    }
    final operation = PanelJoints.operation(materia.tooling.ToolingIds.derive("access-", feature.id),
      InsideProfile,
      contour,
      r.panel.measuredThickness,
      r.routerDiameter, {
        side: MachiningSide.PositiveZ,
        through: true,
        relief: registeredEPS ? r.routerDiameter : null
      });
    wall.panel.operations.push(operation);
    wall.panel.contactOpenings.push(operation.id);
    plan.panels.members[wallIndex] = {
      panel: PanelCodec.copy(wall.panel),
      pose: wall.pose,
      withdrawal: wall.withdrawal
    };
    volume.profiles.push({
      panelId: wall.panel.id,
      operationId: operation.id,
      contour: operation.contour,
      pose: wall.pose,
      depth: operation.depth,
      subtract: exclusions.copy()
    });
    final bounds = CastingProfileGeometry.bounds(contour);
    final margin = r.hardware.formerFlangeMargin;
    final flange = CastingRegion.Placed({
      solid: Cut(materia.casting.CastingSolid.Box(bounds.width + 2 * margin,
        bounds.height + 2 * margin,
        r.hardware.formerFlangeThickness)),
      pose: F.compose(wall.pose,
        F.translation(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2, operation.depth))
    });
    volume.regions.push(CastingRegion.Difference(flange, exclusions.copy()));
    plan.openings.push({
      panelId: wall.panel.id,
      operationId: operation.id,
      kind: ToolingOpening,
      sealingIds: [volume.id],
      protection: null,
      sealSpec: r.hardware.sealMaterial
    });
    return [flange, MoldRegions.profile(volume.profiles[volume.profiles.length - 1])];
  }
}
