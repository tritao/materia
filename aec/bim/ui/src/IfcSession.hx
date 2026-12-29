package materia.bim.ui;

import NativeKitScene;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.bim.IfcReader;
import materia.bim.IfcReader.IfcDocument;
import materia.bim.IfcReader.IfcElementInfo;
import materia.bim.IfcReader.IfcSpatialInfo;
import materia.bim.IfcReader.IfcValidationIssue;
import materia.bim.IfcReaderGeometry;
import materia.bim.IfcReaderGeometry.IfcTriangleMesh;
import materia.cad.scene.CadSceneGeometry;
import materia.cad.scene.CadSceneGeometry.CenteredSceneMesh;
import materia.project.Appearance.Appearances;
import nativekit.scene.GeometryData;
import materia.project.scene.SceneObjectData;
import std.Observable;
import std.bytes.Bytes;
import std.crypto.Sha256;

/** Read-only inspection session of one parsed `.ifc` document: its model, diagnostics and selected entity. */
class IfcSession implements Observable {
  /** Document session extension slot key storing the open IFC document. */
  public static final DOC_KEY = ExtensionKey<IfcSession>("bim.ifc", raw -> raw as? IfcSession);

  /** Prefix of the hierarchy and scene keys of STEP entities, as in `ifc:#123`. */
  public static inline final KEY_PREFIX = "ifc:#";

  /** The scene takes opacity only from a library material, and this is the clear one. */
  static inline final TRANSLUCENT_FINISH = "polycarbonate";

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
   * Scene objects of the document: the mesh of each element that has geometry, and a hidden object for each other
   * element and spatial node. The scene selects only its own objects, so the hidden ones let the hierarchy's rows be
   * selected. Elements of the same shape share a mesh.
   */
  public function prepareScene():{records:Array<SceneObjectData>, meshes:Map<String, GeometryData>} {
    final records = [for (node in spatialNodes()) selectionRecord(node.entityId, spatialLabel(node))];
    final meshes = Map<String, GeometryData>();
    final shapes = [for (mesh in IfcReaderGeometry.extract(document).meshes) mesh.entityId => mesh];
    for (element in document.elements) {
      final shape = shapes.get(element.entityId);
      final item = shape == null ? null : sceneMesh(shape, meshes);
      if (shape == null || item == null) {
        records.push(selectionRecord(element.entityId, elementLabel(element)));
        continue;
      }
      final record = CadSceneGeometry.tintedMeshRecord(keyOf(element.entityId), elementLabel(element), item,
        shape.colorHex, true, 1.0);
      if (shape.opacity < 1) record.appearance = Appearances.forMaterial(TRANSLUCENT_FINISH);
      records.push(record);
    }
    return {records: records, meshes: meshes};
  }

  /**
   * Flat-shaded mesh around its own centre, in metres. A mesh already in `meshes` is used again. Null when no triangle
   * has an area.
   */
  static function sceneMesh(source:IfcTriangleMesh, meshes:Map<String, GeometryData>):Null<CenteredSceneMesh> {
    final low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (i in 0...source.positions.length) {
      low[i % 3] = Math.min(low[i % 3], source.positions[i]);
      high[i % 3] = Math.max(high[i % 3], source.positions[i]);
    }
    final center = [for (axis in 0...3)(low[axis] + high[axis]) * 0.5];
    final size = [for (axis in 0...3) Math.max(high[axis] - low[axis], CadSceneGeometry.MIN_SCENE_SIZE)];

    final positions = Bytes.alloc(source.indices.length * 12);
    final normals = Bytes.alloc(source.indices.length * 12);
    var count = 0;
    for (t in 0...(source.indices.length / 3).toInt()) {
      // Rounding to a micrometre makes the bytes of equal shapes equal, wherever they are placed; adding zero drops the sign of -0.
      final p = [for (corner in 0...3) for (axis in 0...3)
        Math.fround((source.positions[source.indices[t * 3 + corner] * 3 + axis] - center[axis]) * 1.0e6) / 1.0e6
        + 0.0];
      final u = [for (axis in 0...3) p[3 + axis] - p[axis]];
      final v = [for (axis in 0...3) p[6 + axis] - p[axis]];
      final nx = u[1] * v[2] - u[2] * v[1];
      final ny = u[2] * v[0] - u[0] * v[2];
      final nz = u[0] * v[1] - u[1] * v[0];
      final length = Math.sqrt(nx * nx + ny * ny + nz * nz);
      if (!(length > 0)) continue;
      for (corner in 0...3) {
        final offset = count * 12;
        for (axis in 0...3) positions.setFloat(offset + axis * 4, p[corner * 3 + axis]);
        normals.setFloat(offset, nx / length);
        normals.setFloat(offset + 4, ny / length);
        normals.setFloat(offset + 8, nz / length);
        count++;
      }
    }
    if (count == 0) return null;

    final used = positions.sub(0, count * 12);
    final key = "ifc-mesh:" + Sha256.digest(used).toHex();
    var mesh = meshes.get(key);
    if (mesh == null) {
      final indices = Bytes.alloc(count * 4);
      for (i in 0...count) indices.setInt32(i * 4, i);
      mesh = GeometryData();
      mesh.addStream(NksceneVertexSemantic.Position, NksceneVertexFormat.Float32x3, used, count, 12);
      mesh.addStream(NksceneVertexSemantic.Normal, NksceneVertexFormat.Float32x3, normals.sub(0, count * 12), count,
        12);
      mesh.setIndexBuffer(indices, count);
      mesh.setBounds(-size[0] * 0.5, -size[1] * 0.5, -size[2] * 0.5, size[0] * 0.5, size[1] * 0.5, size[2] * 0.5);
      meshes.set(key, mesh);
    }
    return {key: key, mesh: mesh, center: center, size: size};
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
