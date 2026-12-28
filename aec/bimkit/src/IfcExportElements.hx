package bimkit;

import bimkit.IfcGeometry.IfcPlane;
import bimkit.IfcGeometry.IfcPoint3;
import bimkit.IfcGeometry.IfcPrismMesh;
import bimkit.core.PadFooting.ConcreteBox;
import bimkit.core.PolygonRoom;
import bimkit.core.PolygonRoom.PolygonPart;
import bimkit.core.Roof;
import bimkit.core.RoofTrim;
import bimkit.core.Stair;
import bimkit.core.Storey;
import bimkit.core.StripFoundation;
import bimkit.core.Wall;

/** Emits IFC4 spatial root, storeys, spaces, and primary architectural/structural elements. */
internal class IfcExportElements {
  final ctx:IfcExportContext;
  final geom:IfcExportGeometry;

  public function new(ctx:IfcExportContext, geom:IfcExportGeometry) {
    this.ctx = ctx;
    this.geom = geom;
  }

  public function createOwnerHistory(creationTimestamp:String):Void {
    final organization = ctx.step.add("IFCORGANIZATION",
      ["$", IfcStepWriter.string("CadKit"), IfcStepWriter.string("CadKit BIM export"), "$", "$"]);
    final person = ctx.step.add("IFCPERSON", ["$", "$", IfcStepWriter.string("CadKit"), "$", "$", "$", "$", "$"]);
    final user = ctx.step.add("IFCPERSONANDORGANIZATION", ["#" + person, "#" + organization, "$"]);
    final application = ctx.step.add("IFCAPPLICATION",
      ["#" + organization, IfcStepWriter.string("1"), IfcStepWriter.string("CadKit"), IfcStepWriter.string("CadKit")]);
    ctx.ownerHistory = ctx.step.add("IFCOWNERHISTORY",
      ["#" + user, "#" + application, "$", ".ADDED.", "$", "$", "$", creationTimestamp]);
  }

  public function createProjectUnitsAndContext():Void {
    final length = ctx.step.add("IFCSIUNIT", ["*", ".LENGTHUNIT.", "$", ".METRE."]);
    final area = ctx.step.add("IFCSIUNIT", ["*", ".AREAUNIT.", "$", ".SQUARE_METRE."]);
    final volume = ctx.step.add("IFCSIUNIT", ["*", ".VOLUMEUNIT.", "$", ".CUBIC_METRE."]);
    final angle = ctx.step.add("IFCSIUNIT", ["*", ".PLANEANGLEUNIT.", "$", ".RADIAN."]);
    ctx.projectUnits = ctx.step.add("IFCUNITASSIGNMENT",
      ["(#" + length + ",#" + area + ",#" + volume + ",#" + angle + ")"]);
    final world = geom.addAxisPlacement(IfcPlane.xy());
    ctx.representationContext = ctx.step.add("IFCGEOMETRICREPRESENTATIONCONTEXT",
      ["$", IfcStepWriter.string("Model"), "3", "1.E-5", "#" + world, "$"]);
  }

  public function createSpatialRoot():Void {
    final projectGuid = ctx.tagGuid(":project");
    final projectName = IfcStepWriter.string(ctx.building.label);
    ctx.projectEntity = ctx.step.add("IFCPROJECT", [
      IfcStepWriter.string(projectGuid),
      "#" + ctx.ownerHistory,
      projectName,
      "$",
      "$",
      projectName,
      "$",
      "(#" + ctx.representationContext + ")",
      "#" + ctx.projectUnits
    ]);
    ctx.registerProduct(":project", ctx.projectEntity, 0, projectGuid, BimSchema.Project);
    ctx.addPset(":project", ctx.projectEntity, ctx.sourceProps(":project"));

    final siteGuid = ctx.tagGuid(":site");
    final siteName = IfcStepWriter.string(ctx.building.label + " site");
    final sitePlacement = geom.addLocalPlacement(IfcPlane.xy());
    ctx.siteEntity = ctx.step.add("IFCSITE", [
      IfcStepWriter.string(siteGuid),
      "#" + ctx.ownerHistory,
      siteName,
      "$",
      "$",
      "#" + sitePlacement,
      "$",
      siteName,
      ".ELEMENT.",
      "$",
      "$",
      "$",
      "$",
      "$"
    ]);
    ctx.registerProduct(":site", ctx.siteEntity, sitePlacement, siteGuid, BimSchema.Site);
    ctx.addPset(":site", ctx.siteEntity, ctx.sourceProps(":site"));

    final buildingGuid = ctx.tagGuid(ctx.building.id);
    final buildingName = IfcStepWriter.string(ctx.building.label);
    final buildingPlacement = geom.addLocalPlacement(IfcPlane.xy());
    ctx.buildingEntity = ctx.step.add("IFCBUILDING", [
      IfcStepWriter.string(buildingGuid),
      "#" + ctx.ownerHistory,
      buildingName,
      "$",
      "$",
      "#" + buildingPlacement,
      "$",
      buildingName,
      ".ELEMENT.",
      "$",
      "$",
      "$"
    ]);
    ctx.registerProduct(ctx.building.id, ctx.buildingEntity, buildingPlacement, buildingGuid, BimSchema.Building);
    ctx.addPset(ctx.building.id, ctx.buildingEntity, ctx.sourceProps(ctx.building.id));
  }

