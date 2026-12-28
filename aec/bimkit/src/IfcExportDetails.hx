package bimkit;

import bimkit.IfcExporter.IfcProperty;
import bimkit.IfcExporter.IfcPropertyValue;

/** Emits IFC4 decomposed wall parts, ceilings, quantities, material relations, relationships, and property sets. */
internal class IfcExportDetails {
  final ctx:IfcExportContext;
  final geom:IfcExportGeometry;

  public function new(ctx:IfcExportContext, geom:IfcExportGeometry) {
    this.ctx = ctx;
    this.geom = geom;
  }

  public function createWallParts():Void {
    final representations:Map<String, Int> = [];
    final materialProducts:Map<String, Array<Int>> = [];
    for (wallKey in IfcStepWriter.sortedKeys(ctx.wallParts)) {
      final covering = ctx.ceilings.get(wallKey);
      var hostEntity = ctx.productIds.get(wallKey);
      var parentPlacement = ctx.productPlacements.get(wallKey);
      var parentGuid = ctx.rootIds.get(wallKey);
      if (covering != null) {
        final storey = ctx.productIds.get(covering.storey);
        final datum = ctx.productPlacements.get(covering.storey);
        if (storey == null || datum == null || ctx.hostKinds.get(covering.storey) != BimSchema.Storey
          || hostEntity != null) {
          throw BimError("Invalid ceiling host " + wallKey);
        }
        parentPlacement = geom.addLocalPlacementRelative(datum, covering.placement);
        parentGuid = ctx.registerGuid(covering.globalId);
        hostEntity = ctx.step.add("IFCCOVERING", [
          IfcStepWriter.string(parentGuid),
          "#" + ctx.ownerHistory,
          IfcStepWriter.string(covering.label),
          "$",
          "$",
          "#" + parentPlacement,
          "$",
          IfcStepWriter.string(covering.tag),
          ".CEILING."
        ]);
        ctx.step.add("IFCRELCONTAINEDINSPATIALSTRUCTURE", [
          IfcStepWriter.string(ctx.derivedGlobalId("ceiling:" + parentGuid)),
          "#" + ctx.ownerHistory,
          "$",
          "$",
          IfcStepWriter.idSet([hostEntity]),
          "#" + storey
        ]);
      }
      final kind = ctx.hostKinds.get(wallKey);
      final validHost = covering != null || kind == BimSchema.Wall || kind == BimSchema.Slab
        || kind == BimSchema.Roof || kind == BimSchema.Beam || kind == BimSchema.Column
        || kind == BimSchema.Window || kind == BimSchema.Door;
      if (!validHost || hostEntity == null || parentPlacement == null || parentGuid == null) {
        throw BimError("IFC parts require a valid parent wall, filling, slab, beam, column or roof: " + wallKey);
      }
      final parts = ctx.wallParts.get(wallKey);
      if (parts == null) continue;
      final children:Array<Int> = [];
      for (part in parts) {
        final guid = ctx.registerGuid(part.globalId);
        final placement = geom.addLocalPlacementRelative(parentPlacement, part.placement);
        final cached = part.geometryKey == "" ? null : representations.get(part.geometryKey);
        final representation = cached ?? switch part.geometry {
          case Box(width, depth, height): geom.addBoxRepresentation(width, depth, height, false);
          case Sweep(outline, length): geom.addProfileRepresentation(outline, length);
          case Tessellation(vertices, triangles): geom.addTessellatedRepresentation(vertices, triangles);
        };
        if (cached == null && part.geometryKey != "") representations.set(part.geometryKey, representation);
        final type = switch part.kind {
          case Dowel(_, _): {entity: "IFCMECHANICALFASTENER", predefined: ".DOWEL."};
          case SuspensionRod(_, _): {entity: "IFCMECHANICALFASTENER", predefined: ".BOLT."};
          case AnchorBolt(_, _): {entity: "IFCMECHANICALFASTENER", predefined: ".ANCHORBOLT."};
          case Rivet(_, _): {entity: "IFCMECHANICALFASTENER", predefined: ".RIVET."};
          case Member: {
            entity: "IFCMEMBER",
            predefined: if (part.role == "diagonal-brace") ".BRACE." else if (part.role == "joist") ".USERDEFINED."
              else ".MEMBER."
          };
          case Stud: {entity: "IFCMEMBER", predefined: ".STUD."};
          case Panel: {entity: "IFCBUILDINGELEMENTPART", predefined: ".USERDEFINED."};
          case Insulation: {entity: "IFCBUILDINGELEMENTPART", predefined: ".INSULATION."};
        };
        final partFields = [
          IfcStepWriter.string(guid),
          "#" + ctx.ownerHistory,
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
            partFields.push(IfcStepWriter.real(IfcStepWriter.toMeters(diameter)));
            partFields.push(IfcStepWriter.real(IfcStepWriter.toMeters(grip)));
          default:
        }
        partFields.push(type.predefined);
        final entity = ctx.step.add(type.entity, partFields);
        children.push(entity);
        final properties:Array<IfcProperty> = [
          IfcProperty("ifc.Pset_MateriaPart.Source", Text(part.source)),
          IfcProperty("ifc.Pset_MateriaPart.Role", Text(part.role))
        ];
        final mark = part.mark;
        final profile = part.profile;
        final thickness = part.thickness;
        if (mark != null) properties.push(IfcProperty("ifc.Pset_MateriaPart.Mark", Text(mark)));
        if (part.panel != "") properties.push(IfcProperty("ifc.Pset_MateriaPart.Panel", Text(part.panel)));
        if (profile != null) properties.push(IfcProperty("ifc.Pset_MateriaPart.Profile", Text(profile)));
        if (thickness != null) {
          properties.push(IfcProperty("ifc.Pset_MateriaPart.Thickness", LengthMm(thickness)));
        }
        if (part.trackAngle != 0) {
          properties.push(IfcProperty("ifc.Pset_MateriaPart.TrackAngle", AngleRad(part.trackAngle)));
        }
        if (part.headAngle != 0) {
          properties.push(IfcProperty("ifc.Pset_MateriaPart.HeadAngle", AngleRad(part.headAngle)));
        }
        ctx.addPset("wall-part:" + guid, entity, properties);
        createPartQuantities(part, entity);
        final previous = materialProducts.get(part.material);
        if (previous == null) materialProducts.set(part.material, [entity]);
        else previous.push(entity);
      }
      if (children.length > 0) {
        ctx.step.add("IFCRELAGGREGATES", [
          IfcStepWriter.string(ctx.registerGuid(IfcStepWriter.ifcGuid("wall-parts:" + parentGuid))),
          "#" + ctx.ownerHistory,
          "$",
          "$",
          "#" + hostEntity,
          IfcStepWriter.idSet(children)
        ]);
      }
    }
    for (name in IfcStepWriter.sortedKeys(materialProducts)) {
      final products = materialProducts.get(name);
      if (products == null) continue;
      final material = ctx.getOrAddMaterial(name);
      ctx.step.add("IFCRELASSOCIATESMATERIAL", [
        IfcStepWriter.string(ctx.derivedGlobalId("material:" + name)),
        "#" + ctx.ownerHistory,
        "$",
        "$",
        IfcStepWriter.idSet(products),
        "#" + material
      ]);
    }
  }

