package cadkit.drawing;

import cadkit.sheetmetal.Segment;
import spatialkit.Vec2;

/** Exact planar curves and upright annotations, in millimetres. */
enum DrawingEntity {
  Curve(layer:DrawingLayer, segment:Segment);
  Label(layer:DrawingLayer, position:Vec2, height:Float, value:String);
}
