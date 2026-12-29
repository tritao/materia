package materia.cad.parametric.recording;

import materia.project.Patterns;
import std.collections.ReadonlyArray;
import std.text.StringBuilder;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.Feature;
import materia.cad.parametric.NamedParameter;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.SelectionRecipe;
import materia.cad.parametric.features.BooleanFeature;
import materia.cad.parametric.features.BooleanOperation;
import materia.cad.parametric.features.ChamferFeature;
import materia.cad.parametric.features.ExtrudeFeature;
import materia.cad.parametric.features.FilletFeature;
import materia.cad.parametric.features.GridFeature;
import materia.cad.parametric.features.LinearPatternFeature;
import materia.cad.parametric.features.PolarPatternFeature;
import materia.cad.parametric.features.HoleFeature;
import materia.cad.parametric.features.LoftFeature;
import materia.cad.parametric.features.OffsetFeature;
import materia.cad.parametric.features.PolylineFeature;
import materia.cad.parametric.features.ProjectFeature;
import materia.cad.parametric.features.RevolveFeature;
import materia.cad.parametric.features.ShellFeature;
import materia.cad.parametric.features.DraftFeature;
import materia.cad.parametric.features.SketchFeature;
import materia.cad.parametric.features.SweepFeature;
import materia.cad.parametric.ElementReference;
import materia.cad.parametric.ReferencePlaneElement;
import materia.cad.parametric.features.PlaceFeature;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.CutAllFeature;
import materia.cad.parametric.features.PolygonFeature;
import materia.cad.parametric.features.HolesFeature;
import materia.cad.parametric.HoleSpec;
import materia.cad.parametric.features.UnionAllFeature;
import materia.cad.parametric.features.CylinderAlongFeature;
import materia.cad.parametric.features.BoxBetweenFeature;
import materia.cad.parametric.features.RotationFeature;
import materia.cad.parametric.features.MirrorFeature;
import materia.cad.parametric.features.WireFeature;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.parametric.features.ProfileFeature;
import materia.cad.parametric.features.ProfileFeature.ProfileDimension;
import materia.cad.parametric.features.ProfileFeature.ProfileEdge;
import materia.cad.parametric.features.PocketFeature;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;

/** Optional 2D placement, mirroring, and rotation for `DocumentBuilder.strokeText`. */
typedef StrokeTextDimensionPlacement = {
  ?mirror:Bool,
  ?x:Dimension,
  ?y:Dimension,
  ?rotation:Dimension
}

/** Explicit recorder for the serializable document feature set.
 * Methods borrow features and dimensions and return document-owned features.
 */
class DocumentBuilder implements std.Disposable {
  private final document:Document;
  private var finished:Bool;
  private final declaredDatums:Array<ReferencePlaneElement> = [];

  /** `id` names the document; a recording that is a pure function of its inputs passes one derived from them, so it saves the same bytes in any process. */
  public function new(?id:materia.cad.parametric.DocumentId, ?assetStore:materia.cad.parametric.AssetStore) {
    document = Document(id);
    document.assetStore = assetStore;
    finished = false;
  }

  private function check():Void {
    if (finished) throw ParametricError("document builder is closed");
  }

  public function dimension(name:String, value:Float):NamedParameter {
    check();
    return document.defineParameter(name, value);
  }

  /**
   * A named parameter of `value`. Naming one that is already declared with the same kind and value, still an editable
   * input, is that parameter: shared drawing code declares the inputs it reads, and the part that calls it may already
   * have them (a recorded part's recipe inputs are declared before it draws). Any other repeat is an error.
   */
  public function typedParameter(name:String, value:Float, kind:String, unit:String):NamedParameter {
    check();
    final validatedKind = ParameterKind.validate(kind);
    final canonical = materia.cad.parametric.UnitConversion.toCanonical(value, validatedKind,
      materia.cad.parametric.UnitConversion.validateUnit(validatedKind,
      unit));
    for (existing in document.namedParameters()) {
      if (existing.name == name && existing.expression == null
        && existing.role == materia.cad.parametric.ParameterRole.Editable && existing.kind == validatedKind
        && Math.abs(existing.value - canonical) <= 1e-12 * Math.max(1, Math.abs(canonical))) {
        return existing;
      }
    }
    return document.defineTypedParameter(name, value, kind, unit);
  }

  /** The named parameter `name` already declared in this document (a recorded part's recipe input, say). */
  public function parameter(name:String):NamedParameter {
    check();
    return document.parameter(name);
  }

  public function length(name:String, value:Float, unit:String = "mm"):NamedParameter {
    return typedParameter(name, value, ParameterKind.Length, unit);
  }

