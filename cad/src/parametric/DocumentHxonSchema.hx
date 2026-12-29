package materia.cad.parametric;

import materia.spatial.Millimetres;
import materia.spatial.Radians;
import std.document.Block;
import std.document.ImportResolver;
import std.expression.Context;
import std.json.JsonValue;
import std.schema.Binding;
import std.schema.BlockHeader;
import std.schema.Hxon;
import std.schema.HxonDocument;
import std.schema.HxonPath;
import std.schema.HxonSession;
import std.schema.Schema;

struct HxonPartParam {
  public final header:BlockHeader;
  public final value:Null<JsonValue>;
  public final number:Null<Float>;
  public final description:Null<String>;
  public final export:Bool;
  public final min:Null<Float>;
  public final max:Null<Float>;
  public final choices:Null<Array<String>>;
}

struct HxonPartDatumPlane {
  public final header:BlockHeader;
  public final mode:String;
  public final base:String;
  public final from:Null<String>;
  public final support:Null<String>;
  public final face_axis:Null<Array<Float>>;
  public final face_position:String;
  public final face_name:Null<String>;
  public final offset:Millimetres;
  public final second_offset:Null<Millimetres>;
  public final angle:Radians;
  public final axis:Null<Array<Float>>;
  public final origin:Null<Array<Float>>;
  public final x_point:Null<Array<Float>>;
  public final y_point:Null<Array<Float>>;
  public final flipped:Bool;
  public final active:Bool;
}

struct HxonPartDatumAxis {
  public final header:BlockHeader;
  public final origin_x:Millimetres;
  public final origin_y:Millimetres;
  public final origin_z:Millimetres;
  public final direction:Array<Float>;
  public final active:Bool;
}

struct HxonPartImport {
  public final header:BlockHeader;
  public final asset:String;
  public final sha256:String;
  public final format:String;
  public final origin:Array<Float>;
  public final axis:Null<Array<Float>>;
  public final x_axis:Null<Array<Float>>;
  public final scale:Float;
  public final solid:Int;
  public final body:Null<String>;
  public final material:Null<String>;
  public final export:Null<Bool>;
  public final active:Bool;
}

struct HxonPartSketchCutout {
  public final header:BlockHeader;
  public final profile:String;
  public final width:Null<Millimetres>;
  public final height:Null<Millimetres>;
  public final length:Null<Millimetres>;
  public final radius:Null<Millimetres>;
  public final diameter:Null<Millimetres>;
  public final x1:Null<Millimetres>;
  public final y1:Null<Millimetres>;
  public final x2:Null<Millimetres>;
  public final y2:Null<Millimetres>;
  public final center_to_center:Bool;
  public final sides:Null<Int>;
  public final across_flats:Null<Millimetres>;
  public final inscribed:Null<Bool>;
  public final circumscribed:Null<Bool>;
  public final rx:Null<Millimetres>;
  public final ry:Null<Millimetres>;
  public final major_radius:Null<Millimetres>;
  public final minor_radius:Null<Millimetres>;
  public final angle:Radians;
  public final x:Millimetres;
  public final y:Millimetres;
  public final active:Bool;
}

struct HxonPartSketch {
  public final header:BlockHeader;
  public final profile:String;
  public final width:Null<Millimetres>;
  public final height:Null<Millimetres>;
  public final length:Null<Millimetres>;
  public final radius:Null<Millimetres>;
  public final diameter:Null<Millimetres>;
  public final x1:Null<Millimetres>;
  public final y1:Null<Millimetres>;
  public final x2:Null<Millimetres>;
  public final y2:Null<Millimetres>;
  public final center_to_center:Bool;
  public final sides:Null<Int>;
  public final across_flats:Null<Millimetres>;
  public final inscribed:Null<Bool>;
  public final circumscribed:Null<Bool>;
  public final rx:Null<Millimetres>;
  public final ry:Null<Millimetres>;
  public final major_radius:Null<Millimetres>;
  public final minor_radius:Null<Millimetres>;
  public final angle:Radians;
  public final plane:String;
  public final datum_plane:Null<String>;
  public final x:Millimetres;
  public final y:Millimetres;
  public final z:Millimetres;
  public final active:Bool;
  public final cutout:Array<HxonPartSketchCutout>;
}