  function createPartQuantities(part:IfcWallPart, entity:Int):Void {
    final quantities:Array<Int> = [];
    function add(kind:String, name:String, value:Null<Float>, scale:Float):Void {
      if (value != null) {
        quantities.push(ctx.step.add(kind, [
          IfcStepWriter.string(name), "$", "$", IfcStepWriter.real(value * scale), "$"
        ]));
      }
    }
    add("IFCQUANTITYLENGTH", "Length", part.length, IfcStepWriter.LengthScale);
    add("IFCQUANTITYAREA", "NetArea", part.area, IfcStepWriter.AreaScale);
    add("IFCQUANTITYVOLUME", "NetVolume", part.volume, IfcStepWriter.VolumeScale);
    if (quantities.length == 0) return;
    final set = ctx.step.add("IFCELEMENTQUANTITY", [
      IfcStepWriter.string(ctx.registerGuid(IfcStepWriter.ifcGuid("wall-part-quantities:" + part.globalId))),
      "#" + ctx.ownerHistory,
      IfcStepWriter.string("Qto_MateriaPart"),
      "$",
      "$",
      IfcStepWriter.idSet(quantities)
    ]);
    ctx.step.add("IFCRELDEFINESBYPROPERTIES", [
      IfcStepWriter.string(ctx.registerGuid(IfcStepWriter.ifcGuid("wall-part-quantity-relation:" + part.globalId))),
      "#" + ctx.ownerHistory,
      "$",
      "$",
      "(#" + entity + ")",
      "#" + set
    ]);
  }