  public function angle(name:String, value:Float, unit:String = "rad"):NamedParameter {
    return typedParameter(name, value, ParameterKind.Angle, unit);
  }

  public function count(name:String, value:Int):NamedParameter {
    return typedParameter(name, value, ParameterKind.Count, "count");
  }

  public function area(name:String, value:Float, unit:String = "mm2"):NamedParameter {
    return typedParameter(name, value, ParameterKind.Area, unit);
  }

  public function volume(name:String, value:Float, unit:String = "mm3"):NamedParameter {
    return typedParameter(name, value, ParameterKind.Volume, unit);
  }

  public function expression(name:String, kind:String, unit:String, source:String):NamedParameter {
    check();
    return document.defineExpression(name, kind, unit, source);
  }

  private function bind(dimension:Dimension, feature:Feature, slot:String):Void {
    final named = dimension.named();
    if (named == null) return;
    if (named.document != document) throw ParametricError("named parameter belongs to another builder");
    named.bind(feature.parameter(slot));
  }

  /** Features added inside `body` are put in `name` unless they already have a group. */
  public function group(name:String, body:() -> Void):Void {
    check();
    final previous = document.currentGroup;
    document.currentGroup = name;
    try body() catch (error:Exception) {
      document.currentGroup = previous;
      throw error;
    }
    document.currentGroup = previous;
  }

  /**
   * Title `feature` `text` in history views and, unless it has a name already, name it after its group path and `text`
   * (`stepName`): the name its faces are tagged with (`Document.tagOf`), so they keep their names when steps are added or
   * removed elsewhere. The unnamed, unlabelled steps it is made from (the sketch of an extrude, the tools of a cut) are named
   * after it, `<name>.<k>` by input. Changing a label later keeps the name.
   */
  public function label<T:Feature>(feature:T, text:String):T {
    check();
    feature.label = text;
    nameAfterLabel(feature);
    return feature;
  }

  function nameAfterLabel(feature:Feature):Void {
    if (feature.name != "" || feature.label == "") return;
    document.nameFeature(feature, stepName(feature.group, feature.label));
    nameInputs(feature);
  }

  /**
   * Name `feature`'s unnamed, unlabelled inputs `<its name>.<k>`, and theirs in turn. An input whose faces were already named
   * (`sweptFace`) keeps its tag.
   */
  function nameInputs(feature:Feature):Void {
    final inputs = feature.dependencyFeatures();
    for (k in 0...inputs.length) {
      final input = inputs[k];
      if (input.name != "" || input.label != "" || input.tagIssued) continue;
      final name = feature.name + "." + (k + 1);
      if (document.hasFeatureNamed(name)) continue;
      document.nameFeature(input, name);
      nameInputs(input);
    }
  }

  /**
   * The name a step labelled `label` in `group` takes: each group segment (`/`) and the label lower-cased with every run of
   * other characters made one `-`, joined with `.`; when that is taken, the first free of `_2`, `_3`, ...
   */
  public function stepName(group:String, label:String):String {
    final parts = [for (part in (group == "" ? [] : group.split("/")).concat([label])) slug(part)].filter(part -> part
      != "");
    final base = parts.length == 0 ? "step" : parts.join(".");
    // `f` and a number is the tag of a step with no name.
    var name = Patterns.compile("^f[0-9]+$").isMatch(base) ? base + "_1" : base;
    var k = 1;
    while (document.hasFeatureNamed(name)) name = base + "_" + (++k);
    return name;
  }

  static function slug(text:String):String {
    final result = StringBuilder();
    var gap = false;
    for (c in text.toLowerCase().codePoints()) {
      if ((c >= "a".code && c <= "z".code) || (c >= "0".code && c <= "9".code)) {
        if (gap && result.byteLength() > 0) result.append("-");
        result.appendChar(c);
        gap = false;
      } else {
        gap = true;
      }
    }
    return result.toString();
  }

  public function rectangle(width:Dimension, height:Dimension, ?plane:Plane):SketchFeature {
    check();
    final feature = document.add(SketchFeature("rectangle", width.number(), height.number(), plane));
    bind(width, feature, "sketch.width");
    bind(height, feature, "sketch.height");
    return feature;
  }

  public function roundedRectangle(width:Dimension, height:Dimension, radius:Dimension, ?plane:Plane):SketchFeature {
    check();
    final feature = document.add(SketchFeature("rounded-rectangle", width.number(), height.number(), plane,
      radius.number()));
    bind(width, feature, "sketch.width");
    bind(height, feature, "sketch.height");
    bind(radius, feature, "sketch.radius");
    return feature;
  }