struct HxonPartProjectEdge {
  public final header:BlockHeader;
  public final source:String;
  public final edge_geometry:Null<String>;
  public final edge_name:Null<String>;
  public final edge_parallel:Null<Array<Float>>;
  public final edge_position:Null<String>;
  public final edge_axis:Null<Array<Float>>;
}

struct HxonPartPoint {
  public final header:BlockHeader;
  public final x:Millimetres;
  public final y:Millimetres;
}

struct HxonPartLine {
  public final header:BlockHeader;
  public final construction:Bool;
  public final start:String;
  public final end:String;
}

struct HxonPartArc {
  public final header:BlockHeader;
  public final construction:Bool;
  public final center:String;
  public final start:String;
  public final end:String;
  public final clockwise:Bool;
}

struct HxonPartCircle {
  public final header:BlockHeader;
  public final construction:Bool;
  public final center:String;
  public final radius:Millimetres;
}

struct HxonPartEllipse {
  public final header:BlockHeader;
  public final construction:Bool;
  public final center:String;
  public final major_end:String;
  public final minor_radius:Millimetres;
}

struct HxonPartEllipseArc {
  public final header:BlockHeader;
  public final construction:Bool;
  public final center:String;
  public final major_end:String;
  public final minor_radius:Millimetres;
  public final start:String;
  public final end:String;
  public final clockwise:Bool;
}

struct HxonPartSpline {
  public final header:BlockHeader;
  public final construction:Bool;
  public final controls:Array<String>;
  public final degree:Int;
}

struct HxonPartConic {
  public final header:BlockHeader;
  public final construction:Bool;
  public final start:String;
  public final apex:String;
  public final end:String;
  public final rho:Float;
}

struct HxonPartFixed {
  public final header:BlockHeader;
  public final point:String;
}

struct HxonPartHorizontal {
  public final header:BlockHeader;
  public final line:String;
}

struct HxonPartVertical {
  public final header:BlockHeader;
  public final line:String;
}

struct HxonPartDistance {
  public final header:BlockHeader;
  public final reference:Bool;
  public final start:String;
  public final end:String;
  public final length:Millimetres;
}

struct HxonPartRadius {
  public final header:BlockHeader;
  public final reference:Bool;
  public final entity:String;
  public final length:Millimetres;
}

struct HxonPartParallel {
  public final header:BlockHeader;
  public final first:String;
  public final second:String;
}

struct HxonPartPerpendicular {
  public final header:BlockHeader;
  public final first:String;
  public final second:String;
}

struct HxonPartEqual {
  public final header:BlockHeader;
  public final first:String;
  public final second:String;
}

struct HxonPartTangent {
  public final header:BlockHeader;
  public final first:String;
  public final second:String;
}

struct HxonPartCoincident {
  public final header:BlockHeader;
  public final first:String;
  public final second:String;
}

struct HxonPartMidpoint {
  public final header:BlockHeader;
  public final point:String;
  public final line:String;
}

struct HxonPartPointOn {
  public final header:BlockHeader;
  public final point:String;
  public final entity:String;
}

struct HxonPartHorizontalDistance {
  public final header:BlockHeader;
  public final reference:Bool;
  public final start:String;
  public final end:String;
  public final length:Millimetres;
}

struct HxonPartVerticalDistance {
  public final header:BlockHeader;
  public final reference:Bool;
  public final start:String;
  public final end:String;
  public final length:Millimetres;
}

struct HxonPartLineDistance {
  public final header:BlockHeader;
  public final reference:Bool;
  public final point:String;
  public final line:String;
  public final length:Millimetres;
}

struct HxonPartDiameter {
  public final header:BlockHeader;
  public final reference:Bool;
  public final entity:String;
  public final length:Millimetres;
}

struct HxonPartArcLength {
  public final header:BlockHeader;
  public final reference:Bool;
  public final entity:String;
  public final length:Millimetres;
}

struct HxonPartAngle {
  public final header:BlockHeader;
  public final reference:Bool;
  public final first:String;
  public final second:String;
  public final angle:Radians;
}

struct HxonPartCollinear {
  public final header:BlockHeader;
  public final first:String;
  public final second:String;
}

struct HxonPartConcentric {
  public final header:BlockHeader;
  public final first:String;
  public final second:String;
}