  public function createStoreysAndProducts():Void {
    for (level in ctx.building.storeys) {
      final storeyGuid = ctx.tagGuid(level.id);
      final storeyPlacement = geom.addLocalPlacement(IfcPlane(IfcPoint3(0.0, 0.0, level.elevation),
        IfcPoint3.unitX(), IfcPoint3.unitZ()));
      final storeyEntity = ctx.step.add("IFCBUILDINGSTOREY", [
        IfcStepWriter.string(storeyGuid),
        "#" + ctx.ownerHistory,
        IfcStepWriter.string(level.label),
        "$",
        "$",
        "#" + storeyPlacement,
        "$",
        IfcStepWriter.string(level.label),
        ".ELEMENT.",
        IfcStepWriter.real(IfcStepWriter.toMeters(level.elevation))
      ]);
      ctx.registerProduct(level.id, storeyEntity, storeyPlacement, storeyGuid, BimSchema.Storey);
      ctx.addPset(level.id, storeyEntity, ctx.sourceProps(level.id));
      ctx.storeyEntityIds.push(storeyEntity);
      ctx.storeyContained.set(level.id, []);
      ctx.storeySpaces.set(level.id, []);

      for (space in level.spaces) {
        final spaceGuid = ctx.tagGuid(space.id);
        final spacePlacement = geom.addLocalPlacement(IfcPlane.xy());
        final spaceEntity = ctx.step.add("IFCSPACE", [
          IfcStepWriter.string(spaceGuid),
          "#" + ctx.ownerHistory,
          IfcStepWriter.string(space.label),
          "$",
          "$",
          "#" + spacePlacement,
          "$",
          IfcStepWriter.string(space.label),
          ".ELEMENT.",
          ".SPACE.",
          "$"
        ]);
        ctx.registerProduct(space.id, spaceEntity, spacePlacement, spaceGuid, BimSchema.Space);
        ctx.addPset(space.id, spaceEntity, ctx.sourceProps(space.id));
        ctx.addStoreySpace(level.id, spaceEntity);
      }

      for (stair in ctx.building.stairs) {
        if (stair.spec.base == level.id) {
          for (group in stair.groups) createStairGroup(level, stair, group);
        }
      }

      for (roof in ctx.building.roofs) {
        if (roof.spec.level == level.id) {
          createRoof(level, roof);
          for (trim in roof.trim) createRoofTrim(level, roof, trim);
        }
      }

      for (beam in ctx.building.beams) {
        if (beam.spec.level == level.id) createBeam(level, beam);
      }

      for (col in ctx.building.columns) {
        if (col.base == level.id) createColumn(level, col);
      }

      for (pad in ctx.building.pads) {
        if (pad.column.base == level.id) {
          createConcreteElement(level, pad.id, "Pad footing", pad.bottom, pad.parts, null, true);
        }
      }

      final raft = ctx.building.raft;
      if (raft != null && raft.spec.level == level.id) {
        createConcreteElement(level, raft.id, "Raft foundation", raft.bottom, raft.parts, null, false);
      }

      final strip = ctx.building.foundation;
      if (strip != null && strip.spec.level == level.id) {
        createConcreteElement(level, strip.id, "Strip foundation", strip.bottom, strip.boxes, strip, false);
      }

      for (part in ctx.building.polygonParts(level)) {
        createPolygonPart(level, part);
      }

      for (panel in level.slabs) {
        createSlab(level, panel);
      }

      for (wall in level.walls) {
        createWall(level, wall);
      }
    }
  }

