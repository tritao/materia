package materia.cad.parametric;

import materia.assembly.AssemblyDefinition.AssemblyVector;

/** Typed `@:wire` payloads for CadKit's solid, sketch, and placement feature codecs. */
@:wire typedef SolidPlaneRecord = {
  @:id(1) var origin:AssemblyVector;
  @:id(2) var xDirection:AssemblyVector;
  @:id(3) var normal:AssemblyVector;
}

@:wire typedef SolidElementRefRecord = {
  @:id(1) var document:String;
  @:id(2) var element:String;
}

@:wire typedef SolidPickRecord = {
  @:id(1) var name:String;
  @:id(2) var geometry:String;
}

@:wire typedef SolidSelectionRecord = {
  @:id(1) var kind:String;
  @:id(2) var geometry:String;
  @:id(3) var parallel:Null<AssemblyVector>;
  @:id(4) var position:String;
  @:id(5) var axis:AssemblyVector;
  @:id(6) var expectedCount:Int;
  @:id(7) var tolerance:Float;
  @:id(8) var elementName:Null<String>;
  @:id(9) var picks:Null<Array<SolidPickRecord>>;
}

@:wire typedef SolidFingerprintRecord = {
  @:id(1) var surface:String;
  @:id(2) var curve:String;
  @:id(3) var x:Float;
  @:id(4) var y:Float;
  @:id(5) var z:Float;
  @:id(6) var dx:Float;
  @:id(7) var dy:Float;
  @:id(8) var dz:Float;
  @:id(9) var measure:Float;
  @:id(10) var anchor:Null<String>;
  @:id(11) var name:Null<String>;
  @:id(12) var naming:Null<Int>;
}

@:wire typedef SketchRecord = {
  @:id(1) var profile:String;
  @:id(2) var width:Float;
  @:id(3) var height:Float;
  @:id(4) var plane:SolidPlaneRecord;
  @:id(5) var radius:Null<Float>;
}

@:wire typedef DatumSketchRecord = {
  @:id(1) var profile:String;
  @:id(2) var width:Float;
  @:id(3) var height:Float;
  @:id(4) var offset:Float;
  @:id(5) var datum:SolidElementRefRecord;
}

@:wire typedef LevelExtrudeRecord = {
  @:id(1) var source:Int;
  @:id(2) var base:SolidElementRefRecord;
  @:id(3) var top:SolidElementRefRecord;
  @:id(4) var baseOffset:Float;
  @:id(5) var topOffset:Float;
}

@:wire typedef LevelBoxRecord = {
  @:id(1) var width:Float;
  @:id(2) var depth:Float;
  @:id(3) var base:SolidElementRefRecord;
  @:id(4) var top:SolidElementRefRecord;
  @:id(5) var baseOffset:Float;
  @:id(6) var topOffset:Float;
}

@:wire typedef ImportedStepRecord = {
  @:id(1) var stepText:String;
}

@:wire typedef PinnedAssetRecord = {
  @:id(1) var library:String;
  @:id(2) var sha256:String;
  @:id(3) var solids:Int;
}

@:wire typedef FaceRecord = {
  @:id(1) var source:Int;
  @:id(2) var index:Int;
  @:id(3) var fingerprint:Null<SolidFingerprintRecord>;
}

@:wire typedef ExtrudeRecord = {
  @:id(1) var source:Int;
  @:id(2) var x:Float;
  @:id(3) var y:Float;
  @:id(4) var z:Float;
  @:id(5) var amount:Null<Float>;
  @:id(6) var reversed:Bool;
  @:id(7) var symmetric:Bool;
}

@:wire typedef PocketRecord = {
  @:id(1) var target:Int;
  @:id(2) var profile:Int;
  @:id(3) var mode:String;
  @:id(4) var depth:Float;
}

@:wire typedef RevolveRecord = {
  @:id(1) var source:Int;
  @:id(2) var originX:Float;
  @:id(3) var originY:Float;
  @:id(4) var originZ:Float;
  @:id(5) var axisX:Float;
  @:id(6) var axisY:Float;
  @:id(7) var axisZ:Float;
  @:id(8) var angle:Float;
}

@:wire typedef EdgeFinishRecord = {
  @:id(1) var source:Int;
  @:id(2) var size:Float;
  @:id(3) var selection:Null<SolidSelectionRecord>;
  @:id(4) var edges:Null<Array<SolidFingerprintRecord>>;
}

@:wire typedef RadiusStopRecord = {
  @:id(1) var u:Float;
  @:id(2) var radius:Float;
}