struct HxonPartSymmetric {
  public final header:BlockHeader;
  public final first:String;
  public final second:String;
  public final axis:String;
}

struct HxonPartPointSymmetric {
  public final header:BlockHeader;
  public final first:String;
  public final second:String;
  public final center:String;
}

struct HxonPartTranslated {
  public final header:BlockHeader;
  public final point:String;
  public final source:String;
  public final vector:String;
}

struct HxonPartRotated {
  public final header:BlockHeader;
  public final point:String;
  public final source:String;
  public final center:String;
  public final angle:Radians;
}

struct HxonPartG1 {
  public final header:BlockHeader;
  public final first:String;
  public final second:String;
  public final joint:String;
}

struct HxonPartG2 {
  public final header:BlockHeader;
  public final first:String;
  public final second:String;
  public final joint:String;
}

struct HxonPartPattern {
  public final header:BlockHeader;
  public final count:Int;
  public final members:Array<String>;
  public final links:Array<String>;
  public final helpers:Array<String>;
}

struct HxonPartConstrained {
  public final header:BlockHeader;
  public final open_path:Bool;
  public final support:Null<String>;
  public final face_axis:Null<Array<Float>>;
  public final face_position:String;
  public final face_name:Null<String>;
  public final plane:String;
  public final datum_plane:Null<String>;
  public final x:Millimetres;
  public final y:Millimetres;
  public final z:Millimetres;
  public final active:Bool;
  public final projectEdge:Array<HxonPartProjectEdge>;
  public final point:Array<HxonPartPoint>;
  public final line:Array<HxonPartLine>;
  public final arc:Array<HxonPartArc>;
  public final circle:Array<HxonPartCircle>;
  public final ellipse:Array<HxonPartEllipse>;
  public final ellipseArc:Array<HxonPartEllipseArc>;
  public final spline:Array<HxonPartSpline>;
  public final conic:Array<HxonPartConic>;
  public final fixed:Array<HxonPartFixed>;
  public final horizontal:Array<HxonPartHorizontal>;
  public final vertical:Array<HxonPartVertical>;
  public final distance:Array<HxonPartDistance>;
  public final radius:Array<HxonPartRadius>;
  public final parallel:Array<HxonPartParallel>;
  public final perpendicular:Array<HxonPartPerpendicular>;
  public final equal:Array<HxonPartEqual>;
  public final tangent:Array<HxonPartTangent>;
  public final coincident:Array<HxonPartCoincident>;
  public final midpoint:Array<HxonPartMidpoint>;
  public final pointOn:Array<HxonPartPointOn>;
  public final horizontalDistance:Array<HxonPartHorizontalDistance>;
  public final verticalDistance:Array<HxonPartVerticalDistance>;
  public final lineDistance:Array<HxonPartLineDistance>;
  public final diameter:Array<HxonPartDiameter>;
  public final arcLength:Array<HxonPartArcLength>;
  public final angle:Array<HxonPartAngle>;
  public final collinear:Array<HxonPartCollinear>;
  public final concentric:Array<HxonPartConcentric>;
  public final symmetric:Array<HxonPartSymmetric>;
  public final pointSymmetric:Array<HxonPartPointSymmetric>;
  public final translated:Array<HxonPartTranslated>;
  public final rotated:Array<HxonPartRotated>;
  public final g1:Array<HxonPartG1>;
  public final g2:Array<HxonPartG2>;
  public final pattern:Array<HxonPartPattern>;
}

struct HxonPartVertex {
  public final header:BlockHeader;
  public final u:Millimetres;
  public final v:Millimetres;
}

struct HxonPartProfile {
  public final header:BlockHeader;
  public final plane:String;
  public final datum_plane:Null<String>;
  public final x:Millimetres;
  public final y:Millimetres;
  public final z:Millimetres;
  public final active:Bool;
  public final vertex:Array<HxonPartVertex>;
}

struct HxonPartBlock {
  public final header:BlockHeader;
  public final x:Millimetres;
  public final y:Millimetres;
  public final z:Millimetres;
  public final align:Array<String>;
  public final body:Null<String>;
  public final material:Null<String>;
  public final export:Null<Bool>;
  public final active:Bool;
}

