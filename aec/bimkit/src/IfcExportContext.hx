package bimkit;

import bimkit.IfcExporter.IfcExportOptions;
import bimkit.IfcExporter.IfcProperty;
import bimkit.IfcWallPart.IfcPartGeometry;
import bimkit.core.Assembly;
import bimkit.core.Building;

/** Internal record for a hosted wall opening collected before entity emission. */
internal struct HostedOpeningRecord {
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

/** Shared mutable state and entity/GUID/material registries for a single IFC4 export run. */
internal class IfcExportContext {
  public final building:Building;
  public final options:IfcExportOptions;
  public final wallParts:Map<String, Array<IfcWallPart>>;
  public final ceilings:Map<String, IfcCeiling>;
  public final solidMeshes:Map<String, Array<IfcPartGeometry>>;
  public final joineryMeshes:Map<String, Array<IfcPartGeometry>>;
  public final elementProperties:Map<String, Array<IfcProperty>>;
  public final step:IfcStepWriter;

  public final productIds:Map<String, Int> = [];
  public final productPlacements:Map<String, Int> = [];
  public final rootIds:Map<String, String> = [];
  public final hostKinds:Map<String, String> = [];
  public final typeIds:Map<String, Int> = [];
  public final instancesByType:Map<String, Array<Int>> = [];
  public final materialIds:Map<String, Int> = [];
  public final layerSetIds:Map<String, Int> = [];
  public final layerSetProducts:Map<String, Array<Int>> = [];
  public final psetOwners:Array<{key:String, entityId:Int, properties:Array<IfcProperty>}> = [];
  public final usedGuids:Map<String, Bool> = [];
  public final hostedOpenings:Array<HostedOpeningRecord> = [];
  public final wallStorey:Map<String, String> = [];
  public final wallDepthById:Map<String, Float> = [];
  public final storeyContained:Map<String, Array<Int>> = [];
  public final storeySpaces:Map<String, Array<Int>> = [];
  public final storeyEntityIds:Array<Int> = [];

  public var ownerHistory:Int = 0;
  public var representationContext:Int = 0;
  public var projectUnits:Int = 0;
  public var projectEntity:Int = 0;
  public var siteEntity:Int = 0;
  public var buildingEntity:Int = 0;

  public function new(building:Building, options:IfcExportOptions) {
    this.building = building;
    this.options = options;
    this.wallParts = options.wallParts ?? [];
    this.ceilings = options.ceilings ?? [];
    this.solidMeshes = options.solidMeshes ?? [];
    this.joineryMeshes = options.joineryMeshes ?? [];
    this.elementProperties = options.elementProperties ?? [];
    this.step = IfcStepWriter();
  }

  public function sourceProps(id:String):Array<IfcProperty> {
    final props:Array<IfcProperty> = [IfcProperty("ifc.ArchKit.Source", Text(id))];
    final extras = elementProperties.get(id);
    if (extras != null) {
      for (p in extras) props.push(p);
    }
    return props;
  }

  public static function appendAssemblyProps(props:Array<IfcProperty>, assembly:Assembly):Void {
    props.push(IfcProperty("ifc.ArchKit.Assembly", Text(assembly.id)));
    for (i in 0...assembly.layers.length) {
      final layer = assembly.layers[i];
      props.push(IfcProperty("ifc.ArchKit.Layer" + i, Text(layer.material + " " + layer.thickness + " mm")));
    }
  }

  public function addPset(key:String, entityId:Int, properties:Array<IfcProperty>):Void {
    if (properties.length > 0) psetOwners.push({key: key, entityId: entityId, properties: properties});
  }

  public function registerProduct(sourceId:String, entity:Int, placement:Int, guid:String, kind:String):Void {
    productIds.set(sourceId, entity);
    if (placement != 0) productPlacements.set(sourceId, placement);
    rootIds.set(sourceId, guid);
    hostKinds.set(sourceId, kind);
  }

  public function addStoreyProduct(storeyId:String, entity:Int):Void {
    final list = storeyContained.get(storeyId);
    list?.push(entity);
  }

  public function addStoreySpace(storeyId:String, entity:Int):Void {
    final list = storeySpaces.get(storeyId);
    list?.push(entity);
  }

  public function hasParts(sourceId:String):Bool {
    final parts = wallParts.get(sourceId);
    return parts != null && parts.length > 0;
  }

  public function getOrAddMaterial(name:String):Int {
    final existing = materialIds.get(name);
    if (existing != null) return existing;
    final created = step.add("IFCMATERIAL", [IfcStepWriter.string(name), "$", "$"]);
    materialIds.set(name, created);
    return created;
  }

  public function recordAssemblyMaterial(assembly:Assembly, entity:Int):Void {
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
          IfcStepWriter.real(IfcStepWriter.toMeters(layer.thickness)),
          ".F.",
          IfcStepWriter.string(layer.id),
          "$",
          "$",
          "$"
        ]));
      }
      if (layerEntities.length == 0) return;
      final layerSet = step.add("IFCMATERIALLAYERSET", [
        IfcStepWriter.idList(layerEntities),
        IfcStepWriter.string(assembly.label),
        "$"
      ]);
      layerSetIds.set(key, layerSet);
    }
    final list = layerSetProducts.get(key);
    if (list == null) layerSetProducts.set(key, [entity]);
    else list.push(entity);
  }

  public function tagGuid(id:String):String {
    final seed = switch id {
      case ":project": "project";
      case ":site": "site";
      case "project", "site": "element:" + id;
      default: id;
    };
    return registerGuid(IfcStepWriter.ifcGuid("archkit:" + building.id + ":" + seed));
  }

  public function derivedGlobalId(key:String):String return registerGuid(IfcStepWriter.ifcGuid(building.id + "|"
    + key));

  public function registerGuid(value:String):String {
    if (!IfcStepWriter.validIfcGuid(value)) throw BimError("IFC GlobalId is not a valid compressed GUID: " + value);
    if (usedGuids.exists(value)) throw BimError("duplicate IFC GlobalId: " + value);
    usedGuids.set(value, true);
    return value;
  }
}
