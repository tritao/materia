package materia.cad.scene;

import materia.cad.Shape;
import materia.cad.parametric.Document;
import materia.cad.parametric.TopologyFingerprint;
import nativekit.scene.GeometryData;

/** Modeling-family adapter used by the editor's long-lived CAD document session. */
interface CadSessionModel {
  public function getDocument():Document;
  public function encode():String;
  public function close():Void;
  /** Tessellate an owning result; preview requests the cheaper first-pass mesh. */
  public function geometryFor(source:Shape, ?preview:Bool):GeometryData;
  public function collisionBoundsFor(source:Shape):CadCollisionBounds;
  public function tessellationSeconds():Float;
  public function geometryConversionSeconds():Float;
  public function sceneDimensions():CadModelDimensions;
  public function setSceneDimensions(width:Float, height:Float, depth:Float):Void;
  public function featureNames():Array<String>;
  public function faceFingerprint(index:Int):TopologyFingerprint;
  public function remapFace(fingerprint:TopologyFingerprint):Int;
  public function exportStep(path:String):Void;
}