struct HxonPartCylinder {
  public final header:BlockHeader;
  public final radius:Millimetres;
  public final from:Millimetres;
  public final to:Millimetres;
  public final origin_x:Millimetres;
  public final origin_y:Millimetres;
  public final origin_z:Millimetres;
  public final axis:Array<Float>;
  public final datum_axis:Null<String>;
  public final body:Null<String>;
  public final material:Null<String>;
  public final export:Null<Bool>;
  public final active:Bool;
}

struct HxonPartExtrude {
  public final header:BlockHeader;
  public final operation:String;
  public final mode:Null<String>;
  public final source:String;
  public final target:Null<String>;
  public final amount:Null<Millimetres>;
  public final distance:Null<Millimetres>;
  public final through_all:Bool;
  public final direction:Array<Float>;
  public final draft:Radians;
  public final reversed:Bool;
  public final symmetric:Bool;
  public final body:Null<String>;
  public final material:Null<String>;
  public final export:Null<Bool>;
  public final active:Bool;
}

struct HxonPartRevolve {
  public final header:BlockHeader;
  public final source:String;
  public final angle:Radians;
  public final origin_x:Millimetres;
  public final origin_y:Millimetres;
  public final origin_z:Millimetres;
  public final axis:Array<Float>;
  public final datum_axis:Null<String>;
  public final body:Null<String>;
  public final material:Null<String>;
  public final export:Null<Bool>;
  public final active:Bool;
}

/** A reference to a feature that a document may leave out. As a `String` it is then empty. */
abstract HxonFeatureRef(Null<String>) {
  public var path:Null<String> {
    inline get return this;
  }

  @:to
  public function toString():String return this ?? "";
}

struct HxonPartHole {
  public final header:BlockHeader;
  /** Absent to work on the current solid of `body`. */
  public final target:HxonFeatureRef;
  public final style:String;
  public final mode:String;
  public final through_all:Bool;
  public final x:Millimetres;
  public final y:Millimetres;
  public final diameter:Millimetres;
  public final depth:Millimetres;
  public final recess_diameter:Millimetres;
  public final recess_depth:Millimetres;
  public final included_angle:Radians;
  public final counterbore_diameter:Null<Millimetres>;
  public final counterbore_radius:Null<Millimetres>;
  public final counterbore_depth:Null<Millimetres>;
  public final countersink_diameter:Null<Millimetres>;
  public final countersink_radius:Null<Millimetres>;
  public final countersink_angle:Null<Radians>;
  public final bolt_circle_diameter:Null<Millimetres>;
  public final bolt_circle_radius:Null<Millimetres>;
  public final count:Null<Int>;
  public final start_angle:Radians;
  public final span_angle:Radians;
  public final face_axis:Array<Float>;
  public final face_position:String;
  public final face_name:Null<String>;
  public final cut:Bool;
  /** Makes a tapped hole (`M8`, or `M8x1` for a fine pitch); `diameter` is then the tap drill. */
  public final thread:Null<String>;
  /** How far the thread runs from the mouth; the whole bore when absent. */
  public final thread_depth:Null<Millimetres>;
  public final body:Null<String>;
  public final active:Bool;
}

struct HxonPartEdge {
  public final header:BlockHeader;
  public final edge_name:String;
  public final edge_geometry:String;
}

struct HxonPartFilletStop {
  public final header:BlockHeader;
  public final at:Float;
  public final radius:Millimetres;
}

struct HxonPartFillet {
  public final header:BlockHeader;
  /** Absent to work on the current solid of `body`. */
  public final source:Null<String>;
  public final mode:String;
  public final radius:Null<Millimetres>;
  public final radius_start:Null<Millimetres>;
  public final radius_end:Null<Millimetres>;
  public final center_face:Null<String>;
  public final side_faces:Null<Array<String>>;
  public final edge_geometry:Null<String>;
  public final edge_name:Null<String>;
  public final edge_parallel:Null<Array<Float>>;
  public final edge_position:Null<String>;
  public final edge_axis:Null<Array<Float>>;
  public final expected_count:Null<Int>;
  public final body:Null<String>;
  public final active:Bool;
  public final edge:Array<HxonPartEdge>;
  public final stop:Array<HxonPartFilletStop>;
}