  public function circle(radius:Dimension, ?plane:Plane):SketchFeature {
    check();
    final feature = document.add(SketchFeature("circle", radius.number(), 1, plane));
    bind(radius, feature, "sketch.width");
    return feature;
  }

  public function slot(length:Dimension, width:Dimension, ?plane:Plane):SketchFeature {
    check();
    final feature = document.add(SketchFeature("slot", length.number(), width.number(), plane));
    bind(length, feature, "sketch.width");
    bind(width, feature, "sketch.height");
    return feature;
  }

  /** Binds a shared recording `Dimension` to a parameter on a feature added by an extension kit. */
  public function bindFeatureParameter(dimension:Dimension, feature:Feature, parameterName:String):Void {
    bind(dimension, feature, parameterName);
  }

  /**
   * One closed polygon as a constrained sketch with every vertex fixed, in `plane` (XY when omitted). Edge `i` runs from point
   * `i` to point `i + 1` and is the entity `e<i>`, so a sheet base made from it names that wall edge `sketch:e<i>`.
   */
  public function polygonSketch(points:Array<Vector>, ?plane:Plane):ConstrainedSketchFeature {
    if (points.length < 3) throw ParametricError("a polygon sketch needs at least three points");
    final sketch = ConstrainedSketch(plane);
    for (i in 0...points.length) {
      sketch.addPoint(SketchPoint("p" + i, points[i].x, points[i].y));
      sketch.addConstraint(SketchConstraint.fixed("fixed" + i, "p" + i));
    }
    for (i in 0...points.length) sketch.addEntity(SketchEntity.line("e" + i, "p" + i, "p" + ((i + 1) % points.length)));
    return constrainedSketch(sketch, Map());
  }

  /**
   * One closed profile of straight edges, arcs and splines that code computed, in `plane` (XY when omitted): consecutive edges meet end to
   * start, nothing is solved. A `Named` edge keeps its name, any other edge `i` is `e<i>`; the face an extrude or revolve of
   * the profile makes from an edge is `sweptFace(sweep, edge)`. `dimensions` are shown beside it.
   */
  public function profile(edges:Array<ProfileEdge>, ?plane:Plane, ?dimensions:Array<ProfileDimension>):ProfileFeature {
    check();
    return document.add(ProfileFeature(edges, plane ?? Plane.XY(), dimensions));
  }

  /**
   * The name, within `sweep` (an extrude or revolve of a `profile`), of the face it makes from the profile's edge `edge`:
   * the name a thread or surface detail on that face takes.
   */
  public static function sweptFace(sweep:Feature, edge:String):String {
    final source = if (sweep is RevolveFeature) sweep.source else if (sweep is ExtrudeFeature) sweep.source else null;
    if (source == null || !(source is ProfileFeature))
      throw ParametricError("a swept face belongs to an extrude or revolve of a profile");
    return 'side(${Document.faceTag(source)}:e.$edge)';
  }

  /** Circles of one radius at fixed centres, as a constrained sketch in `plane` (XY when omitted); circle `i` is the entity `c<i>`. */
  public function circlesSketch(centres:Array<Vector>, radius:Float, ?plane:Plane):ConstrainedSketchFeature {
    if (centres.length == 0) throw ParametricError("a circles sketch needs at least one centre");
    final sketch = ConstrainedSketch(plane);
    for (i in 0...centres.length) {
      sketch.addPoint(SketchPoint("o" + i, centres[i].x, centres[i].y));
      sketch.addConstraint(SketchConstraint.fixed("fixed" + i, "o" + i));
      sketch.addEntity(SketchEntity.circle("c" + i, "o" + i, radius));
    }
    return constrainedSketch(sketch, Map());
  }

  /** Record a constrained sketch and bind dimension constraint IDs to named parameters. */
  public function constrainedSketch(sketch:ConstrainedSketch,
      dimensions:Map<String, NamedParameter>):ConstrainedSketchFeature {
    check();
    final feature = document.add(ConstrainedSketchFeature(sketch));
    for (constraintId => value in dimensions) {
      final dimension = value;
      if (dimension == null
        || dimension.document != document) {
        throw ParametricError("named parameter belongs to another builder");
      }
      dimension.bind(feature.dimension(constraintId));
    }
    return feature;
  }

  public function attachedConstrainedSketch(sketch:ConstrainedSketch,
      support:Feature,
      selection:SelectionRecipe,
      xDirection:Vector,
      dimensions:Map<String, NamedParameter>,
      offset:Float = 0,
      flip:Bool = false):ConstrainedSketchFeature {
    check();
    final feature = document.add(ConstrainedSketchFeature(sketch, {
      support: support,
      selection: selection,
      xDirection: xDirection,
      offset: offset,
      flipped: flip
    }));
    for (constraintId => value in dimensions) {
      final dimension = value;
      if (dimension == null
        || dimension.document != document) {
        throw ParametricError("named parameter belongs to another builder");
      }
      dimension.bind(feature.dimension(constraintId));
    }
    return feature;
  }

