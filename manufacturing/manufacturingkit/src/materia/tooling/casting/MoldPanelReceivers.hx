package materia.tooling.casting;

import materia.assembly.AssemblyFrames as F;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.casting.CastingMoldPlan.MoldVolume;
import materia.tooling.panel.PanelCodec;
import materia.tooling.panel.PanelContours;
import materia.tooling.panel.PanelJoints;

/** Proud raw steel sits in a routed shell-panel rebate. The matched cured closure fills
 * the cutter relief and clearance, so no resin-side gap is silently ignored. */
class MoldPanelReceivers {
  /** Cure the actual clearance/relief around a dry-fitted datum. Its drilled
   * holes remain dry access passages, not compound-filled receiver volume. */
  public static function datum(plan:CastingMoldPlan,
      insertId:String,
      bed:materia.tooling.panel.PanelAssemblyPlan.PanelPlacement,
      volume:MoldVolume,
      pocketId:String):Void {
    final operations = bed.panel.operations.filter(operation -> operation.id == pocketId);
    if (operations.length != 1 || operations[0].through
      || operations[0].side != materia.tooling.ToolingEnums.MachiningSide.PositiveZ) {
      throw "Datum closure needs its actual blind receiver: " + pocketId;
    }
    final operation = operations[0];
    final copied = MoldRegions.MoldVolumeRecords.copy(volume);
    final gross:MoldVolume = {
      id: copied.id,
      material: copied.material,
      pieces: copied.pieces,
      regions: copied.regions,
      profiles: copied.profiles,
      cuts: []
    };
    final sealId = materia.tooling.ToolingIds.derive("receiver-seal-", volume.id);
    plan.seals.push({
      panelId: bed.panel.id,
      insertId: insertId,
      materialSpec: plan.document.recipe.hardware.sealMaterial,
      volume: {
        id: sealId,
        material: SealantStock,
        pieces: [],
        cuts: [],
        regions: [],
        profiles: [{
          panelId: bed.panel.id,
          operationId: pocketId,
          contour: operation.contour,
          depth: operation.depth,
          pose: F.compose(bed.pose, F.translation(0, 0, bed.panel.stock.measuredThickness - operation.depth)),
          subtract: [MoldRegions.tooling(gross)]
        }]
      }
    });
    final openings =
      plan.openings.filter(opening -> opening.panelId == bed.panel.id && opening.operationId == pocketId);
    if (openings.length != 1) throw "Datum closure needs one receiver opening: " + pocketId;
    openings[0].sealingIds.push(sealId);
  }