struct HxonPartDeleteFace {
  public final header:BlockHeader;
  /** Absent to work on the current solid of `body`. */
  public final source:Null<String>;
  public final faces:Null<Array<String>>;
  public final face_indices:Null<Array<Int>>;
  /** Every face this feature made. */
  public final feature:Null<String>;
  public final select:Null<String>;
  public final radius:Null<Millimetres>;
  public final body:Null<String>;
  public final active:Bool;
}

struct HxonPartOffsetFace {
  public final header:BlockHeader;
  /** Absent to work on the current solid of `body`. */
  public final source:Null<String>;
  public final faces:Null<Array<String>>;
  public final face_indices:Null<Array<Int>>;
  /** Every face this feature made. */
  public final feature:Null<String>;
  public final select:Null<String>;
  public final radius:Null<Millimetres>;
  public final distance:Millimetres;
  public final body:Null<String>;
  public final active:Bool;
}

struct HxonPartChamfer {
  public final header:BlockHeader;
  /** Absent to work on the current solid of `body`. */
  public final source:Null<String>;
  public final distance:Millimetres;
  public final edge_geometry:Null<String>;
  public final edge_name:Null<String>;
  public final edge_parallel:Null<Array<Float>>;
  public final edge_position:Null<String>;
  public final edge_axis:Null<Array<Float>>;
  public final expected_count:Null<Int>;
  public final body:Null<String>;
  public final active:Bool;
  public final edge:Array<HxonPartEdge>;
}

struct HxonPartBoolean {
  public final header:BlockHeader;
  public final operation:String;
  public final first:String;
  public final second:String;
  public final active:Bool;
}

struct HxonPartCombine {
  public final header:BlockHeader;
  public final operation:String;
  public final target:String;
  public final tools:Array<String>;
  public final keep_tools:Bool;
  public final active:Bool;
}

struct HxonPartLinearPattern {
  public final header:BlockHeader;
  public final source:String;
  public final count:Int;
  public final spacing:Millimetres;
  public final direction:Array<Float>;
  public final body:Null<String>;
  public final active:Bool;
}

struct HxonPartCircularPattern {
  public final header:BlockHeader;
  public final source:String;
  public final count:Int;
  public final radius:Millimetres;
  public final axis:Array<Float>;
  public final datum_axis:Null<String>;
  public final radial:Null<Array<Float>>;
  public final start:Radians;
  public final span:Radians;
  public final orient:Bool;
  public final body:Null<String>;
  public final active:Bool;
}

struct HxonPartMirror {
  public final header:BlockHeader;
  /** Absent to work on the current solid of `body`. */
  public final source:Null<String>;
  public final plane:Null<String>;
  public final normal:Array<Float>;
  public final offset:Millimetres;
  public final datum_plane:Null<String>;
  public final mode:String;
  public final merge:Null<Bool>;
  public final body:Null<String>;
  public final active:Bool;
}

struct HxonPartShell {
  public final header:BlockHeader;
  /** Absent to work on the current solid of `body`. */
  public final source:Null<String>;
  public final face_axis:Array<Float>;
  public final face_name:Null<String>;
  public final open_faces:Null<Array<String>>;
  public final outward:Null<Bool>;
  public final x_axis:Null<Array<Float>>;
  public final feature:Null<String>;
  public final thickness:Millimetres;
  public final body:Null<String>;
  public final active:Bool;
}

struct HxonPartDraft {
  public final header:BlockHeader;
  /** Absent to work on the current solid of `body`. */
  public final source:Null<String>;
  public final face_axis:Array<Float>;
  public final face_name:Null<String>;
  public final pull:Array<Float>;
  public final offset:Millimetres;
  public final neutral_origin:Null<Array<Float>>;
  public final feature:Null<String>;
  public final angle:Radians;
  public final body:Null<String>;
  public final active:Bool;
}

struct HxonPartSweep {
  public final header:BlockHeader;
  public final profile:String;
  public final path:String;
  public final edge_name:Null<String>;
  public final edge_geometry:Null<String>;
  public final body:Null<String>;
  public final material:Null<String>;
  public final export:Null<Bool>;
  public final active:Bool;
}

struct HxonPartLoft {
  public final header:BlockHeader;
  public final sections:Array<String>;
  public final ruled:Bool;
  /** An open path the solid follows from the first section to the last. */
  public final spine:Null<String>;
  public final body:Null<String>;
  public final material:Null<String>;
  public final export:Null<Bool>;
  public final active:Bool;
}