  /** A block from the origin to (`width`, `depth`, `height`): `block` with every axis starting at the origin. */
  public function box(width:Dimension, depth:Dimension, height:Dimension):BlockFeature
    return block(width, depth, height, [BlockFeature.MIN, BlockFeature.MIN, BlockFeature.MIN]);

  /** A cylinder up +Z from the origin: `cylinderAlong` the Z axis from 0 to `height`. */
  public function cylinder(radius:Dimension, height:Dimension):CylinderAlongFeature
    return cylinderAlong(Vector(), Vector.Z(), radius, 0, height);

  public function wire(source:Feature):WireFeature {
    check();
    return document.add(WireFeature(source));
  }

  public function polyline(points:Array<Vector>, closed:Bool = false):PolylineFeature {
    check();
    return document.add(PolylineFeature(points, closed));
  }

  public function grid(source:Feature,
      columns:Int, rows:Int, spacingX:Dimension, spacingY:Dimension):GridFeature {
    check();
    final feature = document.add(GridFeature(source, columns, rows, spacingX.number(), spacingY.number()));
    bind(spacingX, feature, "grid.spacingX");
    bind(spacingY, feature, "grid.spacingY");
    return feature;
  }

  public function linearPattern(source:Feature,
      count:Dimension,
      spacing:Dimension,
      direction:Vector,
      ?secondCount:Dimension,
      ?secondSpacing:Dimension,
      ?secondDirection:Vector):LinearPatternFeature {
    check();
    if ((secondCount == null) != (secondSpacing == null) || (secondCount == null) != (secondDirection
      == null)) {
      throw ParametricError("linear pattern second axis needs count, spacing, and direction");
    }
    final feature = document.add(LinearPatternFeature(source,
      count.number(),
      spacing.number(),
      direction,
      secondCount?.number() ?? 1,
      secondSpacing?.number() ?? 1,
      secondDirection));
    bind(count, feature, "linear.count");
    bind(spacing, feature, "linear.spacing");
    if (secondCount != null && secondSpacing != null) {
      bind(secondCount, feature, "linear.secondCount");
      bind(secondSpacing, feature, "linear.secondSpacing");
    }
    return feature;
  }

  public function polarPattern(source:Feature,
      count:Dimension,
      radius:Dimension,
      angularSpan:Dimension,
      axis:PolarPatternAxis):PolarPatternFeature {
    check();
    final feature = document.add(PolarPatternFeature(source,
      count.number(),
      radius.number(),
      angularSpan.number(),
      {
        origin: axis.origin,
        direction: axis.direction,
        radialDirection: axis.radialDirection,
        orientInstances: axis.orientInstances ?? true,
        startAngle: axis.startAngle?.number() ?? 0
      }));
    bind(count, feature, "polar.count");
    bind(radius, feature, "polar.radius");
    bind(angularSpan, feature, "polar.angularSpan");
    if (axis.startAngle != null) bind(axis.startAngle, feature, "polar.startAngle");
    return feature;
  }

  public function blindHole(target:Feature,
      placement:HolePlacement,
      diameter:Dimension,
      depth:Dimension):HoleFeature {
    check();
    final feature = document.add(HoleFeature.plain(target,
      {
        selection: placement.selection,
        xDirection: placement.xDirection,
        x: placement.x.number(),
        y: placement.y.number(),
        offset: placement.offset ?? 0,
        flipped: placement.flipped ?? false
      },
      "blind",
      diameter.number(),
      depth.number()));
    bindHolePosition(feature, placement.x, placement.y, diameter);
    bind(depth, feature, "hole.depth");
    return feature;
  }

  public function throughHole(target:Feature,
      placement:HolePlacement,
      diameter:Dimension):HoleFeature {
    check();
    final feature = document.add(HoleFeature.plain(target,
      {
        selection: placement.selection,
        xDirection: placement.xDirection,
        x: placement.x.number(),
        y: placement.y.number(),
        offset: placement.offset ?? 0,
        flipped: placement.flipped ?? false
      },
      "through-all",
      diameter.number(),
      1));
    bindHolePosition(feature, placement.x, placement.y, diameter);
    return feature;
  }