  public function createAssemblyMaterials():Void {
    for (key in IfcStepWriter.sortedKeys(ctx.layerSetProducts)) {
      final products = ctx.layerSetProducts.get(key);
      final layerSet = ctx.layerSetIds.get(key);
      if (products == null || layerSet == null || products.length == 0) continue;
      products.sort((a, b) -> std.Comparison.compare(a, b));
      ctx.step.add("IFCRELASSOCIATESMATERIAL", [
        IfcStepWriter.string(ctx.derivedGlobalId("assembly-material:" + key)),
        "#" + ctx.ownerHistory,
        "$",
        "$",
        IfcStepWriter.idSet(products),
        "#" + layerSet
      ]);
    }
  }

  public function createSpatialRelationships():Void {
    ctx.step.add("IFCRELAGGREGATES", [
      IfcStepWriter.string(ctx.derivedGlobalId("relationship:aggregates::project")),
      "#" + ctx.ownerHistory,
      "$",
      "$",
      "#" + ctx.projectEntity,
      "(#" + ctx.siteEntity + ")"
    ]);
    ctx.step.add("IFCRELAGGREGATES", [
      IfcStepWriter.string(ctx.derivedGlobalId("relationship:aggregates::site")),
      "#" + ctx.ownerHistory,
      "$",
      "$",
      "#" + ctx.siteEntity,
      "(#" + ctx.buildingEntity + ")"
    ]);
    if (ctx.storeyEntityIds.length > 0) {
      ctx.step.add("IFCRELAGGREGATES", [
        IfcStepWriter.string(ctx.derivedGlobalId("relationship:aggregates:" + ctx.building.id)),
        "#" + ctx.ownerHistory,
        "$",
        "$",
        "#" + ctx.buildingEntity,
        IfcStepWriter.idSet(ctx.storeyEntityIds)
      ]);
    }
    for (level in ctx.building.storeys) {
      final storeyEntity = ctx.productIds.get(level.id);
      if (storeyEntity == null) continue;
      final spaces = ctx.storeySpaces.get(level.id);
      if (spaces != null && spaces.length > 0) {
        ctx.step.add("IFCRELAGGREGATES", [
          IfcStepWriter.string(ctx.derivedGlobalId("relationship:aggregates:" + level.id)),
          "#" + ctx.ownerHistory,
          "$",
          "$",
          "#" + storeyEntity,
          IfcStepWriter.idSet(spaces)
        ]);
      }
      final contained = ctx.storeyContained.get(level.id);
      if (contained != null && contained.length > 0) {
        ctx.step.add("IFCRELCONTAINEDINSPATIALSTRUCTURE", [
          IfcStepWriter.string(ctx.derivedGlobalId("relationship:contains:" + level.id)),
          "#" + ctx.ownerHistory,
          "$",
          "$",
          IfcStepWriter.idSet(contained),
          "#" + storeyEntity
        ]);
      }
    }
  }