  function createWall(level:Storey, w:Wall):Void {
    final guid = ctx.tagGuid(w.id);
    final plane = IfcPlane(IfcPoint3(w.vertical ? w.right() : w.left(), w.bottom(), level.elevation),
      w.vertical ? IfcPoint3.unitY() : IfcPoint3.unitX(),
      IfcPoint3.unitZ());
    final placement = geom.addLocalPlacement(plane);
    final decomposed = ctx.hasParts(w.id);
    final representation = if (decomposed) "$"
      else {
        final meshRep = geom.solidOverrideRepresentation(w.id);
        meshRep ?? ("#" + geom.addBoxRepresentation(w.span(), w.assembly.thickness, level.clearHeight, true));
      };
    final entity = ctx.step.add("IFCWALL", [
      IfcStepWriter.string(guid),
      "#" + ctx.ownerHistory,
      IfcStepWriter.string(w.assembly.label + " " + w.id),
      "$",
      "$",
      "#" + placement,
      representation,
      "$",
      ".STANDARD."
    ]);
    ctx.registerProduct(w.id, entity, placement, guid, BimSchema.Wall);
    ctx.addStoreyProduct(level.id, entity);
    final props = ctx.sourceProps(w.id);
    IfcExportContext.appendAssemblyProps(props, w.assembly);
    ctx.addPset(w.id, entity, props);
    if (!decomposed) ctx.recordAssemblyMaterial(w.assembly, entity);
  }

  function createSlab(level:Storey, panel:bimkit.core.Slab):Void {
    final guid = ctx.tagGuid(panel.id);
    final plane = IfcPlane(IfcPoint3(panel.part.x, panel.part.y, level.elevation - panel.thickness),
      IfcPoint3.unitX(),
      IfcPoint3.unitZ());
    final placement = geom.addLocalPlacement(plane);
    final decomposed = ctx.hasParts(panel.id);
    final representation = if (decomposed) "$"
      else {
        final meshRep = geom.solidOverrideRepresentation(panel.id);
        meshRep ?? ("#" + geom.addBoxRepresentation(panel.part.width, panel.part.depth, panel.thickness, true));
      };
    final entity = ctx.step.add("IFCSLAB", [
      IfcStepWriter.string(guid),
      "#" + ctx.ownerHistory,
      IfcStepWriter.string(panel.space.label + " slab"),
      "$",
      "$",
      "#" + placement,
      representation,
      "$",
      ".FLOOR."
    ]);
    ctx.registerProduct(panel.id, entity, placement, guid, BimSchema.Slab);
    ctx.addStoreyProduct(level.id, entity);
    final props = ctx.sourceProps(panel.id);
    if (panel.assembly != null) {
      IfcExportContext.appendAssemblyProps(props, panel.assembly);
      if (!decomposed) ctx.recordAssemblyMaterial(panel.assembly, entity);
    }
    ctx.addPset(panel.id, entity, props);
  }