  public function blindCounterbore(target:Feature,
      placement:HolePlacement,
      diameter:Dimension,
      depth:Dimension,
      recessDiameter:Dimension,
      recessDepth:Dimension):HoleFeature {
    check();
    final feature = document.add(HoleFeature.counterbore(target,
      {
        selection: placement.selection,
        xDirection: placement.xDirection,
        x: placement.x.number(),
        y: placement.y.number(),
        offset: placement.offset ?? 0,
        flipped: placement.flipped ?? false
      },
      "blind",
      diameter.number(),
      depth.number(),
      recessDiameter.number(),
      recessDepth.number()));
    bindHolePosition(feature, placement.x, placement.y, diameter);
    bind(depth, feature, "hole.depth");
    bind(recessDiameter, feature, "hole.recessDiameter");
    bind(recessDepth, feature, "hole.recessDepth");
    return feature;
  }

  public function throughCounterbore(target:Feature,
      placement:HolePlacement,
      diameter:Dimension,
      recessDiameter:Dimension,
      recessDepth:Dimension):HoleFeature {
    check();
    final feature = document.add(HoleFeature.counterbore(target,
      {
        selection: placement.selection,
        xDirection: placement.xDirection,
        x: placement.x.number(),
        y: placement.y.number(),
        offset: placement.offset ?? 0,
        flipped: placement.flipped ?? false
      },
      "through-all",
      diameter.number(),
      1,
      recessDiameter.number(),
      recessDepth.number()));
    bindHolePosition(feature, placement.x, placement.y, diameter);
    bind(recessDiameter, feature, "hole.recessDiameter");
    bind(recessDepth, feature, "hole.recessDepth");
    return feature;
  }

  public function blindCountersink(target:Feature,
      placement:HolePlacement,
      diameter:Dimension,
      depth:Dimension,
      mouthDiameter:Dimension,
      includedAngle:Dimension):HoleFeature {
    check();
    final feature = document.add(HoleFeature.countersink(target,
      {
        selection: placement.selection,
        xDirection: placement.xDirection,
        x: placement.x.number(),
        y: placement.y.number(),
        offset: placement.offset ?? 0,
        flipped: placement.flipped ?? false
      },
      "blind",
      diameter.number(),
      depth.number(),
      mouthDiameter.number(),
      includedAngle.number()));
    bindHolePosition(feature, placement.x, placement.y, diameter);
    bind(depth, feature, "hole.depth");
    bind(mouthDiameter, feature, "hole.recessDiameter");
    bind(includedAngle, feature, "hole.includedAngle");
    return feature;
  }

  public function throughCountersink(target:Feature,
      placement:HolePlacement,
      diameter:Dimension,
      mouthDiameter:Dimension,
      includedAngle:Dimension):HoleFeature {
    check();
    final feature = document.add(HoleFeature.countersink(target,
      {
        selection: placement.selection,
        xDirection: placement.xDirection,
        x: placement.x.number(),
        y: placement.y.number(),
        offset: placement.offset ?? 0,
        flipped: placement.flipped ?? false
      },
      "through-all",
      diameter.number(),
      1,
      mouthDiameter.number(),
      includedAngle.number()));
    bindHolePosition(feature, placement.x, placement.y, diameter);
    bind(mouthDiameter, feature, "hole.recessDiameter");
    bind(includedAngle, feature, "hole.includedAngle");
    return feature;
  }

  private function bindHolePosition(feature:HoleFeature,
      x:Dimension, y:Dimension, diameter:Dimension):Void {
    bind(x, feature, "hole.x");
    bind(y, feature, "hole.y");
    bind(diameter, feature, "hole.diameter");
  }

  public function add(first:Feature, second:Feature):BooleanFeature {
    check();
    return document.add(BooleanFeature(first, second, BooleanOperation.Fuse));
  }

  public function subtract(first:Feature, second:Feature):BooleanFeature {
    check();
    return document.add(BooleanFeature(first, second, BooleanOperation.Cut));
  }

  public function intersect(first:Feature, second:Feature):BooleanFeature {
    check();
    return document.add(BooleanFeature(first, second, BooleanOperation.Common));
  }

  public function extrude(source:Feature,
      amount:Dimension,
      ?direction:Vector,
      reversed:Bool = false,
      symmetric:Bool = false):ExtrudeFeature {
    check();
    if (direction == null) {
      switch source {
        case constrained is ConstrainedSketchFeature:
          direction = constrained.sketch().plane.normal;
        case primitive is SketchFeature:
          direction = primitive.plane.normal;
        case polygon is PolygonFeature:
          direction = polygon.plane.normal;
        case profile is ProfileFeature:
          direction = profile.plane.normal;
        case _:
          direction = Vector.Z();
      }
    }
    final feature = document.add(ExtrudeFeature.along(source, amount.number(), direction, reversed, symmetric));
    bind(amount, feature, "extrude.amount");
    return feature;
  }

