package bimkit;

import bimkit.IfcExportContext.HostedOpeningRecord;
import bimkit.IfcExporter.IfcProperty;
import bimkit.IfcGeometry.IfcPlane;
import bimkit.IfcGeometry.IfcPoint3;
import bimkit.core.Opening;

/** Collects and emits IFC4 opening types, hosted doors/windows, void elements, and fill relations. */
internal class IfcExportOpenings {
  final ctx:IfcExportContext;
  final geom:IfcExportGeometry;
  final details:IfcExportDetails;

  public function new(ctx:IfcExportContext, geom:IfcExportGeometry, details:IfcExportDetails) {
    this.ctx = ctx;
    this.geom = geom;
    this.details = details;
  }

  public function collectOpenings():Void {
    final seen = Map<String, Bool>();
    function pushCoreOpening(storeyId:String, wallId:String, wallDepth:Float, along:Float, o:Opening):Void {
      seen.set(o.id, true);
      final isDoor = o.kind == "door";
      final key = '${o.kind}:$wallDepth:${o.width}:${o.height}:${o.frame()}:${o.layoutKey(wallDepth)}';
      final props = ctx.sourceProps(o.id);
      if (o.installationGap > 0) {
        props.push(IfcProperty("ifc.ArchKit.InstallationGap", LengthMm(o.installationGap)));
        props.push(IfcProperty("ifc.ArchKit.CutBelow", LengthMm(o.cutBelow())));
      }
      ctx.hostedOpenings.push(HostedOpeningRecord(o.id, storeyId, wallId, o.label, isDoor, along, o.sill, o.width,
        o.height, wallDepth, wallDepth,
        o.installationGap, o.cutBelow(), key, key, props, []));
    }
    for (level in ctx.building.storeys) {
      for (w in level.walls) {
        ctx.wallStorey.set(w.id, level.id);
        ctx.wallDepthById.set(w.id, w.assembly.thickness);
        for (o in w.openings) {
          pushCoreOpening(level.id, w.id, w.assembly.thickness, o.along - w.startTrim, o);
        }
      }
      for (part in ctx.building.polygonParts(level)) {
        if (!part.floor) {
          ctx.wallStorey.set(part.id, level.id);
          ctx.wallDepthById.set(part.id, part.depth);
          for (o in part.openings) {
            pushCoreOpening(level.id, part.id, part.depth, o.along, o);
          }
        }
      }
    }
    final extras = ctx.options.extraOpenings;
    if (extras != null) {
      for (extra in extras) {
        if (seen.exists(extra.id)) continue;
        final storeyId = ctx.wallStorey.get(extra.wallId);
        if (storeyId == null) throw BimError("IFC extra opening references unknown host wall: " + extra.wallId);
        final wallDepth = ctx.wallDepthById.get(extra.wallId) ?? extra.depth;
        final props = ctx.sourceProps(extra.id);
        for (p in extra.properties) props.push(p);
        ctx.hostedOpenings.push(HostedOpeningRecord(extra.id, storeyId, extra.wallId, extra.label, extra.isDoor,
          extra.along, extra.sill,
          extra.width, extra.height, extra.depth, wallDepth, extra.installationGap, extra.cutBelow,
          extra.typeKey, extra.typeName, props, extra.typeProperties));
      }
    }
  }

  public function createOpeningTypes():Void {
    final seenTypes = Map<String, HostedOpeningRecord>();
    final typeKeys:Array<String> = [];
    for (opening in ctx.hostedOpenings) {
      if (!seenTypes.exists(opening.typeKey)) {
        seenTypes.set(opening.typeKey, opening);
        typeKeys.push(opening.typeKey);
      }
    }
    std.Comparison.sort(typeKeys);
    for (key in typeKeys) {
      final sample = seenTypes.get(key);
      if (sample == null) continue;
      final guid = ctx.derivedGlobalId("type:" + key);
      final psets = details.createPropertySetEntities("type:" + key, sample.typeProperties, false);
      final common = [
        IfcStepWriter.string(guid),
        "#" + ctx.ownerHistory,
        IfcStepWriter.string(sample.typeName),
        "$",
        "$",
        psets.length == 0 ? "$" : IfcStepWriter.idSet(psets),
        "$",
        "$",
        "$"
      ];
      final entity = sample.isDoor
        ? ctx.step.add("IFCDOORTYPE", common.concat([".DOOR.", ".NOTDEFINED.", ".T.", "$"]))
        : ctx.step.add("IFCWINDOWTYPE", common.concat([".WINDOW.", ".NOTDEFINED.", ".T.", "$"]));
      ctx.typeIds.set(key, entity);
    }
  }

