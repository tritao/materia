package materia.tooling.process;

import materia.tooling.casting.CastingMoldPlan.MoldFixtures;
import materia.tooling.casting.MoldCores;

import materia.assembly.AssemblyFrames as F;
import materia.casting.BoxAlgebra;
import materia.casting.CastingProfile.CastingSegment;
import materia.casting.CastingProfileGeometry;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.casting.CastingMoldPlan.MoldBox;
import materia.tooling.casting.CastingMoldPlanner;
import materia.tooling.panel.PanelContours;

/** Orthogonal material projection. Curved openings are never credited without
 * an exact model: affected footprints stay blocked and explicitly Unsupported.
 */
class FillTooling {
  public static function project(p:CastingMoldPlan):{blockers:Array<MoldBox>, unsupportedIds:Array<String>} {
    final blockers:Array<MoldBox> = [], unsupportedIds:Array<String> = [];
    final fill = p.document.setup.fillHeightMm;
    function add(box:MoldBox):Bool {
      if (box.z + box.height < fill - 1e-7) return false;
      final footprint:MoldBox = {
        x: box.x,
        y: box.y,
        z: p.envelope.z,
        width: box.width,
        depth: box.depth,
        height: p.envelope.height
      };
      final clip = BoxAlgebra.intersection(footprint, p.envelope);
      if (clip == null) return false;
      blockers.push({x: clip.x, y: clip.y, z: 0, width: clip.width, depth: clip.depth, height: 1});
      return true;
    }
    function prism(contour:Array<CastingSegment>,
        depth:Float, pose:materia.assembly.AssemblyRecord.AssemblyFrame):Array<MoldBox> {
      final xs = [for (edge in contour) edge.start.x];
      final ys = [for (edge in contour) edge.start.y];
      std.Comparison.sort(xs);
      std.Comparison.sort(ys);
      final boxes:Array<MoldBox> = [];
      for (i in 0...xs.length - 1) {
        for (j in 0...ys.length - 1) {
          if (xs[i + 1] - xs[i] > 1e-7
            && ys[j + 1] - ys[j] > 1e-7 && CastingProfileGeometry.inside(contour,
            (xs[i] + xs[i + 1]) / 2,
            (ys[j] + ys[j + 1]) / 2)) {
            boxes.push(CastingMoldPlanner.box(xs[i + 1] - xs[i],
              ys[j + 1] - ys[j],
              depth,
              F.compose(pose, F.translation((xs[i] + xs[i + 1]) / 2, (ys[j] + ys[j + 1]) / 2, 0))));
          }
        }
      }
      return boxes;
    }
    function orthogonal(contour:Array<CastingSegment>):Bool return !contour.any(edge -> edge.center != null
      || (Math.abs(edge.end.x - edge.start.x) > 1e-7 && Math.abs(edge.end.y - edge.start.y) > 1e-7));
    for (member in p.panels.members.concat(p.supportPanels)) {
      final outline = PanelContours.outside(member.panel), thickness = member.panel.stock.measuredThickness;
      final bounds = CastingProfileGeometry.bounds(outline);
      final broad = CastingMoldPlanner.box(bounds.width,
        bounds.height,
        thickness,
        F.compose(member.pose, F.translation(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2, 0)));
      final old = blockers.length;
      if (!add(broad)) continue;
      blockers.splice(old, 1);
      if (!orthogonal(outline)) {
        add(broad);
        unsupportedIds.push(member.panel.id);
        continue;
      }
      var material = prism(outline, thickness, member.pose);
      for (op in member.panel.operations) {
        if (op.kind != OutsideProfile) {
          final pose = op.side == materia.tooling.ToolingEnums.MachiningSide.PositiveZ ? F.compose(member.pose,
            F.translation(0, 0, thickness - op.depth)) : member.pose;
          if (orthogonal(op.contour)) {
            material = BoxAlgebra.subtract(material, prism(op.contour, op.depth, pose));
          }
          else {
            final cutBounds = CastingProfileGeometry.bounds(op.contour);
            final cut = CastingMoldPlanner.box(cutBounds.width,
              cutBounds.height,
              op.depth,
              F.compose(pose, F.translation(cutBounds.x + cutBounds.width / 2, cutBounds.y + cutBounds.height / 2, 0)));
            final before = blockers.length;
            if (add(cut)) {
              blockers.splice(before, 1);
              unsupportedIds.push(member.panel.id);
            }
          }
        }
      }
      for (box in material) add(box);
    }
    for (volume in [for (f in p.formers) f.volume].concat(MoldFixtures.allVolumes(p))) {
      var material = volume.pieces.copy();
      for (cut in volume.cuts) {
        if (orthogonal(cut.operation.contour)) {
          material = BoxAlgebra.subtract(material,
            prism(cut.operation.contour, cut.operation.depth, cut.pose));
        }
        else {
          final bounds = CastingProfileGeometry.bounds(cut.operation.contour);
          final before = blockers.length;
          if (add(CastingMoldPlanner.box(bounds.width,
            bounds.height,
            cut.operation.depth,
            F.compose(cut.pose, F.translation(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2, 0))))) {
            blockers.splice(before, 1);
            unsupportedIds.push(volume.id);
          }
        }
      }
      for (box in material) add(box);
      for (profile in volume.profiles) {
        final exact = materia.tooling.casting.MoldRegions
          .boxes(materia.casting.CastingRegion.Difference(materia.casting.CastingRegion.Placed({
            solid: materia.casting.CastingFeature.CastingGeometrySolid.Prism(profile.contour, profile.depth),
            pose: profile.pose
          }),
          profile.subtract));
        if (exact != null) {
          for (box in exact) add(box);
        }
        else {
          final bounds = CastingProfileGeometry.bounds(profile.contour);
          if (add(CastingMoldPlanner.box(bounds.width,
            bounds.height,
            profile.depth,
            F.compose(profile.pose, F.translation(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2, 0))))) {
            unsupportedIds.push(volume.id);
          }
        }
      }
    }
    for (core in p.cores) {
      final exact = materia.tooling.casting.MoldRegions.boxes(core.cavity);
      if (exact != null) {
        for (box in exact) add(box);
      }
      else {
        final bounds = MoldCores.stockBounds(core.cavity, core.id);
        if (bounds.z + bounds.height >= fill) unsupportedIds.push(core.id);
      }
    }
    for (insert in p.document.input.inserts) {
      final boxes = materia.tooling.casting.MoldRegions.boxes(materia.tooling.casting.MoldRegions.insert(p.document,
        insert.id));
      if (boxes == null) unsupportedIds.push(insert.id);
      else for (box in boxes) add(box);
    }
    final unique:Array<String> = [];
    for (id in unsupportedIds) {
      if (!unique.contains(id)) unique.push(id);
    }
    std.Comparison.sort(unique);
    return {blockers: BoxAlgebra.subtract(blockers, []), unsupportedIds: unique};
  }
}