  public function pocket(target:Feature, profile:Feature, depth:Dimension):PocketFeature {
    check();
    final feature = document.add(PocketFeature.blind(target, profile, depth.number()));
    bind(depth, feature, "pocket.depth");
    return feature;
  }

  public function pocketThroughAll(target:Feature, profile:Feature):PocketFeature {
    check();
    return document.add(PocketFeature.throughAll(target, profile));
  }

  /** `source` moved by (`x`, `y`, `z`) without turning: `place` with the frame's axes the document's. */
  public function translate(source:Feature, x:Dimension, y:Dimension, z:Dimension):PlaceFeature
    return place(source, x, y, z, Vector.X(), Vector.Z());

  /** A feature of a type another package registered (`FeatureTypeRegistry`), recorded as is. */
  public function addFeature<T:Feature>(feature:T, ?registry:materia.cad.parametric.FeatureTypeRegistry):T {
    check();
    if (!materia.cad.parametric.FeatureTypeRegistry.isRegisteredOrDefault(feature.serializationType(), registry))
      throw ParametricError("feature type is not registered: " + feature.serializationType());
    return document.add(feature);
  }

  /** A closed polygon face through `points` (the plane's own x/y), on `plane` (XY by default): a profile to revolve or extrude. */
  public function polygon(points:Array<Vector>, ?plane:Plane):PolygonFeature {
    check();
    return document.add(PolygonFeature(points, plane ?? Plane.XY()));
  }

  /**
   * A block of sizes x, y, z against the origin: centred in x and y and resting on z = 0 unless `align` says otherwise
   (`BlockFeature.MIN`, `CENTRE` or `MAX` per axis). Sizes may be named dimensions.
   */
  public function block(x:Dimension, y:Dimension, z:Dimension, ?align:Array<String>):BlockFeature {
    check();
    final feature = document.add(BlockFeature(x.number(), y.number(), z.number(), align));
    bind(x, feature, "block.x");
    bind(y, feature, "block.y");
    bind(z, feature, "block.z");
    return feature;
  }

  /** An axis-aligned box between two corners; any extent may be a named dimension. */
  public function boxBetween(x0:Dimension, x1:Dimension, y0:Dimension, y1:Dimension, z0:Dimension,
      z1:Dimension):BoxBetweenFeature {
    check();
    final feature = document.add(BoxBetweenFeature(x0.number(), x1.number(), y0.number(), y1.number(), z0.number(),
      z1.number()));
    bind(x0, feature, "box.x0");
    bind(x1, feature, "box.x1");
    bind(y0, feature, "box.y0");
    bind(y1, feature, "box.y1");
    bind(z0, feature, "box.z0");
    bind(z1, feature, "box.z1");
    return feature;
  }

  /** A cosmetic thread on the face `source` names `face` (`cyl.side`): from `start`, over `length` (all of it when null), `offset` in. */
  public function thread(source:Feature, face:String, spec:materia.cad.threads.ThreadSpec,
      start:materia.cad.threads.ThreadedFace.ThreadStart,
      ?length:Float, offset:Float = 0):materia.cad.parametric.features.FaceDetailFeature {
    check();
    return document.add(materia.cad.parametric.features.FaceDetailFeature(source, face,
      materia.cad.parametric.features.FaceDetailFeature.FaceDetail.Thread(spec, start, length, offset)));
  }

  /** Knurling, a scale or a display on the face `source` names `face`. */
  public function surfaceDetail(source:Feature, face:String,
      detail:materia.cad.threads.SurfaceDetail):materia.cad.parametric.features.FaceDetailFeature {
    check();
    return document.add(materia.cad.parametric.features.FaceDetailFeature(source, face,
      materia.cad.parametric.features.FaceDetailFeature.FaceDetail.Surface(detail)));
  }

  /**
   * A supplier's model by its library and file digest (`AssetStore` resolves and checks it); with `solids`, only the first
   * that many solids, fused. The document holds the reference, not the model.
   */
  public function pinnedAsset(library:String, sha256:String,
      solids:Int = 0):materia.cad.parametric.features.PinnedAssetFeature {
    check();
    return document.add(materia.cad.parametric.features.PinnedAssetFeature(library, sha256, solids));
  }

  /** Lettering as a solid (`StrokeText`): `text` `height` high in `stroke`-wide strokes, from z0 to z1, centred on (x, y). */
  public function strokeText(text:String, height:Dimension, stroke:Dimension, z0:Dimension, z1:Dimension,
      ?placement:StrokeTextDimensionPlacement):materia.cad.parametric.features.StrokeTextFeature {
    check();
    final feature = document.add(materia.cad.parametric.features.StrokeTextFeature(text, height.number(),
      stroke.number(),
      z0.number(), z1.number(),
      placement == null ? null : {
        mirror: placement.mirror,
        x: placement.x?.number(),
        y: placement.y?.number(),
        rotation: placement.rotation?.number()
      }));
    bind(height, feature, "text.height");
    bind(stroke, feature, "text.stroke");
    return feature;
  }