  function createPolygonPart(level:Storey, part:PolygonPart):Void {
    final guid = ctx.tagGuid(part.id);
    final decomposed = ctx.hasParts(part.id);
    if (part.floor) {
      final plane = IfcPlane(IfcPoint3(0.0, 0.0, part.bottom), IfcPoint3.unitX(), IfcPoint3.unitZ());
      final placement = geom.addLocalPlacement(plane);
      final representation = if (decomposed) "$"
        else {
          final meshRep = geom.solidOverrideRepresentation(part.id);
          if (meshRep != null) meshRep
          else if (part.sloping()) {
            final basePts = [for (p in part.path) IfcPoint3(p.x, p.y, part.rise(p.x, p.y))];
            final prism = IfcPrismMesh.verticalPrism(basePts, part.height);
            prism == null ? "$" : "#" + geom.addTessellatedRepresentation(prism.vertices, prism.triangles);
          } else {
            final outline = IfcExportGeometry.ccwOutline(part.path);
            outline.length < 3 ? "$" : "#" + geom.addProfileRepresentation(outline, part.height);
          }
        };
      final entity = ctx.step.add("IFCSLAB", [
        IfcStepWriter.string(guid),
        "#" + ctx.ownerHistory,
        IfcStepWriter.string(part.label),
        "$",
        "$",
        "#" + placement,
        representation,
        "$",
        ".FLOOR."
      ]);
      ctx.registerProduct(part.id, entity, placement, guid, BimSchema.Slab);
      ctx.addStoreyProduct(level.id, entity);
      final props = ctx.sourceProps(part.id);
      if (part.assembly != null) {
        IfcExportContext.appendAssemblyProps(props, part.assembly);
        if (!decomposed) ctx.recordAssemblyMaterial(part.assembly, entity);
      }
      ctx.addPset(part.id, entity, props);
    } else {
      final origin = part.point(0, -part.depth / 2);
      final plane = IfcPlane(IfcPoint3(origin.x, origin.y, part.bottom),
        IfcPoint3(part.ux(), part.uy(), 0.0),
        IfcPoint3.unitZ());
      final placement = geom.addLocalPlacement(plane);
      final representation = if (decomposed) "$"
        else {
          final meshRep = geom.solidOverrideRepresentation(part.id);
          if (meshRep != null) meshRep
          else {
            final local = [for (p in part.path) IfcPoint3(part.along(p.x, p.y),
              part.across(p.x, p.y) + part.depth / 2, 0.0)];
            if (PolygonRoom.area(part.path) < 0) local.reverse();
            local.length < 3 ? "$" : "#" + geom.addProfileRepresentation(local, part.height);
          }
        };
      final entity = ctx.step.add("IFCWALL", [
        IfcStepWriter.string(guid),
        "#" + ctx.ownerHistory,
        IfcStepWriter.string(part.label),
        "$",
        "$",
        "#" + placement,
        representation,
        "$",
        ".STANDARD."
      ]);
      ctx.registerProduct(part.id, entity, placement, guid, BimSchema.Wall);
      ctx.addStoreyProduct(level.id, entity);
      ctx.addPset(part.id, entity, ctx.sourceProps(part.id));
    }
  }

  function createRoof(level:Storey, r:Roof):Void {
    final id = r.spec.id;
    final guid = ctx.tagGuid(id);
    final originY = roofOriginY(r);
    final plane = IfcPlane(IfcPoint3(r.west, originY, r.low), IfcPoint3.unitX(), IfcPoint3.unitZ());
    final placement = geom.addLocalPlacement(plane);
    final decomposed = ctx.hasParts(id);
    final representation = if (decomposed) "$"
      else {
        final meshRep = geom.solidOverrideRepresentation(id);
        if (meshRep != null) meshRep
        else {
          final items:Array<Int> = [];
          for (face in r.surface.faces) {
            final basePts = [for (idx in face) {
              final v = r.surface.vertices[idx];
              IfcPoint3(v.x - r.west, v.y - originY, v.z - r.low);
            }];
            final prism = IfcPrismMesh.verticalPrism(basePts, r.spec.thickness);
            if (prism != null) items.push(geom.addTriangulatedFaceSet(prism.vertices, prism.triangles));
          }
          items.length == 0 ? "$" : "#" + geom.addTessellation(items);
        }
      };
    final entity = ctx.step.add("IFCROOF", [
      IfcStepWriter.string(guid),
      "#" + ctx.ownerHistory,
      IfcStepWriter.string(r.spec.label),
      "$",
      "$",
      "#" + placement,
      representation,
      "$",
      ".NOTDEFINED."
    ]);
    ctx.registerProduct(id, entity, placement, guid, BimSchema.Roof);
    ctx.addStoreyProduct(level.id, entity);
    final props = ctx.sourceProps(id);
    if (r.spec.assembly != null) {
      IfcExportContext.appendAssemblyProps(props, r.spec.assembly);
      if (!decomposed) ctx.recordAssemblyMaterial(r.spec.assembly, entity);
    }
    ctx.addPset(id, entity, props);
  }