struct HxonPartHelix {
  public final header:BlockHeader;
  public final radius:Millimetres;
  public final end_radius:Null<Millimetres>;
  public final pitch:Null<Millimetres>;
  public final height:Null<Millimetres>;
  public final turns:Null<Float>;
  public final wire_radius:Null<Millimetres>;
  public final wire_diameter:Null<Millimetres>;
  public final profile:Null<String>;
  public final origin_x:Millimetres;
  public final origin_y:Millimetres;
  public final origin_z:Millimetres;
  public final axis:Array<Float>;
  public final x_axis:Null<Array<Float>>;
  public final datum_axis:Null<String>;
  public final start_angle:Radians;
  public final left_handed:Bool;
  public final segments_per_turn:Int;
  public final operation:String;
  public final target:Null<String>;
  public final body:Null<String>;
  public final material:Null<String>;
  public final export:Null<Bool>;
  public final active:Bool;
}

struct HxonPartRib {
  public final header:BlockHeader;
  public final target:Null<String>;
  public final source:Null<String>;
  public final profile:Null<String>;
  public final path:Null<String>;
  public final thickness:Millimetres;
  public final depth:Null<Millimetres>;
  public final draft:Radians;
  public final side:String;
  public final reversed:Bool;
  public final body:Null<String>;
  public final active:Bool;
}

struct HxonPartThread {
  public final header:BlockHeader;
  /** Absent to work on the current solid of `body`. */
  public final target:HxonFeatureRef;
  public final pitch:Millimetres;
  public final major_diameter:Null<Millimetres>;
  public final diameter:Null<Millimetres>;
  public final nominal_diameter:Null<Millimetres>;
  public final minor_diameter:Null<Millimetres>;
  public final length:Millimetres;
  public final origin_x:Millimetres;
  public final origin_y:Millimetres;
  public final origin_z:Millimetres;
  public final axis:Array<Float>;
  public final x_axis:Null<Array<Float>>;
  public final datum_axis:Null<String>;
  public final start_angle:Radians;
  public final side:String;
  public final is_internal:Null<Bool>;
  public final left_handed:Bool;
  public final cosmetic:Bool;
  public final starts:Int;
  public final lead_in_chamfer:Millimetres;
  public final segments_per_turn:Int;
  public final body:Null<String>;
  public final active:Bool;
}

struct HxonPartSplit {
  public final header:BlockHeader;
  public final target:Null<String>;
  public final plane:Null<String>;
  public final origin:Null<Array<Float>>;
  public final normal:Array<Float>;
  public final offset:Millimetres;
  public final keep:String;
  public final body:Null<String>;
  public final secondary_body:Null<String>;
  public final active:Bool;
}

struct HxonPartSheetBase {
  public final header:BlockHeader;
  public final source:String;
  public final material:String;
  public final thickness:Millimetres;
  public final k_factor:Null<Float>;
  public final bend_radius:Null<Millimetres>;
  public final bend_deduction:Null<Millimetres>;
  public final grain_angle:Null<Radians>;
  public final side:String;
  public final body:Null<String>;
  public final export:Null<Bool>;
  public final active:Bool;
}

struct HxonPartSheetFlange {
  public final header:BlockHeader;
  public final source:String;
  public final wall:Int;
  public final edge_id:String;
  public final length:Millimetres;
  public final angle:Radians;
  public final radius:Null<Millimetres>;
  public final bend_radius:Null<Millimetres>;
  public final bend_deduction:Null<Millimetres>;
  public final length_spec:String;
  public final position:String;
  public final offset:Millimetres;
  public final gap1:Millimetres;
  public final gap2:Millimetres;
  public final extend1:Millimetres;
  public final extend2:Millimetres;
  public final relief:String;
  public final relief_width:Millimetres;
  public final relief_depth:Millimetres;
  public final active:Bool;
}

struct HxonPartSheetCut {
  public final header:BlockHeader;
  public final source:String;
  public final profile:String;
  public final wall:Int;
  public final side:String;
  public final active:Bool;
}

struct HxonPartSheetHem {
  public final header:BlockHeader;
  public final source:String;
  public final wall:Int;
  public final edge_id:String;
  public final type:String;
  public final style:Null<String>;
  public final length:Millimetres;
  public final gap:Millimetres;
  public final radius:Null<Millimetres>;
  public final side:String;
  public final flip:Null<Bool>;
  public final active:Bool;
}