  public function createHostedOpenings():Void {
    for (opening in ctx.hostedOpenings) {
      final wallEntity = ctx.productIds.get(opening.wallId);
      final wallPlacement = ctx.productPlacements.get(opening.wallId);
      if (wallEntity == null || wallPlacement == null) {
        throw BimError("IFC host wall is missing for opening: " + opening.id);
      }
      final gap = opening.installationGap;
      final bottom = gap + opening.cutBelow;
      final localOpening = IfcPlane(IfcPoint3(opening.along - gap, -IfcStepWriter.OpeningOverlap,
        opening.sill - bottom),
        IfcPoint3.unitX(),
        IfcPoint3.unitZ());
      final openingPlacement = geom.addLocalPlacementRelative(wallPlacement, localOpening);
      final localFilling = IfcPlane(IfcPoint3(gap, IfcStepWriter.OpeningOverlap, bottom),
        IfcPoint3.unitX(),
        IfcPoint3.unitZ());
      final fillingPlacement = geom.addLocalPlacementRelative(openingPlacement, localFilling);

      final fillingGuid = ctx.tagGuid(opening.id);
      final joinery = ctx.joineryMeshes.get(opening.id);
      final fillingRep = if (joinery != null && joinery.length > 0) {
        "#" + geom.addPartGeometryTessellation(joinery);
      } else {
        "#" + geom.addBoxRepresentation(opening.width, opening.depth, opening.height, true);
      };
      final ifcType = opening.isDoor ? "IFCDOOR" : "IFCWINDOW";
      final predefined = opening.isDoor ? ".DOOR." : ".WINDOW.";
      final fillingEntity = ctx.step.add(ifcType, [
        IfcStepWriter.string(fillingGuid),
        "#" + ctx.ownerHistory,
        IfcStepWriter.string(opening.label),
        "$",
        "$",
        "#" + fillingPlacement,
        fillingRep,
        "$",
        IfcStepWriter.real(IfcStepWriter.toMeters(opening.height)),
        IfcStepWriter.real(IfcStepWriter.toMeters(opening.width)),
        predefined,
        ".NOTDEFINED.",
        "$"
      ]);
      ctx.registerProduct(opening.id, fillingEntity, fillingPlacement, fillingGuid,
        opening.isDoor ? BimSchema.Door : BimSchema.Window);
      ctx.addStoreyProduct(opening.storeyId, fillingEntity);
      ctx.addPset(opening.id, fillingEntity, opening.properties);

      final typed = ctx.instancesByType.get(opening.typeKey);
      if (typed == null) ctx.instancesByType.set(opening.typeKey, [fillingEntity]);
      else typed.push(fillingEntity);

      // Opening void + voids/fills relations preserving hosted identity on re-import.
      final openingGuid = ctx.registerGuid(IfcStepWriter.ifcGuid("hosted:" + fillingGuid + ":opening"));
      final voidsGuid = ctx.registerGuid(IfcStepWriter.ifcGuid("hosted:" + fillingGuid + ":relationship:voids"));
      final fillsGuid = ctx.registerGuid(IfcStepWriter.ifcGuid("hosted:" + fillingGuid + ":relationship:fills"));
      final openingDepth = opening.wallDepth + IfcStepWriter.OpeningOverlap * 2.0;
      final openingShape = geom.addBoxRepresentation(opening.width + 2.0 * gap,
        openingDepth,
        opening.height + 2.0 * gap + opening.cutBelow,
        true);
      final openingEntity = ctx.step.add("IFCOPENINGELEMENT", [
        IfcStepWriter.string(openingGuid),
        "#" + ctx.ownerHistory,
        IfcStepWriter.string(opening.label + " Opening"),
        "$",
        "$",
        "#" + openingPlacement,
        "#" + openingShape,
        "$",
        ".OPENING."
      ]);
      ctx.addPset("opening:" + opening.id, openingEntity, [
        IfcProperty("along", LengthMm(opening.along)),
        IfcProperty("sill", LengthMm(opening.sill)),
        IfcProperty("output", Label("opening"))
      ]);
      ctx.step.add("IFCRELVOIDSELEMENT", [
        IfcStepWriter.string(voidsGuid),
        "#" + ctx.ownerHistory,
        "$",
        "$",
        "#" + wallEntity,
        "#" + openingEntity
      ]);
      ctx.step.add("IFCRELFILLSELEMENT", [
        IfcStepWriter.string(fillsGuid),
        "#" + ctx.ownerHistory,
        "$",
        "$",
        "#" + openingEntity,
        "#" + fillingEntity
      ]);
    }
  }
}