  function createRoofTrim(level:Storey, r:Roof, part:RoofTrim):Void {
    final guid = ctx.tagGuid(part.id);
    final plane = IfcPlane(IfcPoint3(r.west, r.south, r.low), IfcPoint3.unitX(), IfcPoint3.unitZ());
    final placement = geom.addLocalPlacement(plane);
    final decomposed = ctx.hasParts(part.id);
    final representation = if (decomposed) "$"
      else {
        final meshRep = geom.solidOverrideRepresentation(part.id);
        if (meshRep != null) meshRep
        else {
          final items:Array<Int> = [];
          for (face in part.panels.faces) {
            final basePts = [for (p in face) IfcPoint3(p.x - r.west, p.y - r.south, p.z - r.low)];
            final prism = IfcPrismMesh.verticalPrism(basePts, part.height);
            if (prism != null) items.push(geom.addTriangulatedFaceSet(prism.vertices, prism.triangles));
          }
          items.length == 0 ? "$" : "#" + geom.addTessellation(items);
        }
      };
    final entity = ctx.step.add("IFCROOF", [
      IfcStepWriter.string(guid),
      "#" + ctx.ownerHistory,
      IfcStepWriter.string(r.spec.label + " / " + part.label),
      "$",
      "$",
      "#" + placement,
      representation,
      "$",
      ".NOTDEFINED."
    ]);
    ctx.registerProduct(part.id, entity, placement, guid, BimSchema.Roof);
    ctx.addStoreyProduct(level.id, entity);
    ctx.addPset(part.id, entity, ctx.sourceProps(part.id));
  }

  function createStairGroup(level:Storey, s:Stair, group:String):Void {
    final id = s.spec.id + group;
    final guid = ctx.tagGuid(id);
    final plane = IfcPlane(IfcPoint3(s.spec.x, s.spec.y, s.bottom), IfcPoint3.unitX(), IfcPoint3.unitZ());
    final placement = geom.addLocalPlacement(plane);
    final decomposed = ctx.hasParts(id);
    final representation = if (decomposed) "$"
      else {
        final meshRep = geom.solidOverrideRepresentation(id);
        if (meshRep != null) meshRep
        else {
          final solids:Array<Int> = [];
          for (p in s.pieces) {
            if (s.group(p) != group) continue;
            final depth = p.high - p.low;
            if (p.path.length < 3 || depth <= 0) continue;
            final flat = p.horizontal;
            final outline = [for (v in p.path) flat
              ? IfcPoint3(v.u - s.spec.x, v.z - s.spec.y, 0.0)
              : IfcPoint3(v.u - (p.vertical ? s.spec.y : s.spec.x), v.z, 0.0)];
            final piecePlane = if (flat) IfcPlane(IfcPoint3(0.0, 0.0, p.low), IfcPoint3.unitX(),
              IfcPoint3.unitZ()) else if (p.vertical) IfcPlane(IfcPoint3(p.low - s.spec.x, 0.0, 0.0), IfcPoint3.unitY(),
              IfcPoint3.unitX()) else IfcPlane(IfcPoint3(0.0, p.high - s.spec.y, 0.0), IfcPoint3.unitX(),
              IfcPoint3(0.0, -1.0, 0.0));
            solids.push(geom.addProfileSolid(outline, depth, piecePlane));
          }
          solids.length == 0 ? "$" : "#" + geom.addSweptItems(solids);
        }
      };
    final entity = ctx.step.add("IFCSTAIR", [
      IfcStepWriter.string(guid),
      "#" + ctx.ownerHistory,
      IfcStepWriter.string(s.spec.label),
      "$",
      "$",
      "#" + placement,
      representation,
      "$",
      ".NOTDEFINED."
    ]);
    ctx.registerProduct(id, entity, placement, guid, BimSchema.Stair);
    ctx.addStoreyProduct(level.id, entity);
    ctx.addPset(id, entity, ctx.sourceProps(id));
  }

  function createBeam(level:Storey, b:bimkit.core.Beam):Void {
    final id = b.spec.id;
    final guid = ctx.tagGuid(id);
    final plane = IfcPlane(IfcPoint3(b.left, b.south, b.bottom), IfcPoint3.unitX(), IfcPoint3.unitZ());
    final placement = geom.addLocalPlacement(plane);
    final decomposed = ctx.hasParts(id);
    final representation = if (decomposed) "$"
      else {
        final meshRep = geom.solidOverrideRepresentation(id);
        meshRep ?? ("#" + geom.addBoxRepresentation(b.sizeX(), b.sizeY(), b.spec.depth, true));
      };
    final entity = ctx.step.add("IFCBEAM", [
      IfcStepWriter.string(guid),
      "#" + ctx.ownerHistory,
      IfcStepWriter.string(b.spec.label),
      "$",
      "$",
      "#" + placement,
      representation,
      "$",
      ".NOTDEFINED."
    ]);
    ctx.registerProduct(id, entity, placement, guid, BimSchema.Beam);
    ctx.addStoreyProduct(level.id, entity);
    ctx.addPset(id, entity, ctx.sourceProps(id));
  }

