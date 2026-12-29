import app.core.editor.ObjectKindRegistry;
import app.core.ui.SceneSurface.SceneItemView;
import app.core.workbench.ExtensionSlots.ExtensionMap;
import materia.cad.ui.HxonPartProject;
import materia.cad.ui.HxonPartProject.CadPartSceneSurface;
import materia.cad.ui.MechanicalDrawingSession.DrawingPartInput;
import materia.cad.ui.SheetBendOverlayLayer.SheetFlatOverlayData;
import materia.cad.ui.SketchEditController;
import haxeon.ui.properties.PropertyDescriptor;
import nativekit.scene.GeometryData;
import NativeKitScene.NksceneVertexSemantic;
import materia.project.scene.SceneObjectData;

/** A headless part scene: it holds one face pick and the last mesh it was given, and ignores everything else. */
class StubPartScene implements CadPartSceneSurface {
  public final extensions:ExtensionMap = ExtensionMap();
  public final objectKinds:ObjectKindRegistry = ObjectKindRegistry();
  public var highlightedObjects:Null<Array<String>> {
    get return highlightedObjectsValue;
  }
  var highlightedObjectsValue:Null<Array<String>> = null;
  public var diagnosticHighlights:Null<Map<String, String>> {
    get return diagnosticHighlightsValue;
  }
  var diagnosticHighlightsValue:Null<Map<String, String>> = null;
  public var partEdgeSegments:Null<Array<Array<Float>>> {
    get return partEdgeSegmentsValue;
  }
  var partEdgeSegmentsValue:Null<Array<Array<Float>>> = null;
  public var onSketchRefused:Null<(String) -> Void> = null;
  public var selectedId:String {
    get return objectId;
  }
  public var selectedCadEdgeIndex:Int {
    get return -1;
  }
  final controller:SketchEditController = SketchEditController(() -> {});
  var part:Null<HxonPartProject> = null;
  var face:Int = -1;
  var pointMm:Null<Array<Float>> = null;
  var mesh:Null<GeometryData> = null;

  public function new(final objectId:String) {}

  /** Pick face `index`, at a point from the middle of the solid when the tool needs one. */
  public function pick(index:Int, ?pointMm:Array<Float>):Void {
    face = index;
    this.pointMm = pointMm;
  }

  /** Volume enclosed by the mesh on show; scene coordinates are metres. */
  public function meshVolumeMm3():Float {
    final shown = mesh ?? throw Exception("The scene shows no mesh");
    final positions = shown.stream(NksceneVertexSemantic.Position) ?? throw Exception("The mesh has no positions");
    function at(corner:Int, axis:Int):Float
      return positions.bytes.getFloat(shown.indexAt(corner) * positions.stride + axis * 4) * 1000.0;
    var six = 0.0;
    for (triangle in 0...shown.triangleCount()) {
      final a = triangle * 3;
      final b = a + 1;
      final c = a + 2;
      six += at(a, 0) * (at(b, 1) * at(c, 2) - at(b, 2) * at(c, 1))
        + at(a, 1) * (at(b, 2) * at(c, 0) - at(b, 0) * at(c, 2))
        + at(a, 2) * (at(b, 0) * at(c, 1) - at(b, 1) * at(c, 0));
    }
    return six / 6.0;
  }

  public function attachPart(part:HxonPartProject):Void this.part = part;
  public function activePart():Null<HxonPartProject> return part;
  public function pickedFaceInfo():Null<{index:Int, pointMm:Null<Array<Float>>}>
    return face < 0 ? null : {index: face, pointMm: pointMm};
  public function replacePartGeometry(item:SceneObjectData, meshes:Map<String, GeometryData>):Void
    mesh = meshes.get(item.meshSnapshot ?? "");
  public function canCreateFaceSketch():Bool return part?.flatFacePicked == true;
  public function sketchControllerRef():SketchEditController return controller;

  public function select(_id:String):Bool return false;
  public function treeSelectionKey():String return objectId;
  public function isVisible(_id:String):Bool return true;
  public function sceneObject(_id:String):Null<SceneItemView> return null;
  public function sceneItems():Array<SceneItemView> return [];
  public function records():Array<SceneObjectData> return [];
  public function highlightObjects(_ids:Null<Array<String>>):Void {}
  public function setDiagnosticHighlights(_highlights:Null<Map<String, String>>):Void {}
  public function replaceGeneratedGeometry(_data:Array<SceneObjectData>, _geometry:Map<String, GeometryData>):Void {}
  public function commonProperties(_id:String, _prefix:String,
      kindProperties:Array<PropertyDescriptor>):Array<PropertyDescriptor> return kindProperties;
  public function drawingPartKey():Null<String> return null;
  public function drawingPartExtract():Result<Null<DrawingPartInput>, String> return Ok(null);
  public function drawingSelectedCadKey():Null<String> return null;
  public function drawingSelectedCadExtract():Null<DrawingPartInput> return null;
  public function visualRevisionValue():Int return 0;
  public function selectionRevisionValue():Int return 0;
  public function activeSheetFlatOverlay():Null<SheetFlatOverlayData> return null;
  public function partEdgeSelection():Array<Int> return [];
  public function showPartEdges(_id:String, _indices:Array<Int>):Void {}
  public function partFocusChanged():Void {}
  public function createCadPart():Bool return false;
  public function canCreateSketch():Bool return false;
  public function createSketch():Bool return false;
  public function createFaceSketch():Bool return false;
  public function canBeginSelectedSketchEdit():Bool return false;
  public function beginSelectedSketchEdit():Bool return false;
  public function canRepairSelectedSketchSupportFace():Bool return false;
  public function repairSelectedSketchSupportFace():Bool return false;
  public function canApplySelectedSketchEdit():Bool return false;
  public function applySelectedSketchEdit():Bool return false;
  public function cancelSelectedSketchEdit():Bool return false;
  public function hasActiveSketchEdit():Bool return false;
  public function sketchRevision():Int return 0;
  public function sketchKey(_name:String):Bool return false;
  public function sketchInput(_name:String):Bool return false;
  public function sketchCommand(_name:String, _argument:String = ""):Bool return false;
  public function sketchSelectConstraint(_id:String, _additive:Bool = false):Bool return false;
  public function previewPattern(_group:String, _command:String, _key:String, _text:Null<String>):Void {}
}