  /** A cylinder on the line through `origin` along `axis`, between stations `from` and `to` along it. */
  public function cylinderAlong(origin:Vector, axis:Vector, radius:Dimension, from:Dimension,
      to:Dimension):CylinderAlongFeature {
    check();
    final feature = document.add(CylinderAlongFeature(origin, axis, radius.number(), from.number(), to.number()));
    bind(radius, feature, "cylinder.radius");
    bind(from, feature, "cylinder.from");
    bind(to, feature, "cylinder.to");
    return feature;
  }

  /**
   * `target` with every tool cut away in one step. `labels`, when given, title the tools in the history (one per tool); faces
   * are named from the tools' own features either way, so label only cuts a person looks for.
   */
  public function cutAll(target:Feature, tools:Array<Feature>, ?labels:Array<String>):CutAllFeature {
    check();
    if (labels != null) {
      if (labels.length != tools.length) throw ParametricError("cutAll needs one label per tool");
      for (i in 0...tools.length) {
        if (tools[i].label == "") {
          tools[i].label = labels[i];
          nameAfterLabel(tools[i]);
        }
      }
    }
    return document.add(CutAllFeature(target, tools));
  }

  /** `target` with the holes `specs` describe cut in one step, each named by its spec. */
  public function holes(target:Feature, specs:ReadonlyArray<HoleSpec>):HolesFeature {
    check();
    return document.add(HolesFeature(target, specs));
  }

  /** A ball of `radius` about `centre`, its poles on the vertical axis through it. */
  public function sphere(centre:Vector, radius:Dimension):materia.cad.parametric.features.SphereFeature {
    check();
    final feature = document.add(materia.cad.parametric.features.SphereFeature(centre, radius.number()));
    bind(radius, feature, "sphere.radius");
    return feature;
  }

  /** A cylinder on the vertical axis through (`x`, `y`), from z0 to z1: a post, a bore, a counterbore. */
  public function cylinderZ(radius:Dimension, z0:Dimension, z1:Dimension, x:Float = 0, y:Float = 0):CylinderAlongFeature
    return cylinderAlong(Vector(x, y, 0), Vector.Z(), radius, z0, z1);

  /** Several solids fused into one, in one step; a single solid is itself, with no step. */
  public function unionAll(parts:Array<Feature>):Feature {
    check();
    if (parts.length == 1) return parts[0];
    return document.add(UnionAllFeature(parts));
  }

  /** A named datum frame (a reference-plane element) that placed features can be relative to. */
  public function datum(name:String, frame:Plane):ReferencePlaneElement {
    check();
    final element = document.createReferencePlane(name, frame);
    declaredDatums.push(element);
    return element;
  }

  /** The datum frames recorded so far, in order. */
  public function datums():ReadonlyArray<ReferencePlaneElement> return declaredDatums;

  /**
   * `source` moved rigidly from its own frame into `frame` (relative to `datum` when given). The origin may be named
   * dimensions, so they drive where the body sits; the orientation is exact.
   */
  public function place(source:Feature, x:Dimension, y:Dimension, z:Dimension, xDirection:Vector, normal:Vector,
      ?datum:ReferencePlaneElement):PlaceFeature {
    check();
    final reference = datum == null ? null : ElementReference(document.id, datum.id);
    final feature = document.add(PlaceFeature(source,
      Plane(Vector(x.number(), y.number(), z.number()), xDirection, normal),
      reference));
    bind(x, feature, "place.x");
    bind(y, feature, "place.y");
    bind(z, feature, "place.z");
    return feature;
  }

  /* `source` moved rigidly into `frame` (relative to `datum` when given), all values fixed. */
  /** `source` moved by an assembly frame: its origin, and its rotation as the x direction and normal it carries the axes to. */
  public function placeFrame(source:Feature, frame:materia.assembly.AssemblyRecord.AssemblyFrame):PlaceFeature {
    final x = materia.assembly.AssemblyFrames.transformVector(frame, 1, 0, 0);
    final z = materia.assembly.AssemblyFrames.transformVector(frame, 0, 0, 1);
    return place(source, frame.x, frame.y, frame.z, Vector(x.x, x.y, x.z), Vector(z.x, z.y, z.z));
  }