  function createColumn(level:Storey, c:bimkit.core.Column):Void {
    final guid = ctx.tagGuid(c.id);
    final plane = IfcPlane(IfcPoint3(c.left(), c.south(), c.bottom), IfcPoint3.unitX(), IfcPoint3.unitZ());
    final placement = geom.addLocalPlacement(plane);
    final decomposed = ctx.hasParts(c.id);
    final representation = if (decomposed) "$"
      else {
        final meshRep = geom.solidOverrideRepresentation(c.id);
        meshRep ?? ("#" + geom.addBoxRepresentation(c.width, c.depth, c.height, true));
      };
    final entity = ctx.step.add("IFCCOLUMN", [
      IfcStepWriter.string(guid),
      "#" + ctx.ownerHistory,
      IfcStepWriter.string(c.label),
      "$",
      "$",
      "#" + placement,
      representation,
      "$",
      ".NOTDEFINED."
    ]);
    ctx.registerProduct(c.id, entity, placement, guid, BimSchema.Column);
    ctx.addStoreyProduct(level.id, entity);
    ctx.addPset(c.id, entity, ctx.sourceProps(c.id));
  }

  function createConcreteElement(level:Storey, id:String, label:String, bottom:Float,
      boxes:Array<ConcreteBox>, strip:Null<StripFoundation>, isPad:Bool):Void {
    final guid = ctx.tagGuid(id);
    final plane = IfcPlane(IfcPoint3(0.0, 0.0, bottom), IfcPoint3.unitX(), IfcPoint3.unitZ());
    final placement = geom.addLocalPlacement(plane);
    final parts = ctx.wallParts.get(id);
    final decomposed = parts != null && parts.length > 0;
    final footing = isPad || (parts != null && parts.exists(p -> p.role == "pad-footing"));
    final representation = if (decomposed) "$"
      else {
        final meshRep = geom.solidOverrideRepresentation(id);
        if (meshRep != null) meshRep
        else {
          final solids:Array<Int> = [];
          if (strip != null) {
            for (pour in strip.pours) {
              final outline = IfcExportGeometry.ccwOutline(pour.path);
              final height = strip.top - pour.base;
              if (outline.length >= 3 && height > 0) {
                solids.push(geom.addProfileSolid(outline, height,
                  IfcPlane(IfcPoint3(0.0, 0.0, pour.base - bottom), IfcPoint3.unitX(), IfcPoint3.unitZ())));
              }
            }
          }
          for (box in boxes) {
            final height = box.top - box.bottom;
            if (height <= 0) continue;
            final boxPath = box.path;
            if (boxPath != null) {
              final outline = IfcExportGeometry.ccwOutline(boxPath);
              if (outline.length >= 3) {
                solids.push(geom.addProfileSolid(outline, height,
                  IfcPlane(IfcPoint3(0.0, 0.0, box.bottom - bottom), IfcPoint3.unitX(), IfcPoint3.unitZ())));
              }
            } else {
              final sx = box.east - box.west;
              final sy = box.north - box.south;
              if (sx > 0 && sy > 0) {
                solids.push(geom.addBoxSolid(sx, sy, height, true, IfcPlane(IfcPoint3(box.west, box.south,
                  box.bottom - bottom), IfcPoint3.unitX(), IfcPoint3.unitZ())));
              }
            }
          }
          solids.length == 0 ? "$" : "#" + geom.addSweptItems(solids);
        }
      };
    final entity = ctx.step.add(footing ? "IFCFOOTING" : "IFCSLAB", [
      IfcStepWriter.string(guid),
      "#" + ctx.ownerHistory,
      IfcStepWriter.string(label),
      "$",
      "$",
      "#" + placement,
      representation,
      "$",
      footing ? ".PAD_FOOTING." : ".FLOOR."
    ]);
    ctx.registerProduct(id, entity, placement, guid, BimSchema.Slab);
    ctx.addStoreyProduct(level.id, entity);
    ctx.addPset(id, entity, ctx.sourceProps(id));
  }

  static function roofOriginY(r:Roof):Float
    return r.panels != null || r.spec.form == "hip" || r.alongX() ? r.south : r.north;
}