  public function createTypeRelationships():Void {
    for (typeKey in IfcStepWriter.sortedKeys(ctx.instancesByType)) {
      final related = ctx.instancesByType.get(typeKey);
      final typeEntity = ctx.typeIds.get(typeKey);
      if (related == null || typeEntity == null || related.length == 0) continue;
      related.sort((a, b) -> std.Comparison.compare(a, b));
      ctx.step.add("IFCRELDEFINESBYTYPE", [
        IfcStepWriter.string(ctx.derivedGlobalId("relationship:type:" + typeKey)),
        "#" + ctx.ownerHistory,
        "$",
        "$",
        IfcStepWriter.idSet(related),
        "#" + typeEntity
      ]);
    }
  }

  public function createPropertySets():Void {
    for (owner in ctx.psetOwners) {
      _ = createPropertySetEntities(owner.key, owner.properties, true, owner.entityId);
    }
  }

  public function createPropertySetEntities(ownerKey:String, properties:Array<IfcProperty>,
      relateByProperties:Bool, ?ownerEntityId:Int):Array<Int> {
    final result:Array<Int> = [];
    final groups = Map<String, Array<IfcProperty>>();
    for (property in properties) {
      final setName = propertySetFor(property.name);
      final bucket = groups.get(setName);
      if (bucket == null) groups.set(setName, [property]);
      else bucket.push(property);
    }
    for (setName in IfcStepWriter.sortedKeys(groups)) {
      final values = groups.get(setName);
      if (values == null) continue;
      values.sort((a, b) -> std.Comparison.compare(a.name, b.name));
      final propertyIds:Array<Int> = [];
      final usedNames = Map<String, Bool>();
      for (property in values) {
        var outputName = propertyOutputName(property.name, setName);
        if (usedNames.exists(outputName)) outputName = property.name.replace(".", "_");
        usedNames.set(outputName, true);
        final nominal = propertyNominalValue(property.value);
        propertyIds.push(ctx.step.add("IFCPROPERTYSINGLEVALUE", [
          IfcStepWriter.string(outputName), "$", nominal, "$"
        ]));
      }
      if (propertyIds.length == 0) continue;
      final pset = ctx.step.add("IFCPROPERTYSET", [
        IfcStepWriter.string(ctx.derivedGlobalId("pset:" + ownerKey + ":" + setName)),
        "#" + ctx.ownerHistory,
        IfcStepWriter.string(setName),
        "$",
        IfcStepWriter.idSet(propertyIds)
      ]);
      result.push(pset);
      if (relateByProperties) {
        if (ownerEntityId == null) throw BimError("IFC occurrence property set has no owning entity");
        ctx.step.add("IFCRELDEFINESBYPROPERTIES", [
          IfcStepWriter.string(ctx.derivedGlobalId("relationship:pset:" + ownerKey + ":" + setName)),
          "#" + ctx.ownerHistory,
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
    if (name.startsWith("ifc." + setName + ".")) return IfcStepWriter.afterLastDot(name);
    return name;
  }

  static function propertyNominalValue(value:IfcPropertyValue):String return switch value {
    case Text(text): "IFCTEXT(" + IfcStepWriter.string(text) + ")";
    case Label(label): "IFCLABEL(" + IfcStepWriter.string(label) + ")";
    case Boolean(flag): "IFCBOOLEAN(" + (flag ? ".T." : ".F.") + ")";
    case Integer(n): "IFCINTEGER(" + n + ")";
    case Real(x): "IFCREAL(" + IfcStepWriter.real(x) + ")";
    case LengthMm(mm): "IFCLENGTHMEASURE(" + IfcStepWriter.real(IfcStepWriter.toMeters(mm)) + ")";
    case AngleRad(rad): "IFCPLANEANGLEMEASURE(" + IfcStepWriter.real(rad) + ")";
    case AreaMm2(mm2): "IFCAREAMEASURE(" + IfcStepWriter.real(mm2 * IfcStepWriter.AreaScale) + ")";
    case VolumeMm3(mm3): "IFCVOLUMEMEASURE(" + IfcStepWriter.real(mm3 * IfcStepWriter.VolumeScale) + ")";
  };
}