  public function placeIn(source:Feature, frame:Plane, ?datum:ReferencePlaneElement):PlaceFeature
    return place(source, frame.origin.x, frame.origin.y, frame.origin.z, frame.xDirection, frame.normal, datum);

  public function rotate(source:Feature, pivot:Vector, axis:Vector, angle:Dimension):RotationFeature {
    check();
    final feature = document.add(RotationFeature(source, pivot, axis, angle.number()));
    bind(angle, feature, "rotation.angle");
    return feature;
  }

  public function mirror(source:Feature, planeOrigin:Vector, planeNormal:Vector, mode:String = "copy"):MirrorFeature {
    check();
    return document.add(MirrorFeature(source, planeOrigin, planeNormal, mode));
  }

  public function revolve(source:Feature, origin:Vector, axis:Vector, angle:Dimension):RevolveFeature {
    check();
    final feature = document.add(RevolveFeature(source, origin, axis, angle.number()));
    bind(angle, feature, "revolve.angle");
    return feature;
  }

  public function loft(sections:Array<Feature>, ruled:Bool = false):LoftFeature {
    check();
    return document.add(LoftFeature(sections, ruled));
  }

  public function sweep(profile:Feature, path:Feature, ?pathEdge:SelectionRecipe):SweepFeature {
    check();
    return document.add(SweepFeature(profile, path, pathEdge));
  }

  public function offset(source:Feature, distance:Dimension):OffsetFeature {
    check();
    final feature = document.add(OffsetFeature(source, distance.number()));
    bind(distance, feature, "offset.distance");
    return feature;
  }

  public function draft(source:Feature, selection:SelectionRecipe, pull:Vector, offset:Dimension,
      angle:Dimension):DraftFeature {
    check();
    final feature = document.add(DraftFeature(source, selection, pull, offset.number(), angle.number()));
    bind(offset, feature, "draft.offset");
    bind(angle, feature, "draft.angle");
    return feature;
  }

  public function shell(source:Feature, thickness:Dimension, selection:SelectionRecipe):ShellFeature {
    check();
    final feature = document.add(ShellFeature(source, thickness.number(), selection));
    bind(thickness, feature, "shell.thickness");
    return feature;
  }

  public function project(source:Feature, target:Feature, direction:Vector):ProjectFeature {
    check();
    return document.add(ProjectFeature(source, target, direction));
  }

  public function fillet(source:Feature, radius:Dimension, selection:SelectionRecipe):FilletFeature {
    check();
    final feature = document.add(FilletFeature(source, radius.number(), null, null, selection));
    bind(radius, feature, "fillet.radius");
    return feature;
  }

  public function chamfer(source:Feature, distance:Dimension, selection:SelectionRecipe):ChamferFeature {
    check();
    final feature = document.add(ChamferFeature(source, distance.number(), null, null, selection));
    bind(distance, feature, "chamfer.distance");
    return feature;
  }

  public function output(feature:Feature):Void {
    check();
    document.setOutput(feature);
  }

  public function unsupported(operation:String):Feature {
    check();
    throw ParametricError("operation cannot be recorded: " + operation);
  }

  /**
   * The identity of the steps recorded so far, without evaluating them: the canonical digest of the document as saved
   * (`materia.project.CanonicalJson`), so two recordings of the same steps have the same digest whatever wrote them.
   */
  public function digest():String {
    check();
    document.outputFeature();
    return materia.project.CanonicalJson.digest(DocumentCodec.record(document));
  }

  /** Recompute and transfer ownership to the caller. */
  public function finish():Document {
    check();
    try {
      document.outputFeature();
      document.recompute();
      finished = true;
      return document;
    } catch (error:Exception) {
      finished = true;
      document.close();
      throw error;
    }
  }

  public function close():Void {
    if (finished) return;
    finished = true;
    document.close();
  }

  public function dispose():Void {
    close();
  }

  public static function build(callback:(DocumentBuilder) -> Void,
      ?assetStore:materia.cad.parametric.AssetStore):Document {
    final builder = DocumentBuilder(null, assetStore);
    try {
      callback(builder);
      return builder.finish();
    } catch (error:Exception) {
      builder.close();
      throw error;
    }
  }
}

/** Axis and orientation parameters for a polar pattern feature. */
typedef PolarPatternAxis = {
  origin:Vector,
  direction:Vector,
  radialDirection:Vector,
  ?orientInstances:Bool,
  ?startAngle:Dimension
}

/** Placement of a hole on a selected face in local (x, y) coordinates. */
typedef HolePlacement = {
  selection:SelectionRecipe,
  xDirection:Vector,
  x:Dimension,
  y:Dimension,
  ?offset:Float,
  ?flipped:Bool
}
