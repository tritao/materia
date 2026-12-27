package bimkit;

import bimkit.IfcGeometry.IfcPlane;
import bimkit.IfcGeometry.IfcPoint3;
import bimkit.IfcGeometry.IfcPrismMesh;
import bimkit.IfcWallPart.IfcPartGeometry;
import bimkit.core.Assembly;
import bimkit.core.Building;
import bimkit.core.Opening;
import bimkit.core.PadFooting.ConcreteBox;
import bimkit.core.PolygonRoom;
import bimkit.core.PolygonRoom.Corner;
import bimkit.core.PolygonRoom.PolygonPart;
import bimkit.core.Roof;
import bimkit.core.RoofTrim;
import bimkit.core.Stair;
import bimkit.core.Storey;
import bimkit.core.StripFoundation;
import bimkit.core.Wall;
import std.text.StringBuilder;

/** Typed property value for IFC4 `IfcPropertySingleValue`. */
enum IfcPropertyValue {
  Text(value:String);
  Label(value:String);
  Boolean(value:Bool);
  Integer(value:Int);
  Real(value:Float);
  LengthMm(value:Float);
  AngleRad(value:Float);
  AreaMm2(value:Float);
  VolumeMm3(value:Float);
}

/** Named IFC property attached to an entity or type property set. */
struct IfcProperty {
  public final name:String;
  public final value:IfcPropertyValue;
}

/** Extra hosted opening injected outside `bimkit.core.Building` (e.g. ad-hoc CAD blueprint instances). */
struct IfcExtraOpening {
  public final id:String;
  public final wallId:String;
  public final label:String;
  public final isDoor:Bool;
  public final along:Float;
  public final sill:Float;
  public final width:Float;
  public final height:Float;
  public final depth:Float;
  public final typeKey:String;
  public final typeName:String;
  public final installationGap:Float = 0.0;
  public final cutBelow:Float = 0.0;
  public final properties:Array<IfcProperty> = [];
  public final typeProperties:Array<IfcProperty> = [];
}

/** Optional overrides supplied by native geometry providers (OCCT B-rep solids & framing). */
struct IfcExportOptions {
  /** Export timestamp in `YYYY-MM-DDTHH:MM:SS` UTC format (defaults to `1970-01-01T00:00:00`). */
  public final timestamp:Null<String> = null;
  /** Decomposed parts (framing, sheathing, anchors, fasteners, courses) keyed by host source ID. */
  public final wallParts:Null<Map<String, Array<IfcWallPart>>> = null;
  /** Decomposed suspended ceilings keyed by ceiling key (matching an entry in `wallParts`). */
  public final ceilings:Null<Map<String, IfcCeiling>> = null;
  /** Exact tessellated solids keyed by element source ID (e.g. OCCT roofs, stairs, beams, columns). */
  public final solidMeshes:Null<Map<String, Array<IfcPartGeometry>>> = null;
  /** Exact tessellated joinery solids for hosted openings, keyed by opening source ID. */
  public final joineryMeshes:Null<Map<String, Array<IfcPartGeometry>>> = null;
  /** Extra hosted openings not stored on `Building` (e.g. ad-hoc blueprint instances). */
  public final extraOpenings:Null<Array<IfcExtraOpening>> = null;
  /** Optional extra per-element properties keyed by source ID. */
  public final elementProperties:Null<Map<String, Array<IfcProperty>>> = null;
}

/** Pure-data, Wasm-safe IFC4 STEP exporter for `bimkit.core.Building`. */
class IfcExporter {
  /** Stable IFC compressed GUID for a caller-owned, globally namespaced object key. */
  public static function guidFor(key:String):String return Ifc4BuildingDocument.ifcGuid(key);

  /** Export a `bimkit.core.Building` directly to IFC4 STEP text (pure-data, Wasm-safe). */
  public static function exportBuilding(building:Building, ?options:IfcExportOptions):Result<String, String> {
    try {
      return Ok(encodeBuilding(building, options));
    } catch (error:BimError) {
      return Err(error.message);
    }
  }

  /** Export a `bimkit.core.Building` to IFC4 STEP text, throwing `BimError` on invalid input. */
  public static function encodeBuilding(building:Building, ?options:IfcExportOptions):String {
    final opts = options ?? new IfcExportOptions();
    return new Ifc4BuildingDocument(building, opts).encode();
  }

  /** Write a `bimkit.core.Building`'s IFC4 STEP text atomically to `path`. */
  public static function saveBuilding(building:Building, path:String,
      ?options:IfcExportOptions):Result<Void, String> {
    if (path.trim() == "") return Err("IFC export path must not be empty");
    final text = try exportBuilding(building, options);
    return switch std.fs.Files.writeAtomicText(path, text) {
      case Ok(_): Ok();
      case Err(error): Err('Could not write IFC file $path: ${error.describe()}');
    };
  }
}

private struct HostedOpeningRecord {
  public final id:String;
  public final storeyId:String;
  public final wallId:String;
  public final label:String;
  public final isDoor:Bool;
  public final along:Float;
  public final sill:Float;
  public final width:Float;
  public final height:Float;
  public final depth:Float;
  public final wallDepth:Float;
  public final installationGap:Float;
  public final cutBelow:Float;
  public final typeKey:String;
  public final typeName:String;
  public final properties:Array<IfcProperty>;
  public final typeProperties:Array<IfcProperty>;
}

private class Ifc4BuildingDocument {
  static inline final LengthScale:Float = 0.001;
  static inline final AreaScale:Float = 0.000001;
  static inline final VolumeScale:Float = 0.000000001;
  static inline final OpeningOverlap:Float = 1.0;
  static inline final Alphabet:String = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_$";

  final building:Building;
  final options:IfcExportOptions;
  final wallParts:Map<String, Array<IfcWallPart>>;
  final ceilings:Map<String, IfcCeiling>;
  final solidMeshes:Map<String, Array<IfcPartGeometry>>;
  final joineryMeshes:Map<String, Array<IfcPartGeometry>>;
  final elementProperties:Map<String, Array<IfcProperty>>;
  final step:IfcStepWriter;

  final productIds:Map<String, Int> = [];
  final productPlacements:Map<String, Int> = [];
  final rootIds:Map<String, String> = [];
  final hostKinds:Map<String, String> = [];
  final typeIds:Map<String, Int> = [];
  final instancesByType:Map<String, Array<Int>> = [];
  final materialIds:Map<String, Int> = [];
  final layerSetIds:Map<String, Int> = [];
  final layerSetProducts:Map<String, Array<Int>> = [];
  final psetOwners:Array<{key:String, entityId:Int, properties:Array<IfcProperty>}> = [];
  final usedGuids:Map<String, Bool> = [];
  final hostedOpenings:Array<HostedOpeningRecord> = [];
  final wallStorey:Map<String, String> = [];
  final wallDepthById:Map<String, Float> = [];
  final storeyContained:Map<String, Array<Int>> = [];
  final storeySpaces:Map<String, Array<Int>> = [];
  final storeyEntityIds:Array<Int> = [];

  var ownerHistory:Int = 0;
  var representationContext:Int = 0;
  var projectUnits:Int = 0;
  var projectEntity:Int = 0;
  var siteEntity:Int = 0;
  var buildingEntity:Int = 0;

  public function new(building:Building, options:IfcExportOptions) {
    this.building = building;
    this.options = options;
    this.wallParts = options.wallParts ?? [];
    this.ceilings = options.ceilings ?? [];
    this.solidMeshes = options.solidMeshes ?? [];
    this.joineryMeshes = options.joineryMeshes ?? [];
    this.elementProperties = options.elementProperties ?? [];
    this.step = new IfcStepWriter();
  }

  public function encode():String {
    final fileDate = options.timestamp ?? "1970-01-01T00:00:00";
    final ownerHistoryTimestamp = timestampToUnix(fileDate);

    createOwnerHistory(ownerHistoryTimestamp);
    createProjectUnitsAndContext();
    createSpatialRoot();
    collectOpenings();
    createOpeningTypes();
    createStoreysAndProducts();
    createHostedOpenings();
    createWallParts();
    createAssemblyMaterials();
    createSpatialRelationships();
    createTypeRelationships();
    createPropertySets();
    return step.render(fileDate);
  }

  function createOwnerHistory(creationTimestamp:String):Void {
    final organization = step.add("IFCORGANIZATION",
      ["$", IfcStepWriter.string("CadKit"), IfcStepWriter.string("CadKit BIM export"), "$", "$"]);
    final person = step.add("IFCPERSON", ["$", "$", IfcStepWriter.string("CadKit"), "$", "$", "$", "$", "$"]);
    final user = step.add("IFCPERSONANDORGANIZATION", ["#" + person, "#" + organization, "$"]);
    final application = step.add("IFCAPPLICATION",
      ["#" + organization, IfcStepWriter.string("1"), IfcStepWriter.string("CadKit"), IfcStepWriter.string("CadKit")]);
    ownerHistory = step.add("IFCOWNERHISTORY",
      ["#" + user, "#" + application, "$", ".ADDED.", "$", "$", "$", creationTimestamp]);
  }