  public static function add(plan:CastingMoldPlan):Void {
    final d = plan.document;
    final r = d.recipe;
    for (panelIndex in 0...plan.panels.members.length) {
      final panel = plan.panels.members[panelIndex];
      var withdrawal = panel.withdrawal;
      final t = panel.panel.stock.measuredThickness;
      final sign = switch panel.panel.contactFace {
        case materia.tooling.ToolingEnums.ContactFace.PositiveZ:
          -1.0;
        case materia.tooling.ToolingEnums.ContactFace.NegativeZ:
          1.0;
        case materia.tooling.ToolingEnums.ContactFace.None:
          0.0;
        default:
          throw "Unknown receiver panel contact face: " + panel.panel.id;
      };
      if (sign == 0) continue;
      final surface = sign < 0 ? t : 0.0;
      for (insert in d.input.inserts) {
        for (end in materia.casting.InsertSpec.InsertBodyCodec.planarEndFrames(insert.body)) {
          final pose = F.compose(d.setup.sourceToMold, insert.pose);
          final face = F.compose(pose, end);
          final local = F.compose(F.inverse(panel.pose), face);
          final normal = F.transformVector(local, 0, 0, 1);
          final depth = (local.z - surface) * sign;
          if (depth <= 1e-7) continue;
          if (normal.z * sign
            < 1 - 1e-7) {
            throw "Proud steel needs an aligned shell receiver: " + panel.panel.id + "/" + insert.id;
          }
          if (depth + r.minimumLigament
            > t) {
            throw "Proud steel consumes the panel's remaining ligament: " + panel.panel.id + "/" + insert.id;
          }
          // A blind proud-steel receiver cannot slide vertically past
          // its insert. Release this panel along its outward normal;
          // the exact graph then requires the bed to leave its slot first.
          final outward = F.transformVector(panel.pose, 0, 0, sign);
          withdrawal = {x: outward.x, y: outward.y, z: outward.z};
          final clearance = r.jointClearance;
          var contour = switch materia.casting.InsertSpec.InsertBodyCodec.mouth(insert.body) {
            case Box(width, height, _):
              PanelContours.relievedRectangle(0, 0, width + 2 * clearance, height + 2 * clearance,
                r.routerDiameter / 2);
            case Cylinder(diameter, _):
              PanelContours.circle(0, 0, diameter / 2 + clearance);
          };
          final u = F.transformVector(local, 1, 0, 0);
          contour = PanelContours.placed(contour, Math.atan2(u.y, u.x), local.x, local.y);
          final id = materia.tooling.ToolingIds.derive("steel-rebate-", insert.id, "-" + panel.panel.id);
          final side = sign < 0
            ? materia.tooling.ToolingEnums.MachiningSide.PositiveZ
            : materia.tooling.ToolingEnums.MachiningSide.NegativeZ;
          final operation = PanelJoints.operation(id,
            Pocket,
            contour,
            depth,
            r.routerDiameter, {
              side: side,
              through: false,
              relief: r.routerDiameter
            });
          panel.panel.operations.push(operation);
          panel.panel.contactOpenings.push(id);
          final sealId = materia.tooling.ToolingIds.derive("steel-seal-", insert.id, "-" + panel.panel.id);
          plan.seals.push({
            panelId: panel.panel.id,
            insertId: insert.id,
            materialSpec: r.hardware.sealMaterial,
            volume: {
              id: sealId,
              material: SealantStock,
              pieces: [],
              cuts: [],
              regions: [],
              profiles: [{
                panelId: panel.panel.id,
                operationId: id,
                contour: operation.contour,
                depth: depth,
                pose: F.compose(panel.pose, F.translation(0, 0, sign < 0 ? t - depth : 0)),
                subtract: [MoldRegions.insert(d, insert.id)]
              }]
            }
          });
          plan.openings.push({
            panelId: panel.panel.id,
            operationId: id,
            kind: ToolingOpening,
            sealingIds: [materia.tooling.ToolingIds.derive("insert-", insert.id), sealId],
            protection: null,
            sealSpec: r.hardware.sealMaterial
          });
        }
      }
      plan.panels.members[panelIndex] = {
        panel: PanelCodec.copy(placeLabel(panel.panel)),
        pose: panel.pose,
        withdrawal: withdrawal
      };
    }
  }
  /** Choose a dry label rectangle from exact cut-boundary candidates. */
  static function placeLabel(panel:materia.tooling.panel.PanelPlan):materia.tooling.panel.PanelPlan {
    final halfW = PanelCodec.LABEL_WIDTH_MM / 2;
    final halfH = PanelCodec.LABEL_HEIGHT_MM / 2;
    final outline = panel.operations.filter(op -> op.kind == OutsideProfile)[0].contour;
    final bounds = materia.casting.CastingProfileGeometry.bounds(outline);
    final xs = [panel.labelX, bounds.x + halfW, bounds.x + bounds.width - halfW];
    final ys = [panel.labelY, bounds.y + halfH, bounds.y + bounds.height - halfH];
    for (op in panel.operations) {
      if (op.kind != OutsideProfile) {
        final b = materia.casting.CastingProfileGeometry.bounds(op.contour);
        xs.push(b.x - halfW);
        xs.push(b.x + b.width + halfW);
        ys.push(b.y - halfH);
        ys.push(b.y + b.height + halfH);
      }
    }
    for (y in ys) {
      for (x in xs) {
        if (!materia.casting.CastingProfileGeometry.containsRect(outline,
          x - halfW, y - halfH, 2 * halfW, 2 * halfH)) {
          continue;
        }
        var clear = true;
        for (op in panel.operations) {
          if (op.kind != OutsideProfile) {
            final b = materia.casting.CastingProfileGeometry.bounds(op.contour);
            if (b.x < x + halfW && b.x + b.width > x - halfW && b.y < y + halfH && b.y + b.height > y - halfH) {
              clear = false;
              break;
            }
          }
        }
        if (clear) {
          return {
            id: panel.id,
            revision: panel.revision,
            stock: panel.stock,
            operations: panel.operations,
            minimumLigament: panel.minimumLigament,
            contactFace: panel.contactFace,
            contactOpenings: panel.contactOpenings,
            labelSide: panel.labelSide,
            labelX: x,
            labelY: y
          };
        }
      }
    }
    throw "No dry label rectangle on receiver panel: " + panel.id;
  }

}
