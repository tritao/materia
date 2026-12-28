package bimkit.ui;

import app.core.workbench.ExtensionSlots.ExtensionKey;
import bimkit.IfcReader;
import bimkit.IfcReader.IfcDocument;
import bimkit.IfcReader.IfcElementInfo;
import bimkit.IfcReader.IfcSpatialInfo;
import bimkit.IfcReader.IfcValidationIssue;
import projectkit.scene.SceneObjectData;
import std.Observable;

/** Read-only inspection session of one parsed `.ifc` document: its model, diagnostics and selected entity. */
class IfcSession implements Observable {
  /** Document session extension slot key storing the open IFC document. */
  public static final DOC_KEY = ExtensionKey<IfcSession>("bim.ifc", raw -> raw as? IfcSession);

  /** Prefix of the hierarchy and scene keys of STEP entities, as in `ifc:#123`. */
  public static inline final KEY_PREFIX = "ifc:#";

  public final diagnostics:Array<IfcValidationIssue>;
  public final errorCount:Int;
  public final warningCount:Int;
  public final propertySetCount:Int;
  public final quantitySetCount:Int;
  /** STEP `#id` of the entity shown in the inspector. */
  public private(set) var selectedEntityId:Null<Int> = null;
  /** Name of the storey that is selected or that holds the selected element. */
  public private(set) var selectedStorey:Null<String> = null;

  final spatialById:Map<Int, IfcSpatialInfo> = [];
  /** The scene selection last followed, so that one made in the inspector is kept until the scene's changes. */
  @:unobservable var followedKey:String = "";

  function new(public final document:IfcDocument, public final path:Null<String>, public final fileSizeBytes:Int) {
    diagnostics = document.validate();
    errorCount = diagnostics.count(issue -> issue.severity == Error);
    warningCount = diagnostics.length - errorCount;
    propertySetCount = document.entitiesOfType("IFCPROPERTYSET").length;
    quantitySetCount = document.entitiesOfType("IFCELEMENTQUANTITY").length;
    for (node in spatialNodes()) spatialById.set(node.entityId, node);
  }

  /** Parses STEP text. Text that is not a STEP file is an error; an invalid model opens with diagnostics. */
  public static function fromSource(source:String, ?path:String):Result<IfcSession, String> {
    return switch IfcReader.parse(source) {
      case Ok(document): Ok(IfcSession(document, path, source.byteLength()));
      case Err(problem): Err(problem.message);
    };
  }

  public static function keyOf(entityId:Int):String return KEY_PREFIX + entityId;

  /** The STEP `#id` in a key made by `keyOf`; null for any other key. */
  public static function entityIdOf(key:String):Null<Int> {
    if (!key.startsWith(KEY_PREFIX)) return null;
    return switch Int.parse(key.removePrefix(KEY_PREFIX)) {
      case Ok(id): id;
      case Err(_): null;
    };
  }

  /** The project, sites, buildings and storeys, outermost first. */
  public function spatialNodes():Array<IfcSpatialInfo> {
    final project = document.project;
    final roots:Array<IfcSpatialInfo> = project == null ? [] : [project];
    return roots.concat(document.sites).concat(document.buildings).concat(document.storeys);
  }

  public function spatialNode(entityId:Int):Null<IfcSpatialInfo> return spatialById.get(entityId);

  /** Selects the entity `#entityId`; returns false when the document has none. */
  public function selectEntity(entityId:Int):Bool {
    if (document.getEntity(entityId) == null) return false;
    selectedEntityId = entityId;
    final node = spatialNode(entityId);
    selectedStorey = if (node == null) document.elementById(entityId)?.storeyName
      else if (node.entityType == "IFCBUILDINGSTOREY") node.name
      else null;
    return true;
  }

  /** Follows a change of the scene's selection. Keys of rows that are not entities keep the selected entity. */
  public function followSelection(key:String):Void {
    if (key == followedKey) return;
    followedKey = key;
    final id = entityIdOf(key);
    if (id != null) _ = selectEntity(id);
  }

  /** Short description for the status bar, such as "IFC4 · 2 storeys · 136 elements". */
  public function summary():String {
    final storeys = document.storeys.length;
    final elements = document.elements.length;
    return schemaLabel() + " · " + storeys + (storeys == 1 ? " storey" : " storeys") + " · " + elements
      + (elements == 1 ? " element" : " elements");
  }

  public function schemaLabel():String {
    final schema = document.schema();
    return schema == "" ? "Unknown schema" : schema;
  }

  /**
   * One hidden scene object for each spatial node and element. The scene selects only its own objects, so these let the
   * hierarchy's rows be selected. They hold no IFC geometry.
   */
  public function selectionRecords():Array<SceneObjectData> {
    final records = [for (node in spatialNodes()) selectionRecord(node.entityId, spatialLabel(node))];
    for (element in document.elements) records.push(selectionRecord(element.entityId, elementLabel(element)));
    return records;
  }

  static function selectionRecord(entityId:Int, label:String):SceneObjectData
    return SceneObjectData {
      id = keyOf(entityId),
      label,
      type = "rectangle",
      width = 0.001,
      height = 0.001,
      depth = 0.001,
      red = 0.5,
      green = 0.5,
      blue = 0.5,
      visible = false
    };

  public static function spatialLabel(node:IfcSpatialInfo):String {
    if (node.name != "") return node.name;
    final longName = node.longName ?? "";
    return longName != "" ? longName : typeLabel(node.entityType) + " #" + node.entityId;
  }

  public static function elementLabel(element:IfcElementInfo):String
    return element.name != "" ? element.name : typeLabel(element.entityType) + " #" + element.entityId;

  /** The IFC schema's spelling of an upper-case STEP type name; unlisted types keep the STEP spelling. */
  public static function typeLabel(entityType:String):String return switch entityType {
    case "IFCPROJECT": "IfcProject";
    case "IFCSITE": "IfcSite";
    case "IFCBUILDING": "IfcBuilding";
    case "IFCBUILDINGSTOREY": "IfcBuildingStorey";
    case "IFCSPACE": "IfcSpace";
    case "IFCWALL": "IfcWall";
    case "IFCWALLSTANDARDCASE": "IfcWallStandardCase";
    case "IFCDOOR": "IfcDoor";
    case "IFCWINDOW": "IfcWindow";
    case "IFCOPENINGELEMENT": "IfcOpeningElement";
    case "IFCSLAB": "IfcSlab";
    case "IFCROOF": "IfcRoof";
    case "IFCSTAIR": "IfcStair";
    case "IFCSTAIRFLIGHT": "IfcStairFlight";
    case "IFCMEMBER": "IfcMember";
    case "IFCBEAM": "IfcBeam";
    case "IFCCOLUMN": "IfcColumn";
    case "IFCPLATE": "IfcPlate";
    case "IFCPIPESEGMENT": "IfcPipeSegment";
    case "IFCDUCTSEGMENT": "IfcDuctSegment";
    case "IFCCABLECARRIERSEGMENT": "IfcCableCarrierSegment";
    case "IFCFURNISHINGELEMENT": "IfcFurnishingElement";
    case "IFCFURNITURE": "IfcFurniture";
    case "IFCMECHANICALFASTENER": "IfcMechanicalFastener";
    case "IFCBUILDINGELEMENTPART": "IfcBuildingElementPart";
    case "IFCCOVERING": "IfcCovering";
    case "IFCFOOTING": "IfcFooting";
    default: entityType;
  };
}