struct HxonPartSheetJog {
  public final header:BlockHeader;
  public final source:String;
  public final wall:Int;
  public final edge_id:String;
  public final offset:Millimetres;
  public final height:Null<Millimetres>;
  public final length:Null<Millimetres>;
  public final angle:Radians;
  public final radius:Null<Millimetres>;
  public final bend_radius:Null<Millimetres>;
  public final bend_deduction:Null<Millimetres>;
  public final side:String;
  public final active:Bool;
}

struct HxonPartSheetRip {
  public final header:BlockHeader;
  public final source:String;
  public final bend:Int;
  public final active:Bool;
}

struct HxonPartSheetCorner {
  public final header:BlockHeader;
  public final source:String;
  public final first_wall:Int;
  public final first_edge:String;
  public final second_wall:Int;
  public final second_edge:String;
  public final join:String;
  public final gap:Millimetres;
  public final overlap:Millimetres;
  public final relief:String;
  public final relief_size:Millimetres;
  public final active:Bool;
}

struct HxonPartBody {
  public final header:BlockHeader;
  public final output:Null<String>;
  public final material:Null<String>;
  public final export:Bool;
  public final active:Bool;
  public final datumPlane:Array<HxonPartDatumPlane>;
  public final datumAxis:Array<HxonPartDatumAxis>;
  @:rename("import")
  public final imports:Array<HxonPartImport>;
  public final sketch:Array<HxonPartSketch>;
  public final constrained:Array<HxonPartConstrained>;
  public final profile:Array<HxonPartProfile>;
  public final block:Array<HxonPartBlock>;
  public final cylinder:Array<HxonPartCylinder>;
  public final extrude:Array<HxonPartExtrude>;
  public final revolve:Array<HxonPartRevolve>;
  public final hole:Array<HxonPartHole>;
  public final fillet:Array<HxonPartFillet>;
  @:rename("delete_face")
  public final deleteFace:Array<HxonPartDeleteFace>;
  @:rename("offset_face")
  public final offsetFace:Array<HxonPartOffsetFace>;
  public final chamfer:Array<HxonPartChamfer>;
  public final boolean:Array<HxonPartBoolean>;
  public final linearPattern:Array<HxonPartLinearPattern>;
  public final circularPattern:Array<HxonPartCircularPattern>;
  public final mirror:Array<HxonPartMirror>;
  public final shell:Array<HxonPartShell>;
  public final draft:Array<HxonPartDraft>;
  public final sweep:Array<HxonPartSweep>;
  public final loft:Array<HxonPartLoft>;
  public final helix:Array<HxonPartHelix>;
  public final rib:Array<HxonPartRib>;
  public final thread:Array<HxonPartThread>;
  public final split:Array<HxonPartSplit>;
  public final sheetBase:Array<HxonPartSheetBase>;
  public final sheetFlange:Array<HxonPartSheetFlange>;
  public final sheetCut:Array<HxonPartSheetCut>;
  public final sheetHem:Array<HxonPartSheetHem>;
  public final sheetJog:Array<HxonPartSheetJog>;
  public final sheetRip:Array<HxonPartSheetRip>;
  public final sheetCorner:Array<HxonPartSheetCorner>;
}

struct HxonPartPort {
  public final header:BlockHeader;
  public final kind:String;
  public final anchor:String;
  public final x:Millimetres;
  public final y:Millimetres;
  public final z:Millimetres;
  public final axis:Null<Array<Float>>;
  public final x_axis:Null<Array<Float>>;
  public final body:Null<String>;
  public final feature:Null<String>;
  public final selector:Null<String>;
}

struct HxonPartFacet {
  public final header:BlockHeader;
  public final value:Null<String>;
  public final key:Null<String>;
  public final text:Null<String>;
  public final number:Null<Float>;
}

