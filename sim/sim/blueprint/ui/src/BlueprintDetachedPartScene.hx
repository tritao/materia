package materia.sim.blueprint.ui;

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
import materia.project.scene.SceneObjectData;

/**
 * The scene of a part that is open without being shown: the in-context face sketch draws on such a part, while the
 * viewport goes on showing the assembly. It keeps the part's extension slots and nothing else.
 */
class BlueprintDetachedPartScene implements CadPartSceneSurface {
  public final extensions:ExtensionMap = ExtensionMap();
  public final objectKinds:ObjectKindRegistry = ObjectKindRegistry();
  public var selectedId:String {
    get return "scene";
  }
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
  public var selectedCadEdgeIndex:Int {
    get return -1;
  }
  public var onSketchRefused:Null<(String) -> Void> = null;

  final sketches = SketchEditController(() -> {});
  var part:Null<HxonPartProject> = null;

  public function new() {}

  public function select(_id:String):Bool return false;
  public function treeSelectionKey():String return selectedId;
  public function isVisible(_id:String):Bool return false;
  public function sceneObject(_id:String):Null<SceneItemView> return null;
  public function sceneItems():Array<SceneItemView> return [];
  public function records():Array<SceneObjectData> return [];
  public function highlightObjects(ids:Null<Array<String>>):Void highlightedObjectsValue = ids;
  public function setDiagnosticHighlights(highlights:Null<Map<String, String>>):Void diagnosticHighlightsValue =
    highlights;
  public function replaceGeneratedGeometry(_data:Array<SceneObjectData>, _geometry:Map<String, GeometryData>):Void {}
  public function commonProperties(_id:String, _prefix:String,
      _kindProperties:Array<PropertyDescriptor>):Array<PropertyDescriptor> return [];

  public function attachPart(next:HxonPartProject):Void part = next;
  public function activePart():Null<HxonPartProject> return part;
  public function pickedFaceInfo():Null<{index:Int, pointMm:Null<Array<Float>>}> return null;
  public function partEdgeSelection():Array<Int> return [];
  public function showPartEdges(_id:String, _indices:Array<Int>):Void {}
  public function partFocusChanged():Void {}
  public function replacePartGeometry(_item:SceneObjectData, _meshes:Map<String, GeometryData>):Void {}
  public function createCadPart():Bool return false;
  public function canCreateSketch():Bool return false;
  public function createSketch():Bool return false;
  public function canCreateFaceSketch():Bool return false;
  public function createFaceSketch():Bool return false;
  public function canBeginSelectedSketchEdit():Bool return false;
  public function beginSelectedSketchEdit():Bool return false;
  public function canRepairSelectedSketchSupportFace():Bool return false;
  public function repairSelectedSketchSupportFace():Bool return false;
  public function canApplySelectedSketchEdit():Bool return false;
  public function applySelectedSketchEdit():Bool return false;
  public function cancelSelectedSketchEdit():Bool return false;
  public function hasActiveSketchEdit():Bool return false;
  public function sketchControllerRef():SketchEditController return sketches;
  public function sketchRevision():Int return 0;
  public function sketchKey(_name:String):Bool return false;
  public function sketchInput(_name:String):Bool return false;
  public function sketchCommand(_name:String, _argument:String = ""):Bool return false;
  public function sketchSelectConstraint(_id:String, _additive:Bool = false):Bool return false;
  public function previewPattern(_group:String, _command:String, _key:String, _text:Null<String>):Void {}

  public function drawingPartKey():Null<String> return null;
  public function drawingPartExtract():Result<Null<DrawingPartInput>, String> return Ok(null);
  public function drawingSelectedCadKey():Null<String> return null;
  public function drawingSelectedCadExtract():Null<DrawingPartInput> return null;
  public function visualRevisionValue():Int return 0;
  public function selectionRevisionValue():Int return 0;
  public function activeSheetFlatOverlay():Null<SheetFlatOverlayData> return null;
}