  function createProjectUnitsAndContext():Void {
    final length = step.add("IFCSIUNIT", ["*", ".LENGTHUNIT.", "$", ".METRE."]);
    final area = step.add("IFCSIUNIT", ["*", ".AREAUNIT.", "$", ".SQUARE_METRE."]);
    final volume = step.add("IFCSIUNIT", ["*", ".VOLUMEUNIT.", "$", ".CUBIC_METRE."]);
    final angle = step.add("IFCSIUNIT", ["*", ".PLANEANGLEUNIT.", "$", ".RADIAN."]);
    projectUnits = step.add("IFCUNITASSIGNMENT", ["(#" + length + ",#" + area + ",#" + volume + ",#" + angle + ")"]);
    final world = addAxisPlacement(IfcPlane.xy());
    representationContext = step.add("IFCGEOMETRICREPRESENTATIONCONTEXT",
      ["$", IfcStepWriter.string("Model"), "3", "1.E-5", "#" + world, "$"]);
  }

  function createSpatialRoot():Void {
    final projectGuid = tagGuid(":project");
    final projectName = IfcStepWriter.string(building.label);
    projectEntity = step.add("IFCPROJECT", [
      IfcStepWriter.string(projectGuid),
      "#" + ownerHistory,
      projectName,
      "$",
      "$",
      projectName,
      "$",
      "(#" + representationContext + ")",
      "#" + projectUnits
    ]);
    registerProduct(":project", projectEntity, 0, projectGuid, BimSchema.Project);
    addPset(":project", projectEntity, sourceProps(":project"));

    final siteGuid = tagGuid(":site");
    final siteName = IfcStepWriter.string(building.label + " site");
    final sitePlacement = addLocalPlacement(IfcPlane.xy());
    siteEntity = step.add("IFCSITE", [
      IfcStepWriter.string(siteGuid),
      "#" + ownerHistory,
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
    registerProduct(":site", siteEntity, sitePlacement, siteGuid, BimSchema.Site);
    addPset(":site", siteEntity, sourceProps(":site"));

    final buildingGuid = tagGuid(building.id);
    final buildingName = IfcStepWriter.string(building.label);
    final buildingPlacement = addLocalPlacement(IfcPlane.xy());
    buildingEntity = step.add("IFCBUILDING", [
      IfcStepWriter.string(buildingGuid),
      "#" + ownerHistory,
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
    registerProduct(building.id, buildingEntity, buildingPlacement, buildingGuid, BimSchema.Building);
    addPset(building.id, buildingEntity, sourceProps(building.id));
  }

  function collectOpenings():Void {
    final seen = new Map<String, Bool>();
    function pushCoreOpening(storeyId:String, wallId:String, wallDepth:Float, along:Float, o:Opening):Void {
      seen.set(o.id, true);
      final isDoor = o.kind == "door";
      final key = '${o.kind}:$wallDepth:${o.width}:${o.height}:${o.frame()}:${o.layoutKey(wallDepth)}';
      final props = sourceProps(o.id);
      if (o.installationGap > 0) {
        props.push(new IfcProperty("ifc.ArchKit.InstallationGap", LengthMm(o.installationGap)));
        props.push(new IfcProperty("ifc.ArchKit.CutBelow", LengthMm(o.cutBelow())));
      }
      hostedOpenings.push(new HostedOpeningRecord(o.id, storeyId, wallId, o.label, isDoor, along, o.sill, o.width,
        o.height, wallDepth, wallDepth,
        o.installationGap, o.cutBelow(), key, key, props, []));
    }
    for (level in building.storeys) {
      for (w in level.walls) {
        wallStorey.set(w.id, level.id);
        wallDepthById.set(w.id, w.assembly.thickness);
        for (o in w.openings) {
          pushCoreOpening(level.id, w.id, w.assembly.thickness, o.along - w.startTrim, o);
        }
      }
      for (part in building.polygonParts(level)) {
        if (!part.floor) {
          wallStorey.set(part.id, level.id);
          wallDepthById.set(part.id, part.depth);
          for (o in part.openings) {
            pushCoreOpening(level.id, part.id, part.depth, o.along, o);
          }
        }
      }
    }
    final extras = options.extraOpenings;
    if (extras != null) {
      for (extra in extras) {
        if (seen.exists(extra.id)) continue;
        final storeyId = wallStorey.get(extra.wallId);
        if (storeyId == null) throw new BimError("IFC extra opening references unknown host wall: " + extra.wallId);
        final wallDepth = wallDepthById.get(extra.wallId) ?? extra.depth;
        final props = sourceProps(extra.id);
        for (p in extra.properties) props.push(p);
        hostedOpenings.push(new HostedOpeningRecord(extra.id, storeyId, extra.wallId, extra.label, extra.isDoor,
          extra.along, extra.sill,
          extra.width, extra.height, extra.depth, wallDepth, extra.installationGap, extra.cutBelow,
          extra.typeKey, extra.typeName, props, extra.typeProperties));
      }
    }
  }

  function createOpeningTypes():Void {
    final seenTypes = new Map<String, HostedOpeningRecord>();
    final typeKeys:Array<String> = [];
    for (opening in hostedOpenings) {
      if (!seenTypes.exists(opening.typeKey)) {
        seenTypes.set(opening.typeKey, opening);
        typeKeys.push(opening.typeKey);
      }
    }
    std.Comparison.sort(typeKeys);
    for (key in typeKeys) {
      final sample = seenTypes.get(key);
      if (sample == null) continue;
      final guid = derivedGlobalId("type:" + key);
      final psets = createPropertySetEntities("type:" + key, sample.typeProperties, false);
      final common = [
        IfcStepWriter.string(guid),
        "#" + ownerHistory,
        IfcStepWriter.string(sample.typeName),
        "$",
        "$",
        psets.length == 0 ? "$" : idSet(psets),
        "$",
        "$",
        "$"
      ];
      final entity = sample.isDoor
        ? step.add("IFCDOORTYPE", common.concat([".DOOR.", ".NOTDEFINED.", ".T.", "$"]))
        : step.add("IFCWINDOWTYPE", common.concat([".WINDOW.", ".NOTDEFINED.", ".T.", "$"]));
      typeIds.set(key, entity);
    }
  }

  function createStoreysAndProducts():Void {
    for (level in building.storeys) {
      final storeyGuid = tagGuid(level.id);
      final storeyPlacement = addLocalPlacement(new IfcPlane(new IfcPoint3(0.0, 0.0, level.elevation),
        IfcPoint3.unitX(), IfcPoint3.unitZ()));
      final storeyEntity = step.add("IFCBUILDINGSTOREY", [
        IfcStepWriter.string(storeyGuid),
        "#" + ownerHistory,
        IfcStepWriter.string(level.label),
        "$",
        "$",
        "#" + storeyPlacement,
        "$",
        IfcStepWriter.string(level.label),
        ".ELEMENT.",
        real(toMeters(level.elevation))
      ]);
      registerProduct(level.id, storeyEntity, storeyPlacement, storeyGuid, BimSchema.Storey);
      addPset(level.id, storeyEntity, sourceProps(level.id));
      storeyEntityIds.push(storeyEntity);
      storeyContained.set(level.id, []);
      storeySpaces.set(level.id, []);

      for (space in level.spaces) {
        final spaceGuid = tagGuid(space.id);
        final spacePlacement = addLocalPlacement(IfcPlane.xy());
        final spaceEntity = step.add("IFCSPACE", [
          IfcStepWriter.string(spaceGuid),
          "#" + ownerHistory,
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
        registerProduct(space.id, spaceEntity, spacePlacement, spaceGuid, BimSchema.Space);
        addPset(space.id, spaceEntity, sourceProps(space.id));
        addStoreySpace(level.id, spaceEntity);
      }

      for (stair in building.stairs) {
        if (stair.spec.base == level.id) {
          for (group in stair.groups) createStairGroup(level, stair, group);
        }
      }

      for (roof in building.roofs) {
        if (roof.spec.level == level.id) {
          createRoof(level, roof);
          for (trim in roof.trim) createRoofTrim(level, roof, trim);
        }
      }

      for (beam in building.beams) {
        if (beam.spec.level == level.id) createBeam(level, beam);
      }

      for (col in building.columns) {
        if (col.base == level.id) createColumn(level, col);
      }

      for (pad in building.pads) {
        if (pad.column.base == level.id) {
          createConcreteElement(level, pad.id, "Pad footing", pad.bottom, pad.parts, null, true);
        }
      }

      final raft = building.raft;
      if (raft != null && raft.spec.level == level.id) {
        createConcreteElement(level, raft.id, "Raft foundation", raft.bottom, raft.parts, null, false);
      }

      final strip = building.foundation;
      if (strip != null && strip.spec.level == level.id) {
        createConcreteElement(level, strip.id, "Strip foundation", strip.bottom, strip.boxes, strip, false);
      }

      for (part in building.polygonParts(level)) {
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
    final guid = tagGuid(w.id);
    final plane = new IfcPlane(new IfcPoint3(w.vertical ? w.right() : w.left(), w.bottom(), level.elevation),
      w.vertical ? IfcPoint3.unitY() : IfcPoint3.unitX(),
      IfcPoint3.unitZ());
    final placement = addLocalPlacement(plane);
    final decomposed = hasParts(w.id);
    final representation = if (decomposed) "$"
      else {
        final meshRep = solidOverrideRepresentation(w.id);
        meshRep ?? ("#" + addBoxRepresentation(w.span(), w.assembly.thickness, level.clearHeight, true));
      };
    final entity = step.add("IFCWALL", [
      IfcStepWriter.string(guid),
      "#" + ownerHistory,
      IfcStepWriter.string(w.assembly.label + " " + w.id),
      "$",
      "$",
      "#" + placement,
      representation,
      "$",
      ".STANDARD."
    ]);
    registerProduct(w.id, entity, placement, guid, BimSchema.Wall);
    addStoreyProduct(level.id, entity);
    final props = sourceProps(w.id);
    appendAssemblyProps(props, w.assembly);
    addPset(w.id, entity, props);
    if (!decomposed) recordAssemblyMaterial(w.assembly, entity);
  }

  function createSlab(level:Storey, panel:bimkit.core.Slab):Void {
    final guid = tagGuid(panel.id);
    final plane = new IfcPlane(new IfcPoint3(panel.part.x, panel.part.y, level.elevation - panel.thickness),
      IfcPoint3.unitX(),
      IfcPoint3.unitZ());
    final placement = addLocalPlacement(plane);
    final decomposed = hasParts(panel.id);
    final representation = if (decomposed) "$"
      else {
        final meshRep = solidOverrideRepresentation(panel.id);
        meshRep ?? ("#" + addBoxRepresentation(panel.part.width, panel.part.depth, panel.thickness, true));
      };
    final entity = step.add("IFCSLAB", [
      IfcStepWriter.string(guid),
      "#" + ownerHistory,
      IfcStepWriter.string(panel.space.label + " slab"),
      "$",
      "$",
      "#" + placement,
      representation,
      "$",
      ".FLOOR."
    ]);
    registerProduct(panel.id, entity, placement, guid, BimSchema.Slab);
    addStoreyProduct(level.id, entity);
    final props = sourceProps(panel.id);
    if (panel.assembly != null) {
      appendAssemblyProps(props, panel.assembly);
      if (!decomposed) recordAssemblyMaterial(panel.assembly, entity);
    }
    addPset(panel.id, entity, props);
  }

  function createPolygonPart(level:Storey, part:PolygonPart):Void {
    final guid = tagGuid(part.id);
    final decomposed = hasParts(part.id);
    if (part.floor) {
      final plane = new IfcPlane(new IfcPoint3(0.0, 0.0, part.bottom), IfcPoint3.unitX(), IfcPoint3.unitZ());
      final placement = addLocalPlacement(plane);
      final representation = if (decomposed) "$"
        else {
          final meshRep = solidOverrideRepresentation(part.id);
          if (meshRep != null) meshRep
          else if (part.sloping()) {
            final basePts = [for (p in part.path) new IfcPoint3(p.x, p.y, part.rise(p.x, p.y))];
            final prism = IfcPrismMesh.verticalPrism(basePts, part.height);
            prism == null ? "$" : "#" + addTessellatedRepresentation(prism.vertices, prism.triangles);
          } else {
            final outline = ccwOutline(part.path);
            outline.length < 3 ? "$" : "#" + addProfileRepresentation(outline, part.height);
          }
        };
      final entity = step.add("IFCSLAB", [
        IfcStepWriter.string(guid),
        "#" + ownerHistory,
        IfcStepWriter.string(part.label),
        "$",
        "$",
        "#" + placement,
        representation,
        "$",
        ".FLOOR."
      ]);
      registerProduct(part.id, entity, placement, guid, BimSchema.Slab);
      addStoreyProduct(level.id, entity);
      final props = sourceProps(part.id);
      if (part.assembly != null) {
        appendAssemblyProps(props, part.assembly);
        if (!decomposed) recordAssemblyMaterial(part.assembly, entity);
      }
      addPset(part.id, entity, props);
    } else {
      final origin = part.point(0, -part.depth / 2);
      final plane = new IfcPlane(new IfcPoint3(origin.x, origin.y, part.bottom),
        new IfcPoint3(part.ux(), part.uy(), 0.0),
        IfcPoint3.unitZ());
      final placement = addLocalPlacement(plane);
      final representation = if (decomposed) "$"
        else {
          final meshRep = solidOverrideRepresentation(part.id);
          if (meshRep != null) meshRep
          else {
            final local = [for (p in part.path) new IfcPoint3(part.along(p.x, p.y),
              part.across(p.x, p.y) + part.depth / 2, 0.0)];
            if (PolygonRoom.area(part.path) < 0) local.reverse();
            local.length < 3 ? "$" : "#" + addProfileRepresentation(local, part.height);
          }
        };
      final entity = step.add("IFCWALL", [
        IfcStepWriter.string(guid),
        "#" + ownerHistory,
        IfcStepWriter.string(part.label),
        "$",
        "$",
        "#" + placement,
        representation,
        "$",
        ".STANDARD."
      ]);
      registerProduct(part.id, entity, placement, guid, BimSchema.Wall);
      addStoreyProduct(level.id, entity);
      addPset(part.id, entity, sourceProps(part.id));
    }
  }

  function createRoof(level:Storey, r:Roof):Void {
    final id = r.spec.id;
    final guid = tagGuid(id);
    final originY = roofOriginY(r);
    final plane = new IfcPlane(new IfcPoint3(r.west, originY, r.low), IfcPoint3.unitX(), IfcPoint3.unitZ());
    final placement = addLocalPlacement(plane);
    final decomposed = hasParts(id);
    final representation = if (decomposed) "$"
      else {
        final meshRep = solidOverrideRepresentation(id);
        if (meshRep != null) meshRep
        else {
          final items:Array<Int> = [];
          for (face in r.surface.faces) {
            final basePts = [for (idx in face) {
              final v = r.surface.vertices[idx];
              new IfcPoint3(v.x - r.west, v.y - originY, v.z - r.low);
            }];
            final prism = IfcPrismMesh.verticalPrism(basePts, r.spec.thickness);
            if (prism != null) items.push(addTriangulatedFaceSet(prism.vertices, prism.triangles));
          }
          items.length == 0 ? "$" : "#" + addTessellation(items);
        }
      };
    final entity = step.add("IFCROOF", [
      IfcStepWriter.string(guid),
      "#" + ownerHistory,
      IfcStepWriter.string(r.spec.label),
      "$",
      "$",
      "#" + placement,
      representation,
      "$",
      ".NOTDEFINED."
    ]);
    registerProduct(id, entity, placement, guid, BimSchema.Roof);
    addStoreyProduct(level.id, entity);
    final props = sourceProps(id);
    if (r.spec.assembly != null) {
      appendAssemblyProps(props, r.spec.assembly);
      if (!decomposed) recordAssemblyMaterial(r.spec.assembly, entity);
    }
    addPset(id, entity, props);
  }

  function createRoofTrim(level:Storey, r:Roof, part:RoofTrim):Void {
    final guid = tagGuid(part.id);
    final plane = new IfcPlane(new IfcPoint3(r.west, r.south, r.low), IfcPoint3.unitX(), IfcPoint3.unitZ());
    final placement = addLocalPlacement(plane);
    final decomposed = hasParts(part.id);
    final representation = if (decomposed) "$"
      else {
        final meshRep = solidOverrideRepresentation(part.id);
        if (meshRep != null) meshRep
        else {
          final items:Array<Int> = [];
          for (face in part.panels.faces) {
            final basePts = [for (p in face) new IfcPoint3(p.x - r.west, p.y - r.south, p.z - r.low)];
            final prism = IfcPrismMesh.verticalPrism(basePts, part.height);
            if (prism != null) items.push(addTriangulatedFaceSet(prism.vertices, prism.triangles));
          }
          items.length == 0 ? "$" : "#" + addTessellation(items);
        }
      };
    final entity = step.add("IFCROOF", [
      IfcStepWriter.string(guid),
      "#" + ownerHistory,
      IfcStepWriter.string(r.spec.label + " / " + part.label),
      "$",
      "$",
      "#" + placement,
      representation,
      "$",
      ".NOTDEFINED."
    ]);
    registerProduct(part.id, entity, placement, guid, BimSchema.Roof);
    addStoreyProduct(level.id, entity);
    addPset(part.id, entity, sourceProps(part.id));
  }

  function createStairGroup(level:Storey, s:Stair, group:String):Void {
    final id = s.spec.id + group;
    final guid = tagGuid(id);
    final plane = new IfcPlane(new IfcPoint3(s.spec.x, s.spec.y, s.bottom), IfcPoint3.unitX(), IfcPoint3.unitZ());
    final placement = addLocalPlacement(plane);
    final decomposed = hasParts(id);
    final representation = if (decomposed) "$"
      else {
        final meshRep = solidOverrideRepresentation(id);
        if (meshRep != null) meshRep
        else {
          final solids:Array<Int> = [];
          for (p in s.pieces) {
            if (s.group(p) != group) continue;
            final depth = p.high - p.low;
            if (p.path.length < 3 || depth <= 0) continue;
            final flat = p.horizontal;
            final outline = [for (v in p.path) flat
              ? new IfcPoint3(v.u - s.spec.x, v.z - s.spec.y, 0.0)
              : new IfcPoint3(v.u - (p.vertical ? s.spec.y : s.spec.x), v.z, 0.0)];
            final piecePlane = flat
              ? new IfcPlane(new IfcPoint3(0.0, 0.0, p.low), IfcPoint3.unitX(), IfcPoint3.unitZ())
              : p.vertical
              ? new IfcPlane(new IfcPoint3(p.low - s.spec.x, 0.0, 0.0), IfcPoint3.unitY(), IfcPoint3.unitX())
              : new IfcPlane(new IfcPoint3(0.0, p.high - s.spec.y, 0.0), IfcPoint3.unitX(),
              new IfcPoint3(0.0, -1.0, 0.0));
            solids.push(addProfileSolid(outline, depth, piecePlane));
          }
          solids.length == 0 ? "$" : "#" + addSweptItems(solids);
        }
      };
    final entity = step.add("IFCSTAIR", [
      IfcStepWriter.string(guid),
      "#" + ownerHistory,
      IfcStepWriter.string(s.spec.label),
      "$",
      "$",
      "#" + placement,
      representation,
      "$",
      ".NOTDEFINED."
    ]);
    registerProduct(id, entity, placement, guid, BimSchema.Stair);
    addStoreyProduct(level.id, entity);
    addPset(id, entity, sourceProps(id));
  }

  function createBeam(level:Storey, b:bimkit.core.Beam):Void {
    final id = b.spec.id;
    final guid = tagGuid(id);
    final plane = new IfcPlane(new IfcPoint3(b.left, b.south, b.bottom), IfcPoint3.unitX(), IfcPoint3.unitZ());
    final placement = addLocalPlacement(plane);
    final decomposed = hasParts(id);
    final representation = if (decomposed) "$"
      else {
        final meshRep = solidOverrideRepresentation(id);
        meshRep ?? ("#" + addBoxRepresentation(b.sizeX(), b.sizeY(), b.spec.depth, true));
      };
    final entity = step.add("IFCBEAM", [
      IfcStepWriter.string(guid),
      "#" + ownerHistory,
      IfcStepWriter.string(b.spec.label),
      "$",
      "$",
      "#" + placement,
      representation,
      "$",
      ".NOTDEFINED."
    ]);
    registerProduct(id, entity, placement, guid, BimSchema.Beam);
    addStoreyProduct(level.id, entity);
    addPset(id, entity, sourceProps(id));
  }

  function createColumn(level:Storey, c:bimkit.core.Column):Void {
    final guid = tagGuid(c.id);
    final plane = new IfcPlane(new IfcPoint3(c.left(), c.south(), c.bottom), IfcPoint3.unitX(), IfcPoint3.unitZ());
    final placement = addLocalPlacement(plane);
    final decomposed = hasParts(c.id);
    final representation = if (decomposed) "$"
      else {
        final meshRep = solidOverrideRepresentation(c.id);
        meshRep ?? ("#" + addBoxRepresentation(c.width, c.depth, c.height, true));
      };
    final entity = step.add("IFCCOLUMN", [
      IfcStepWriter.string(guid),
      "#" + ownerHistory,
      IfcStepWriter.string(c.label),
      "$",
      "$",
      "#" + placement,
      representation,
      "$",
      ".NOTDEFINED."
    ]);
    registerProduct(c.id, entity, placement, guid, BimSchema.Column);
    addStoreyProduct(level.id, entity);
    addPset(c.id, entity, sourceProps(c.id));
  }

  function createConcreteElement(level:Storey, id:String, label:String, bottom:Float,
      boxes:Array<ConcreteBox>, strip:Null<StripFoundation>, isPad:Bool):Void {
    final guid = tagGuid(id);
    final plane = new IfcPlane(new IfcPoint3(0.0, 0.0, bottom), IfcPoint3.unitX(), IfcPoint3.unitZ());
    final placement = addLocalPlacement(plane);
    final parts = wallParts.get(id);
    final decomposed = parts != null && parts.length > 0;
    final footing = isPad || (parts != null && parts.exists(p -> p.role == "pad-footing"));
    final representation = if (decomposed) "$"
      else {
        final meshRep = solidOverrideRepresentation(id);
        if (meshRep != null) meshRep
        else {
          final solids:Array<Int> = [];
          if (strip != null) {
            for (pour in strip.pours) {
              final outline = ccwOutline(pour.path);
              final height = strip.top - pour.base;
              if (outline.length >= 3 && height > 0) {
                solids.push(addProfileSolid(outline, height,
                  new IfcPlane(new IfcPoint3(0.0, 0.0, pour.base - bottom), IfcPoint3.unitX(), IfcPoint3.unitZ())));
              }
            }
          }
          for (box in boxes) {
            final height = box.top - box.bottom;
            if (height <= 0) continue;
            final boxPath = box.path;
            if (boxPath != null) {
              final outline = ccwOutline(boxPath);
              if (outline.length >= 3) {
                solids.push(addProfileSolid(outline, height,
                  new IfcPlane(new IfcPoint3(0.0, 0.0, box.bottom - bottom), IfcPoint3.unitX(), IfcPoint3.unitZ())));
              }
            } else {
              final sx = box.east - box.west;
              final sy = box.north - box.south;
              if (sx > 0 && sy > 0) {
                solids.push(addBoxSolid(sx, sy, height, true, new IfcPlane(new IfcPoint3(box.west, box.south,
                  box.bottom - bottom), IfcPoint3.unitX(), IfcPoint3.unitZ())));
              }
            }
          }
          solids.length == 0 ? "$" : "#" + addSweptItems(solids);
        }
      };
    final entity = step.add(footing ? "IFCFOOTING" : "IFCSLAB", [
      IfcStepWriter.string(guid),
      "#" + ownerHistory,
      IfcStepWriter.string(label),
      "$",
      "$",
      "#" + placement,
      representation,
      "$",
      footing ? ".PAD_FOOTING." : ".FLOOR."
    ]);
    registerProduct(id, entity, placement, guid, BimSchema.Slab);
    addStoreyProduct(level.id, entity);
    addPset(id, entity, sourceProps(id));
  }

  function createHostedOpenings():Void {
    for (opening in hostedOpenings) {
      final wallEntity = productIds.get(opening.wallId);
      final wallPlacement = productPlacements.get(opening.wallId);
      if (wallEntity == null || wallPlacement == null) {
        throw new BimError("IFC host wall is missing for opening: " + opening.id);
      }
      final gap = opening.installationGap;
      final bottom = gap + opening.cutBelow;
      final localOpening = new IfcPlane(new IfcPoint3(opening.along - gap, -OpeningOverlap, opening.sill - bottom),
        IfcPoint3.unitX(),
        IfcPoint3.unitZ());
      final openingPlacement = addLocalPlacementRelative(wallPlacement, localOpening);
      final localFilling = new IfcPlane(new IfcPoint3(gap, OpeningOverlap, bottom),
        IfcPoint3.unitX(),
        IfcPoint3.unitZ());
      final fillingPlacement = addLocalPlacementRelative(openingPlacement, localFilling);

      final fillingGuid = tagGuid(opening.id);
      final joinery = joineryMeshes.get(opening.id);
      final fillingRep = if (joinery != null && joinery.length > 0) {
        "#" + addPartGeometryTessellation(joinery);
      } else {
        "#" + addBoxRepresentation(opening.width, opening.depth, opening.height, true);
      };
      final ifcType = opening.isDoor ? "IFCDOOR" : "IFCWINDOW";
      final predefined = opening.isDoor ? ".DOOR." : ".WINDOW.";
      final fillingEntity = step.add(ifcType, [
        IfcStepWriter.string(fillingGuid),
        "#" + ownerHistory,
        IfcStepWriter.string(opening.label),
        "$",
        "$",
        "#" + fillingPlacement,
        fillingRep,
        "$",
        real(toMeters(opening.height)),
        real(toMeters(opening.width)),
        predefined,
        ".NOTDEFINED.",
        "$"
      ]);
      registerProduct(opening.id, fillingEntity, fillingPlacement, fillingGuid,
        opening.isDoor ? BimSchema.Door : BimSchema.Window);
      addStoreyProduct(opening.storeyId, fillingEntity);
      addPset(opening.id, fillingEntity, opening.properties);

      final typed = instancesByType.get(opening.typeKey);
      if (typed == null) instancesByType.set(opening.typeKey, [fillingEntity]);
      else typed.push(fillingEntity);

      // Opening void + voids/fills relations preserving hosted identity on re-import.
      final openingGuid = registerGuid(ifcGuid("hosted:" + fillingGuid + ":opening"));
      final voidsGuid = registerGuid(ifcGuid("hosted:" + fillingGuid + ":relationship:voids"));
      final fillsGuid = registerGuid(ifcGuid("hosted:" + fillingGuid + ":relationship:fills"));
      final openingDepth = opening.wallDepth + OpeningOverlap * 2.0;
      final openingShape = addBoxRepresentation(opening.width + 2.0 * gap,
        openingDepth,
        opening.height + 2.0 * gap + opening.cutBelow,
        true);
      final openingEntity = step.add("IFCOPENINGELEMENT", [
        IfcStepWriter.string(openingGuid),
        "#" + ownerHistory,
        IfcStepWriter.string(opening.label + " Opening"),
        "$",
        "$",
        "#" + openingPlacement,
        "#" + openingShape,
        "$",
        ".OPENING."
      ]);
      addPset("opening:" + opening.id, openingEntity, [
        new IfcProperty("along", LengthMm(opening.along)),
        new IfcProperty("sill", LengthMm(opening.sill)),
        new IfcProperty("output", Label("opening"))
      ]);
      step.add("IFCRELVOIDSELEMENT", [
        IfcStepWriter.string(voidsGuid),
        "#" + ownerHistory,
        "$",
        "$",
        "#" + wallEntity,
        "#" + openingEntity
      ]);
      step.add("IFCRELFILLSELEMENT", [
        IfcStepWriter.string(fillsGuid),
        "#" + ownerHistory,
        "$",
        "$",
        "#" + openingEntity,
        "#" + fillingEntity
      ]);
    }
  }

  function createWallParts():Void {
    final representations:Map<String, Int> = [];
    final materialProducts:Map<String, Array<Int>> = [];
    for (wallKey in sortedKeys(wallParts)) {
      final covering = ceilings.get(wallKey);
      var hostEntity = productIds.get(wallKey);
      var parentPlacement = productPlacements.get(wallKey);
      var parentGuid = rootIds.get(wallKey);
      if (covering != null) {
        final storey = productIds.get(covering.storey);
        final datum = productPlacements.get(covering.storey);
        if (storey == null || datum == null || hostKinds.get(covering.storey) != BimSchema.Storey
          || hostEntity != null) {
          throw new BimError("Invalid ceiling host " + wallKey);
        }
        parentPlacement = addLocalPlacementRelative(datum, covering.placement);
        parentGuid = registerGuid(covering.globalId);
        hostEntity = step.add("IFCCOVERING", [
          IfcStepWriter.string(parentGuid),
          "#" + ownerHistory,
          IfcStepWriter.string(covering.label),
          "$",
          "$",
          "#" + parentPlacement,
          "$",
          IfcStepWriter.string(covering.tag),
          ".CEILING."
        ]);
        step.add("IFCRELCONTAINEDINSPATIALSTRUCTURE", [
          IfcStepWriter.string(derivedGlobalId("ceiling:" + parentGuid)),
          "#" + ownerHistory,
          "$",
          "$",
          idSet([hostEntity]),
          "#" + storey
        ]);
      }
      final kind = hostKinds.get(wallKey);
      final validHost = covering != null || kind == BimSchema.Wall || kind == BimSchema.Slab
        || kind == BimSchema.Roof || kind == BimSchema.Beam || kind == BimSchema.Column
        || kind == BimSchema.Window || kind == BimSchema.Door;
      if (!validHost || hostEntity == null || parentPlacement == null || parentGuid == null) {
        throw new BimError("IFC parts require a valid parent wall, filling, slab, beam, column or roof: " + wallKey);
      }
      final parts = wallParts.get(wallKey);
      if (parts == null) continue;
      final children:Array<Int> = [];
      for (part in parts) {
        final guid = registerGuid(part.globalId);
        final placement = addLocalPlacementRelative(parentPlacement, part.placement);
        final cached = part.geometryKey == "" ? null : representations.get(part.geometryKey);
        final representation = cached ?? switch part.geometry {
          case Box(width, depth, height): addBoxRepresentation(width, depth, height, false);
          case Sweep(outline, length): addProfileRepresentation(outline, length);
          case Tessellation(vertices, triangles): addTessellatedRepresentation(vertices, triangles);
        };
        if (cached == null && part.geometryKey != "") representations.set(part.geometryKey, representation);
        final type = switch part.kind {
          case Dowel(_, _): {entity: "IFCMECHANICALFASTENER", predefined: ".DOWEL."};
          case SuspensionRod(_, _): {entity: "IFCMECHANICALFASTENER", predefined: ".BOLT."};
          case AnchorBolt(_, _): {entity: "IFCMECHANICALFASTENER", predefined: ".ANCHORBOLT."};
          case Rivet(_, _): {entity: "IFCMECHANICALFASTENER", predefined: ".RIVET."};
          case Member: {
            entity: "IFCMEMBER",
            predefined: part.role == "diagonal-brace" ? ".BRACE."
              : part.role == "joist" ? ".USERDEFINED." : ".MEMBER."
          };
          case Stud: {entity: "IFCMEMBER", predefined: ".STUD."};
          case Panel: {entity: "IFCBUILDINGELEMENTPART", predefined: ".USERDEFINED."};
          case Insulation: {entity: "IFCBUILDINGELEMENTPART", predefined: ".INSULATION."};
        };
        final partFields = [
          IfcStepWriter.string(guid),
          "#" + ownerHistory,
          IfcStepWriter.string(part.label),
          "$",
          IfcStepWriter.string(part.role),
          "#" + placement,
          "#" + representation,
          IfcStepWriter.string(part.source)
        ];
        switch part.kind {
          case Rivet(diameter, grip) | AnchorBolt(diameter, grip) | SuspensionRod(diameter, grip) | Dowel(diameter,
            grip):
            partFields.push(real(toMeters(diameter)));
            partFields.push(real(toMeters(grip)));
          default:
        }
        partFields.push(type.predefined);
        final entity = step.add(type.entity, partFields);
        children.push(entity);
        final properties:Array<IfcProperty> = [
          new IfcProperty("ifc.Pset_MateriaPart.Source", Text(part.source)),
          new IfcProperty("ifc.Pset_MateriaPart.Role", Text(part.role))
        ];
        final mark = part.mark;
        final profile = part.profile;
        final thickness = part.thickness;
        if (mark != null) properties.push(new IfcProperty("ifc.Pset_MateriaPart.Mark", Text(mark)));
        if (part.panel != "") properties.push(new IfcProperty("ifc.Pset_MateriaPart.Panel", Text(part.panel)));
        if (profile != null) properties.push(new IfcProperty("ifc.Pset_MateriaPart.Profile", Text(profile)));
        if (thickness != null) {
          properties.push(new IfcProperty("ifc.Pset_MateriaPart.Thickness", LengthMm(thickness)));
        }
        if (part.trackAngle != 0) {
          properties.push(new IfcProperty("ifc.Pset_MateriaPart.TrackAngle", AngleRad(part.trackAngle)));
        }
        if (part.headAngle != 0) {
          properties.push(new IfcProperty("ifc.Pset_MateriaPart.HeadAngle", AngleRad(part.headAngle)));
        }
        addPset("wall-part:" + guid, entity, properties);
        createPartQuantities(part, entity);
        final previous = materialProducts.get(part.material);
        if (previous == null) materialProducts.set(part.material, [entity]);
        else previous.push(entity);
      }
      if (children.length > 0) {
        step.add("IFCRELAGGREGATES", [
          IfcStepWriter.string(registerGuid(ifcGuid("wall-parts:" + parentGuid))),
          "#" + ownerHistory,
          "$",
          "$",
          "#" + hostEntity,
          idSet(children)
        ]);
      }
    }
    for (name in sortedKeys(materialProducts)) {
      final products = materialProducts.get(name);
      if (products == null) continue;
      final material = getOrAddMaterial(name);
      step.add("IFCRELASSOCIATESMATERIAL", [
        IfcStepWriter.string(derivedGlobalId("material:" + name)),
        "#" + ownerHistory,
        "$",
        "$",
        idSet(products),
        "#" + material
      ]);
    }
  }

  function createPartQuantities(part:IfcWallPart, entity:Int):Void {
    final quantities:Array<Int> = [];
    function add(kind:String, name:String, value:Null<Float>, scale:Float):Void {
      if (value != null) {
        quantities.push(step.add(kind, [
          IfcStepWriter.string(name), "$", "$", real(value * scale), "$"
        ]));
      }
    }
    add("IFCQUANTITYLENGTH", "Length", part.length, LengthScale);
    add("IFCQUANTITYAREA", "NetArea", part.area, AreaScale);
    add("IFCQUANTITYVOLUME", "NetVolume", part.volume, VolumeScale);
    if (quantities.length == 0) return;
    final set = step.add("IFCELEMENTQUANTITY", [
      IfcStepWriter.string(registerGuid(ifcGuid("wall-part-quantities:" + part.globalId))),
      "#" + ownerHistory,
      IfcStepWriter.string("Qto_MateriaPart"),
      "$",
      "$",
      idSet(quantities)
    ]);
    step.add("IFCRELDEFINESBYPROPERTIES", [
      IfcStepWriter.string(registerGuid(ifcGuid("wall-part-quantity-relation:" + part.globalId))),
      "#" + ownerHistory,
      "$",
      "$",
      "(#" + entity + ")",
      "#" + set
    ]);
  }

  function recordAssemblyMaterial(assembly:Assembly, entity:Int):Void {
    if (assembly.layers.length == 0) return;
    final key = assembly.id;
    if (!layerSetIds.exists(key)) {
      final layerEntities:Array<Int> = [];
      for (layer in assembly.layers) {
        if (layer.thickness <= 0) continue;
        final matName = layer.material.trim() == "" ? layer.id : layer.material;
        final mat = getOrAddMaterial(matName);
        layerEntities.push(step.add("IFCMATERIALLAYER", [
          "#" + mat,
          real(toMeters(layer.thickness)),
          ".F.",
          IfcStepWriter.string(layer.id),
          "$",
          "$",
          "$"
        ]));
      }
      if (layerEntities.length == 0) return;
      final layerSet = step.add("IFCMATERIALLAYERSET", [
        idList(layerEntities),
        IfcStepWriter.string(assembly.label),
        "$"
      ]);
      layerSetIds.set(key, layerSet);
    }
    final list = layerSetProducts.get(key);
    if (list == null) layerSetProducts.set(key, [entity]);
    else list.push(entity);
  }

  function createAssemblyMaterials():Void {
    for (key in sortedKeys(layerSetProducts)) {
      final products = layerSetProducts.get(key);
      final layerSet = layerSetIds.get(key);
      if (products == null || layerSet == null || products.length == 0) continue;
      products.sort((a, b) -> std.Comparison.compare(a, b));
      step.add("IFCRELASSOCIATESMATERIAL", [
        IfcStepWriter.string(derivedGlobalId("assembly-material:" + key)),
        "#" + ownerHistory,
        "$",
        "$",
        idSet(products),
        "#" + layerSet
      ]);
    }
  }

  function getOrAddMaterial(name:String):Int {
    final existing = materialIds.get(name);
    if (existing != null) return existing;
    final created = step.add("IFCMATERIAL", [IfcStepWriter.string(name), "$", "$"]);
    materialIds.set(name, created);
    return created;
  }

  function createSpatialRelationships():Void {
    step.add("IFCRELAGGREGATES", [
      IfcStepWriter.string(derivedGlobalId("relationship:aggregates::project")),
      "#" + ownerHistory,
      "$",
      "$",
      "#" + projectEntity,
      "(#" + siteEntity + ")"
    ]);
    step.add("IFCRELAGGREGATES", [
      IfcStepWriter.string(derivedGlobalId("relationship:aggregates::site")),
      "#" + ownerHistory,
      "$",
      "$",
      "#" + siteEntity,
      "(#" + buildingEntity + ")"
    ]);
    if (storeyEntityIds.length > 0) {
      step.add("IFCRELAGGREGATES", [
        IfcStepWriter.string(derivedGlobalId("relationship:aggregates:" + building.id)),
        "#" + ownerHistory,
        "$",
        "$",
        "#" + buildingEntity,
        idSet(storeyEntityIds)
      ]);
    }
    for (level in building.storeys) {
      final storeyEntity = productIds.get(level.id);
      if (storeyEntity == null) continue;
      final spaces = storeySpaces.get(level.id);
      if (spaces != null && spaces.length > 0) {
        step.add("IFCRELAGGREGATES", [
          IfcStepWriter.string(derivedGlobalId("relationship:aggregates:" + level.id)),
          "#" + ownerHistory,
          "$",
          "$",
          "#" + storeyEntity,
          idSet(spaces)
        ]);
      }
      final contained = storeyContained.get(level.id);
      if (contained != null && contained.length > 0) {
        step.add("IFCRELCONTAINEDINSPATIALSTRUCTURE", [
          IfcStepWriter.string(derivedGlobalId("relationship:contains:" + level.id)),
          "#" + ownerHistory,
          "$",
          "$",
          idSet(contained),
          "#" + storeyEntity
        ]);
      }
    }
  }

  function createTypeRelationships():Void {
    for (typeKey in sortedKeys(instancesByType)) {
      final related = instancesByType.get(typeKey);
      final typeEntity = typeIds.get(typeKey);
      if (related == null || typeEntity == null || related.length == 0) continue;
      related.sort((a, b) -> std.Comparison.compare(a, b));
      step.add("IFCRELDEFINESBYTYPE", [
        IfcStepWriter.string(derivedGlobalId("relationship:type:" + typeKey)),
        "#" + ownerHistory,
        "$",
        "$",
        idSet(related),
        "#" + typeEntity
      ]);
    }
  }

  function createPropertySets():Void {
    for (owner in psetOwners) {
      _ = createPropertySetEntities(owner.key, owner.properties, true, owner.entityId);
    }
  }

  function createPropertySetEntities(ownerKey:String, properties:Array<IfcProperty>,
      relateByProperties:Bool, ?ownerEntityId:Int):Array<Int> {
    final result:Array<Int> = [];
    final groups = new Map<String, Array<IfcProperty>>();
    for (property in properties) {
      final setName = propertySetFor(property.name);
      final bucket = groups.get(setName);
      if (bucket == null) groups.set(setName, [property]);
      else bucket.push(property);
    }
    for (setName in sortedKeys(groups)) {
      final values = groups.get(setName);
      if (values == null) continue;
      values.sort((a, b) -> std.Comparison.compare(a.name, b.name));
      final propertyIds:Array<Int> = [];
      final usedNames = new Map<String, Bool>();
      for (property in values) {
        var outputName = propertyOutputName(property.name, setName);
        if (usedNames.exists(outputName)) outputName = property.name.replace(".", "_");
        usedNames.set(outputName, true);
        final nominal = propertyNominalValue(property.value);
        propertyIds.push(step.add("IFCPROPERTYSINGLEVALUE", [
          IfcStepWriter.string(outputName), "$", nominal, "$"
        ]));
      }
      if (propertyIds.length == 0) continue;
      final pset = step.add("IFCPROPERTYSET", [
        IfcStepWriter.string(derivedGlobalId("pset:" + ownerKey + ":" + setName)),
        "#" + ownerHistory,
        IfcStepWriter.string(setName),
        "$",
        idSet(propertyIds)
      ]);
      result.push(pset);
      if (relateByProperties) {
        if (ownerEntityId == null) throw new BimError("IFC occurrence property set has no owning entity");
        step.add("IFCRELDEFINESBYPROPERTIES", [
          IfcStepWriter.string(derivedGlobalId("relationship:pset:" + ownerKey + ":" + setName)),
          "#" + ownerHistory,
          "$",
          "$",
          "(#" + ownerEntityId + ")",
          "#" + pset
        ]);
      }
    }
    return result;
  }

  static function propertySetFor(name:String):String {
    if (name.startsWith("ifc.Pset_")) {
      final split = name.removePrefix("ifc.").splitOnce(".");
      if (split != null) return split.before;
    }
    return "CadKitProperties";
  }

  static function propertyOutputName(name:String, setName:String):String {
    if (name.startsWith("ifc." + setName + ".")) return afterLastDot(name);
    return name;
  }

  static function propertyNominalValue(value:IfcPropertyValue):String return switch value {
    case Text(text): "IFCTEXT(" + IfcStepWriter.string(text) + ")";
    case Label(label): "IFCLABEL(" + IfcStepWriter.string(label) + ")";
    case Boolean(flag): "IFCBOOLEAN(" + (flag ? ".T." : ".F.") + ")";
    case Integer(n): "IFCINTEGER(" + n + ")";
    case Real(x): "IFCREAL(" + real(x) + ")";
    case LengthMm(mm): "IFCLENGTHMEASURE(" + real(toMeters(mm)) + ")";
    case AngleRad(rad): "IFCPLANEANGLEMEASURE(" + real(rad) + ")";
    case AreaMm2(mm2): "IFCAREAMEASURE(" + real(mm2 * AreaScale) + ")";
    case VolumeMm3(mm3): "IFCVOLUMEMEASURE(" + real(mm3 * VolumeScale) + ")";
  };

  function sourceProps(id:String):Array<IfcProperty> {
    final props:Array<IfcProperty> = [new IfcProperty("ifc.ArchKit.Source", Text(id))];
    final extras = elementProperties.get(id);
    if (extras != null) {
      for (p in extras) props.push(p);
    }
    return props;
  }

  static function appendAssemblyProps(props:Array<IfcProperty>, assembly:Assembly):Void {
    props.push(new IfcProperty("ifc.ArchKit.Assembly", Text(assembly.id)));
    for (i in 0...assembly.layers.length) {
      final layer = assembly.layers[i];
      props.push(new IfcProperty("ifc.ArchKit.Layer" + i, Text(layer.material + " " + layer.thickness + " mm")));
    }
  }

  function addPset(key:String, entityId:Int, properties:Array<IfcProperty>):Void {
    if (properties.length > 0) psetOwners.push({key: key, entityId: entityId, properties: properties});
  }

  function registerProduct(sourceId:String, entity:Int, placement:Int, guid:String, kind:String):Void {
    productIds.set(sourceId, entity);
    if (placement != 0) productPlacements.set(sourceId, placement);
    rootIds.set(sourceId, guid);
    hostKinds.set(sourceId, kind);
  }

  function addStoreyProduct(storeyId:String, entity:Int):Void {
    final list = storeyContained.get(storeyId);
    list?.push(entity);
  }

  function addStoreySpace(storeyId:String, entity:Int):Void {
    final list = storeySpaces.get(storeyId);
    list?.push(entity);
  }

  function hasParts(sourceId:String):Bool {
    final parts = wallParts.get(sourceId);
    return parts != null && parts.length > 0;
  }

  function solidOverrideRepresentation(sourceId:String):Null<String> {
    final meshes = solidMeshes.get(sourceId);
    if (meshes == null || meshes.length == 0) return null;
    return "#" + addPartGeometryTessellation(meshes);
  }

  function addPartGeometryTessellation(geometries:Array<IfcPartGeometry>):Int {
    final items:Array<Int> = [];
    for (geom in geometries) {
      switch geom {
        case Tessellation(vertices, triangles):
          items.push(addTriangulatedFaceSet(vertices, triangles));
        default:
          throw new BimError("IFC solid mesh override requires Tessellation geometry");
      }
    }
    if (items.length == 0) throw new BimError("IFC tessellation requires at least one face set");
    return addTessellation(items);
  }

  function addLocalPlacement(plane:IfcPlane):Int
    return step.add("IFCLOCALPLACEMENT", ["$", "#" + addAxisPlacement(plane)]);

  function addLocalPlacementRelative(parent:Int, plane:IfcPlane):Int
    return step.add("IFCLOCALPLACEMENT", ["#" + parent, "#" + addAxisPlacement(plane)]);

  function addAxisPlacement(plane:IfcPlane):Int {
    final point = step.add("IFCCARTESIANPOINT", [
      "(" + real(toMeters(plane.origin.x)) + "," + real(toMeters(plane.origin.y)) + ","
        + real(toMeters(plane.origin.z)) + ")"
    ]);
    final axis = addDirection(plane.normal);
    final reference = addDirection(plane.xDirection);
    return step.add("IFCAXIS2PLACEMENT3D", ["#" + point, "#" + axis, "#" + reference]);
  }

  function addDirection(vector:IfcPoint3):Int
    return step.add("IFCDIRECTION", ["(" + real(vector.x) + "," + real(vector.y) + "," + real(vector.z) + ")"]);

  function addBoxSolid(width:Float, depth:Float, height:Float, fromCorner:Bool, ?position:IfcPlane):Int {
    if (!Math.isFinite(width) || !Math.isFinite(depth) || !Math.isFinite(height)
      || width <= 0 || depth <= 0 || height <= 0) {
      throw new BimError("IFC swept box dimensions must be finite and positive");
    }
    final point = fromCorner
      ? "(" + real(width * LengthScale / 2) + "," + real(depth * LengthScale / 2) + ")"
      : "(0.,0.)";
    final origin = step.add("IFCCARTESIANPOINT", [point]);
    final profilePlacement = step.add("IFCAXIS2PLACEMENT2D", ["#" + origin, "$"]);
    final profile = step.add("IFCRECTANGLEPROFILEDEF", [
      ".AREA.", "$", "#" + profilePlacement, real(toMeters(width)), real(toMeters(depth))
    ]);
    final posArg = position == null ? "$" : "#" + addAxisPlacement(position);
    final up = step.add("IFCDIRECTION", ["(0.,0.,1.)"]);
    return step.add("IFCEXTRUDEDAREASOLID", ["#" + profile, posArg, "#" + up, real(toMeters(height))]);
  }

  function addBoxRepresentation(width:Float, depth:Float, height:Float, fromCorner:Bool = false):Int
    return addSweptItems([addBoxSolid(width, depth, height, fromCorner)]);

  function addProfileSolid(outline:Array<IfcPoint3>, length:Float, ?position:IfcPlane):Int {
    if (outline.length < 3 || length <= 0 || !Math.isFinite(length)) {
      throw new BimError("Invalid IFC swept profile");
    }
    final points = [for (point in outline) step.add("IFCCARTESIANPOINT", [
      "(" + real(point.x * LengthScale) + "," + real(point.y * LengthScale) + ")"
    ])];
    points.push(points[0]);
    final curve = step.add("IFCPOLYLINE", [idList(points)]);
    final profile = step.add("IFCARBITRARYCLOSEDPROFILEDEF", [".AREA.", "$", "#" + curve]);
    final posArg = position == null ? "$" : "#" + addAxisPlacement(position);
    final up = step.add("IFCDIRECTION", ["(0.,0.,1.)"]);
    return step.add("IFCEXTRUDEDAREASOLID", ["#" + profile, posArg, "#" + up, real(toMeters(length))]);
  }

  function addProfileRepresentation(outline:Array<IfcPoint3>, length:Float):Int
    return addSweptItems([addProfileSolid(outline, length)]);

  function addSweptItems(solids:Array<Int>):Int {
    final representation = step.add("IFCSHAPEREPRESENTATION", [
      "#" + representationContext,
      IfcStepWriter.string("Body"),
      IfcStepWriter.string("SweptSolid"),
      idList(solids)
    ]);
    return step.add("IFCPRODUCTDEFINITIONSHAPE", ["$", "$", "(#" + representation + ")"]);
  }

  function addTessellatedRepresentation(vertices:Array<IfcPoint3>, triangles:Array<Int>):Int
    return addTessellation([addTriangulatedFaceSet(vertices, triangles)]);

  function addTriangulatedFaceSet(vertices:Array<IfcPoint3>, triangles:Array<Int>):Int {
    final coordBuf = new StringBuilder();
    coordBuf.append("(");
    for (i in 0...vertices.length) {
      if (i > 0) coordBuf.append(",");
      final v = vertices[i];
      coordBuf.append("(");
      coordBuf.append(meshCoordinate(v.x));
      coordBuf.append(",");
      coordBuf.append(meshCoordinate(v.y));
      coordBuf.append(",");
      coordBuf.append(meshCoordinate(v.z));
      coordBuf.append(")");
    }
    coordBuf.append(")");
    final points = step.add("IFCCARTESIANPOINTLIST3D", [coordBuf.toString()]);

    final idxBuf = new StringBuilder();
    idxBuf.append("(");
    final triCount = (triangles.length / 3).toInt();
    for (triangle in 0...triCount) {
      if (triangle > 0) idxBuf.append(",");
      final i = triangle * 3;
      idxBuf.append("(");
      idxBuf.append('${triangles[i] + 1}');
      idxBuf.append(",");
      idxBuf.append('${triangles[i + 1] + 1}');
      idxBuf.append(",");
      idxBuf.append('${triangles[i + 2] + 1}');
      idxBuf.append(")");
    }
    idxBuf.append(")");
    return step.add("IFCTRIANGULATEDFACESET", ["#" + points, "$", ".T.", idxBuf.toString(), "$"]);
  }

  function addTessellation(items:Array<Int>):Int {
    final representation = step.add("IFCSHAPEREPRESENTATION", [
      "#" + representationContext,
      IfcStepWriter.string("Body"),
      IfcStepWriter.string("Tessellation"),
      idList(items)
    ]);
    return step.add("IFCPRODUCTDEFINITIONSHAPE", ["$", "$", "(#" + representation + ")"]);
  }

  static function ccwOutline(path:Array<Corner>):Array<IfcPoint3> {
    final pts = [for (p in path) new IfcPoint3(p.x, p.y, 0.0)];
    if (PolygonRoom.area(path) < 0) pts.reverse();
    return pts;
  }

  static function roofOriginY(r:Roof):Float
    return r.panels != null || r.spec.form == "hip" || r.alongX() ? r.south : r.north;

  // Keep the tessellation's sub-micron weld precision in the STEP text.
  static function meshCoordinate(mm:Float):String return real(Math.ffloor(mm * 1e6 + 0.5) / 1e9);

  function tagGuid(id:String):String {
    final seed = switch id {
      case ":project": "project";
      case ":site": "site";
      case "project", "site": "element:" + id;
      default: id;
    };
    return registerGuid(ifcGuid("archkit:" + building.id + ":" + seed));
  }

  function derivedGlobalId(key:String):String return registerGuid(ifcGuid(building.id + "|" + key));

  function registerGuid(value:String):String {
    if (!validIfcGuid(value)) throw new BimError("IFC GlobalId is not a valid compressed GUID: " + value);
    if (usedGuids.exists(value)) throw new BimError("duplicate IFC GlobalId: " + value);
    usedGuids.set(value, true);
    return value;
  }

  /** A compressed IFC GUID from `key`: the first 128 bits of its SHA-256, as 22 base-64 digits. */
  public static function ifcGuid(key:String):String {
    final digest = std.crypto.Sha256.digest(std.bytes.Bytes.ofString(key));
    final alphabet = Alphabet.utf8Bytes();
    final result = new StringBuilder();
    for (character in 0...22) {
      var value = 0;
      for (bit in 0...6) {
        final sourceBit = character * 6 + bit - 4;
        value = value << 1;
        if (sourceBit >= 0 && sourceBit < 128) {
          final byteVal = digest.get(sourceBit >> 3);
          value = value | ((byteVal >> (7 - (sourceBit & 7))) & 1);
        }
      }
      result.appendChar(alphabet.get(value));
    }
    return result.toString();
  }

  static function regex(source:String):std.regex.Regex return switch std.regex.Regex.compile(source) {
    case Ok(compiled): compiled;
    case Err(error): throw new BimError('Invalid pattern "$source": $error');
  };

  static function validIfcGuid(value:String):Bool {
    if (value.length != 22) return false;
    final bytes = value.utf8Bytes();
    if (bytes.length != 22) return false;
    final first = bytes.get(0);
    if (first < 48 || first > 51) return false;
    for (i in 1...22) {
      final c = bytes.get(i);
      final ok = (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c == 36;
      if (!ok) return false;
    }
    return true;
  }

  static function timestampToUnix(value:String):String {
    final pattern = regex("^(\\d{4})-(\\d{2})-(\\d{2})T(\\d{2}):(\\d{2}):(\\d{2})$");
    final matched = pattern.find(value);
    if (matched == null) throw new BimError("IFC timestamp must use YYYY-MM-DDTHH:MM:SS");
    function parseGroup(index:Int):Null<Int> {
      final group = matched.group(index);
      return group == null ? null : (switch Int.parse(group.trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
    }
    final year = parseGroup(1);
    final month = parseGroup(2);
    final day = parseGroup(3);
    final hour = parseGroup(4);
    final minute = parseGroup(5);
    final second = parseGroup(6);
    if (year == null || month == null || day == null || hour == null
      || minute == null || second == null || year < 1 || month < 1 || month > 12 || day < 1
      || day > daysInMonth(year, month) || hour > 23 || minute > 59 || second > 59) {
      throw new BimError("IFC timestamp contains an invalid calendar date or time");
    }

    // Convert the validated Gregorian date to Unix seconds without local-timezone APIs.
    final adjustedYear:Float = year - (month <= 2 ? 1 : 0);
    final era = Math.floor(adjustedYear / 400);
    final yearOfEra = adjustedYear - era * 400;
    final shiftedMonth = month + (month > 2 ? -3 : 9);
    final dayOfYear = Math.floor((153 * shiftedMonth + 2) / 5) + day - 1;
    final dayOfEra = yearOfEra * 365 + Math.floor(yearOfEra / 4) - Math.floor(yearOfEra / 100) + dayOfYear;
    final daysSinceEpoch = era * 146097 + dayOfEra - 719468;
    final secondsSinceEpoch = daysSinceEpoch * 86400 + hour * 3600 + minute * 60 + second;
    return integerString(secondsSinceEpoch);
  }

  static function daysInMonth(year:Int, month:Int):Int {
    return switch month {
      case 4, 6, 9, 11: 30;
      case 2: (year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)) ? 29 : 28;
      default: 31;
    };
  }

  static function integerString(value:Float):String {
    if (!Math.isFinite(value) || value != Math.floor(value)) {
      throw new BimError("IFC timestamp cannot be represented as whole seconds");
    }
    final negative = value < 0;
    var remaining = Math.abs(value);
    var result = "";
    do {
      final quotient = Math.floor(remaining / 10);
      final digit = (remaining - quotient * 10).toInt();
      result = '$digit' + result;
      remaining = quotient;
    } while (remaining >= 1);
    return negative ? "-" + result : result;
  }

  static inline function toMeters(mm:Float):Float return mm * LengthScale;

  static function real(value:Float):String {
    if (!Math.isFinite(value)) throw new BimError("IFC numeric value must be finite");
    var result = '$value';
    if (!result.contains(".") && !result.contains("e") && !result.contains("E")) result += ".";
    return result.replace("e", "E").replace("e+", "E+");
  }

  static function idList(values:Array<Int>):String return "(" + [for (value in values) "#" + value].join(",") + ")";

  static function idSet(values:Array<Int>):String {
    final unique:Array<String> = [];
    final seen = new Map<Int, Bool>();
    for (value in values) {
      if (!seen.exists(value)) {
        seen.set(value, true);
        unique.push("#" + value);
      }
    }
    return "(" + unique.join(",") + ")";
  }

  static function sortedKeys<T>(map:Map<String, T>):Array<String> {
    final keys = [for (key in map.keys()) key];
    std.Comparison.sort(keys);
    return keys;
  }

  static function afterLastDot(value:String):String return value.splitOnceLast(".")?.after ?? value;
}

private class IfcStepWriter {
  final entities:Array<String> = [];
  var nextId:Int = 1;

  public function new() {}

  public function add(type:String, arguments:Array<String>):Int {
    final id = nextId++;
    entities.push("#" + id + "=" + type + "(" + arguments.join(",") + ");");
    return id;
  }

  public function render(timestamp:String):String {
    final output = new StringBuilder();
    output.append("ISO-10303-21;\nHEADER;\n");
    output.append("FILE_DESCRIPTION(('ViewDefinition [ReferenceView_V1.2]'),'2;1');\n");
    output.append("FILE_NAME('cadkit.ifc',"
      + string(timestamp) + ",('CadKit'),('CadKit'),'CadKit BIM exporter','CadKit','');\n");
    output.append("FILE_SCHEMA(('IFC4'));\nENDSEC;\nDATA;\n");
    for (entity in entities) {
      output.append(entity);
      output.append("\n");
    }
    output.append("ENDSEC;\nEND-ISO-10303-21;\n");
    return output.toString();
  }

  public static function string(value:String):String {
    final output = new StringBuilder();
    output.append("'");
    var unicode = new StringBuilder();
    function flushUnicode():Void {
      final contents = unicode.toString();
      if (contents != "") {
        output.append("\\X2\\");
        output.append(contents);
        output.append("\\X0\\");
        unicode = new StringBuilder();
      }
    }
    for (code in value.utf16Units()) {
      if (code >= 32 && code <= 126) {
        flushUnicode();
        if (code == "'".code) output.append("''");
        else if (code == "\\".code) output.append("\\\\");
        else output.appendChar(code);
      } else if (code == 10 || code == 13 || code == 9) {
        flushUnicode();
        output.append(code == 9 ? "\\X09\\" : code == 10 ? "\\X0A\\" : "\\X0D\\");
      } else {
        final hex = std.text.Format.hex(code, 4).toUpperCase();
        unicode.append(hex);
      }
    }
    flushUnicode();
    output.append("'");
    return output.toString();
  }
}