struct HxonPart {
  public final header:BlockHeader;
  public final length_unit:String;
  public final output:Null<String>;
  public final material:Null<String>;
  public final description:Null<String>;
  public final param:Array<HxonPartParam>;
  public final datumPlane:Array<HxonPartDatumPlane>;
  public final datumAxis:Array<HxonPartDatumAxis>;
  public final body:Array<HxonPartBody>;
  public final sketch:Array<HxonPartSketch>;
  public final constrained:Array<HxonPartConstrained>;
  public final profile:Array<HxonPartProfile>;
  public final block:Array<HxonPartBlock>;
  public final cylinder:Array<HxonPartCylinder>;
  public final extrude:Array<HxonPartExtrude>;
  public final revolve:Array<HxonPartRevolve>;
  public final hole:Array<HxonPartHole>;
  public final fillet:Array<HxonPartFillet>;
  @:rename("delete_face")
  public final deleteFace:Array<HxonPartDeleteFace>;
  @:rename("offset_face")
  public final offsetFace:Array<HxonPartOffsetFace>;
  public final chamfer:Array<HxonPartChamfer>;
  public final boolean:Array<HxonPartBoolean>;
  public final combine:Array<HxonPartCombine>;
  public final linearPattern:Array<HxonPartLinearPattern>;
  public final circularPattern:Array<HxonPartCircularPattern>;
  public final mirror:Array<HxonPartMirror>;
  public final shell:Array<HxonPartShell>;
  public final draft:Array<HxonPartDraft>;
  public final sweep:Array<HxonPartSweep>;
  public final loft:Array<HxonPartLoft>;
  public final helix:Array<HxonPartHelix>;
  public final rib:Array<HxonPartRib>;
  public final thread:Array<HxonPartThread>;
  public final split:Array<HxonPartSplit>;
  public final sheetBase:Array<HxonPartSheetBase>;
  public final sheetFlange:Array<HxonPartSheetFlange>;
  public final sheetCut:Array<HxonPartSheetCut>;
  public final sheetHem:Array<HxonPartSheetHem>;
  public final sheetJog:Array<HxonPartSheetJog>;
  public final sheetRip:Array<HxonPartSheetRip>;
  public final sheetCorner:Array<HxonPartSheetCorner>;
  public final port:Array<HxonPartPort>;
  @:rename("import")
  public final imports:Array<HxonPartImport>;
  public final facet:Array<HxonPartFacet>;
}

class DocumentHxonSchema {
  public static final SCHEMA_SOURCE:String = Embed.text("../../schemas/parametric.schema.hxon");

  @:processWide("immutable compiled schema constant, never mutated")
  static final parsedSchema:Schema = switch Schema.parse(SCHEMA_SOURCE) {
    case Ok(parsed): parsed;
    case Err(error): throw Exception('Invalid parametric.schema.hxon: $error');
  };

  /** Raw embedded HXON schema source. */
  public static function source():String return SCHEMA_SOURCE;

  /** Return the parsed `std.schema.Schema`. */
  public static function schema():Result<Schema, String> return Ok(parsedSchema);

  /** Bind an HXON document source to a typed `Binding<HxonPart>` snapshot. */
  public static function bind(source:String, context:Context,
      ?path:(Block) -> String):Result<Binding<HxonPart>, String> {
    final contract = try schema();
    return Hxon.bind<HxonPart>(source, contract, context, path ?? HxonPath.blockPath);
  }

  /** Bind an HXON document with the files it imports, whose text `resolve` supplies. */
  public static function bindWithImports(source:String, context:Context, escaping resolve:ImportResolver,
      ?path:(Block) -> String, sourcePath:String = ""):Result<Binding<HxonPart>, String> {
    final contract = try schema();
    return Hxon.bindWithImports<HxonPart>(source, contract, context, path ?? HxonPath.blockPath, resolve,
      sourcePath);
  }

  /** Open an HXON document source as a typed `HxonDocument<HxonPart>`. */
  public static function open(source:String, context:Context,
      ?path:(Block) -> String):Result<HxonDocument<HxonPart>, String> {
    final bound = try bind(source, context, path);
    return Ok(HxonDocument(bound));
  }

  /** Open an HXON document source as a typed interactive `HxonSession<HxonPart>`. */
  public static function openSession(source:String, context:Context, ?path:(Block) -> String,
      ?filePath:String, ?hooks:HxonSessionHooks<HxonPart>,
      maxHistory:Int = 256):Result<HxonSession<HxonPart>, String> {
    final doc = try open(source, context, path);
    return Ok(HxonSession(doc, filePath, hooks, maxHistory));
  }
}