/** A `SolidEdit`: `kind` says which of the fields after it apply. */
@:wire typedef SolidEditRecord = {
  @:id(1) var source:Int;
  @:id(2) var kind:String;
  @:id(3) var faces:Null<Array<String>>;
  @:id(4) var madeBy:Null<String>;
  @:id(5) var selector:Null<String>;
  @:id(6) var radius:Null<Float>;
  @:id(7) var distance:Null<Float>;
  @:id(8) var law:Null<Array<RadiusStopRecord>>;
  @:id(9) var selection:Null<SolidSelectionRecord>;
}

@:wire typedef RotationRecord = {
  @:id(1) var source:Int;
  @:id(2) var pivot:AssemblyVector;
  @:id(3) var axis:AssemblyVector;
  @:id(4) var angle:Float;
}

@:wire typedef MirrorRecord = {
  @:id(1) var source:Int;
  @:id(2) var planeOrigin:AssemblyVector;
  @:id(3) var planeNormal:AssemblyVector;
  @:id(4) var mode:String;
}

@:wire typedef BooleanRecord = {
  @:id(1) var first:Int;
  @:id(2) var second:Int;
  @:id(3) var operation:String;
}

@:wire typedef DefinitionOutputRecord = {
  @:id(1) var instance:SolidElementRefRecord;
  @:id(2) var output:String;
}

@:wire typedef ToolCollectionRecord = {
  @:id(1) var tools:Array<Int>;
  @:id(2) var labels:Array<String>;
}

@:wire typedef SketchSolverSettingsRecord = {
  @:id(1) var tolerance:Float;
  @:id(2) var rankTolerance:Float;
  @:id(3) var maxIterations:Int;
  @:id(4) var initialDamping:Float;
}

@:wire typedef SketchPointRecord = {
  @:id(1) var id:String;
  @:id(2) var x:Float;
  @:id(3) var y:Float;
}

@:wire typedef SketchEntityRecord = {
  @:id(1) var id:String;
  @:id(2) var kind:String;
  @:id(3) var first:String;
  @:id(4) var second:Null<String>;
  @:id(5) var third:Null<String>;
  @:id(6) var fourth:Null<String>;
  @:id(7) var radius:Float;
  @:id(8) var clockwise:Bool;
  @:id(9) var construction:Bool;
  @:id(10) var controls:Null<Array<String>>;
  @:id(11) var degree:Int;
}

@:wire typedef SketchConstraintRecord = {
  @:id(1) var id:String;
  @:id(2) var kind:String;
  @:id(3) var first:String;
  @:id(4) var second:Null<String>;
  @:id(5) var third:Null<String>;
  @:id(6) var value:Float;
  @:id(7) var reference:Bool;
  @:id(8) var inactive:Bool;
}

@:wire typedef SketchExternalRecord = {
  @:id(1) var id:String;
  @:id(2) var kind:String;
  @:id(3) var shape:String;
  @:id(4) var source:Null<Int>;
  @:id(5) var mode:String;
  @:id(6) var axis:Int;
  @:id(7) var fingerprint:Null<SolidFingerprintRecord>;
  @:id(8) var group:String;
}

@:wire typedef SketchPatternRecord = {
  @:id(1) var id:String;
  @:id(2) var count:Int;
  @:id(3) var members:Array<String>;
  @:id(4) var links:Array<String>;
  @:id(5) var helpers:Null<Array<String>>;
}

@:wire typedef ConstrainedSketchRecord = {
  @:id(1) var units:String;
  @:id(2) var plane:SolidPlaneRecord;
  @:id(3) var settings:SketchSolverSettingsRecord;
  @:id(4) var points:Array<SketchPointRecord>;
  @:id(5) var entities:Array<SketchEntityRecord>;
  @:id(6) var constraints:Array<SketchConstraintRecord>;
  @:id(7) var support:Null<Int>;
  @:id(8) var supportSelection:Null<SolidSelectionRecord>;
  @:id(9) var supportFaceFingerprint:Null<SolidFingerprintRecord>;
  @:id(10) var supportXDirection:Null<AssemblyVector>;
  @:id(11) var supportOffset:Float;
  @:id(12) var supportFlipped:Bool;
  @:id(13) var regions:Null<Array<String>>;
  @:id(14) var externals:Null<Array<SketchExternalRecord>>;
  @:id(15) var patterns:Null<Array<SketchPatternRecord>>;
  @:id(16) var openPath:Null<Bool>;
}
