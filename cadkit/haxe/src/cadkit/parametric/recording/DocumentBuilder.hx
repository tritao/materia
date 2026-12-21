package cadkit.parametric.recording;


import std.text.StringBuilder;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.Document;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.Feature;
import cadkit.parametric.NamedParameter;
import cadkit.parametric.ParametricError;
import cadkit.parametric.ParameterKind;
import cadkit.parametric.SelectionRecipe;
import cadkit.parametric.features.BooleanFeature;
import cadkit.parametric.features.BooleanOperation;
import cadkit.parametric.features.ChamferFeature;
import cadkit.parametric.features.ExtrudeFeature;
import cadkit.parametric.features.FilletFeature;
import cadkit.parametric.features.GridFeature;
import cadkit.parametric.features.LinearPatternFeature;
import cadkit.parametric.features.PolarPatternFeature;
import cadkit.parametric.features.HoleFeature;
import cadkit.parametric.features.LoftFeature;
import cadkit.parametric.features.OffsetFeature;
import cadkit.parametric.features.PolylineFeature;
import cadkit.parametric.features.ProjectFeature;
import cadkit.parametric.features.RevolveFeature;
import cadkit.parametric.features.ShellFeature;
import cadkit.parametric.features.SketchFeature;
import cadkit.parametric.features.SweepFeature;
import cadkit.parametric.ElementReference;
import cadkit.parametric.ReferencePlaneElement;
import cadkit.parametric.features.PlaceFeature;
import cadkit.parametric.features.BlockFeature;
import cadkit.parametric.features.CutAllFeature;
import cadkit.parametric.features.PolygonFeature;
import cadkit.parametric.features.HolesFeature;
import cadkit.parametric.HoleSpec;
import cadkit.parametric.features.UnionAllFeature;
import cadkit.parametric.features.CylinderAlongFeature;
import cadkit.parametric.features.BoxBetweenFeature;
import cadkit.parametric.features.RotationFeature;
import cadkit.parametric.features.MirrorFeature;
import cadkit.parametric.features.WireFeature;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.parametric.features.ProfileFeature;
import cadkit.parametric.features.ProfileFeature.ProfileDimension;
import cadkit.parametric.features.ProfileFeature.ProfileEdge;
import cadkit.parametric.features.PocketFeature;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchEntity;
import cadkit.sketch.SketchPoint;
import cadkit.sheetmetal.SheetBaseFeature;
import cadkit.sheetmetal.SheetFeature;
import cadkit.sheetmetal.SheetEdgeFlangeFeature;
import cadkit.sheetmetal.SheetEdgeFeature.SheetSelectedEdge;
import cadkit.sheetmetal.SheetHemFeature;
import cadkit.sheetmetal.SheetRipFeature;
import cadkit.sheetmetal.SheetCutFeature;
import cadkit.sheetmetal.SheetHolesFeature;
import cadkit.sheetmetal.SheetCornerFeature;
import cadkit.sheetmetal.SheetCornerEdge;
import cadkit.sheetmetal.CornerJoin;
import cadkit.sheetmetal.CornerRelief;
import cadkit.sheetmetal.HemSpec;
import cadkit.sheetmetal.LengthSpec;
import cadkit.sheetmetal.FlangePosition;
import cadkit.sheetmetal.ReliefType;
import cadkit.sheetmetal.ReliefSizing;
import cadkit.Shape;
import cadkit.sheetmetal.SheetMaterial;
import cadkit.sheetmetal.SheetSide;

/** Explicit recorder for the serializable document feature set.
 * Methods borrow features and dimensions and return document-owned features.
 */
class DocumentBuilder {
  private final document:Document;
  private var finished:Bool;
  private final declaredDatums:Array<ReferencePlaneElement> = [];

  /** `id` names the document; a recording that is a pure function of its inputs passes one derived from them, so it saves the same bytes in any process. */
  public function new(?id:cadkit.parametric.DocumentId) {
    document = new Document(id);
    finished = false;
  }

  private function check():Void {
    if (finished) throw new ParametricError("document builder is closed");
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
    var validatedKind = cadkit.parametric.ParameterKind.validate(kind);
    var canonical = cadkit.parametric.UnitConversion.toCanonical(value, validatedKind,
      cadkit.parametric.UnitConversion.validateUnit(validatedKind,
      unit));
    for (existing in document.namedParameters()) if (existing.name == name && existing.expression == null
      && existing.role == cadkit.parametric.ParameterRole.Editable && existing.kind == validatedKind
      && Math.abs(existing.value - canonical) <= 1e-12 * Math.max(1, Math.abs(canonical))) return existing;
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
    var named = dimension.named();
    if (named == null) return;
    if (named.document != document) throw new ParametricError("named parameter belongs to another builder");
    named.bind(feature.parameter(slot));
  }

  /** Features added inside `body` are put in `name` unless they already have a group. */
  public function group(name:String, body:() -> Void):Void {
    check();
    var previous = document.currentGroup;
    document.currentGroup = name;
    try body() catch (error:Dynamic) {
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
    var inputs = feature.dependencyFeatures();
    for (k in 0...inputs.length) {
      var input = inputs[k];
      if (input.name != "" || input.label != "" || input.tagIssued) continue;
      var name = feature.name + "." + (k + 1);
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
    var parts = [for (part in (group == "" ? [] : group.split("/")).concat([label])) slug(part)].filter(part -> part
      != "");
    var base = parts.length == 0 ? "step" : parts.join(".");
    // `f` and a number is the tag of a step with no name.
    var name = std.regex.Regex.compile("^f[0-9]+$").unwrap().isMatch(base) ? base + "_1" : base, k = 1;
    while (document.hasFeatureNamed(name)) name = base + "_" + (++k);
    return name;
  }

  static function slug(text:String):String {
    var result = new StringBuilder(), gap = false, lower = text.toLowerCase();
    for (i in 0...lower.length) {
      var c = lower.charCodeAt(i);
      if ((c >= "a".code && c <= "z".code) || (c >= "0".code && c <= "9".code)) {
        if (gap && result.length > 0) result.append("-");
        result.appendChar(c);
        gap = false;
      } else gap = true;
    }
    return result.toString();
  }

  public function rectangle(width:Dimension, height:Dimension, ?plane:Plane):SketchFeature {
    check();
    var feature = document.add(new SketchFeature("rectangle", width.number(), height.number(), plane));
    bind(width, feature, "sketch.width");
    bind(height, feature, "sketch.height");
    return feature;
  }

  public function roundedRectangle(width:Dimension, height:Dimension, radius:Dimension, ?plane:Plane):SketchFeature {
    check();
    var feature = document.add(new SketchFeature("rounded-rectangle", width.number(), height.number(), plane,
      radius.number()));
    bind(width, feature, "sketch.width");
    bind(height, feature, "sketch.height");
    bind(radius, feature, "sketch.radius");
    return feature;
  }

  public function circle(radius:Dimension, ?plane:Plane):SketchFeature {
    check();
    var feature = document.add(new SketchFeature("circle", radius.number(), 1, plane));
    bind(radius, feature, "sketch.width");
    return feature;
  }

  public function slot(length:Dimension, width:Dimension, ?plane:Plane):SketchFeature {
    check();
    var feature = document.add(new SketchFeature("slot", length.number(), width.number(), plane));
    bind(length, feature, "sketch.width");
    bind(width, feature, "sketch.height");
    return feature;
  }

  /** Base stock from one closed constrained-sketch region, with an optional shared thickness dimension. */
  public function sheetBase(source:ConstrainedSketchFeature,
      stock:SheetMaterial,
      ?thickness:Dimension,
      side:SheetSide = A):SheetBaseFeature {
    check();
    var selectedStock = thickness == null ? stock : new SheetMaterial(stock.id,
      thickness.number(),
      stock.bendRule,
      stock.mechanical,
      stock.defaultRadiusRatio,
      stock.minRadiusRatio,
      stock.grainAngle);
    var feature = document.add(new SheetBaseFeature(source, selectedStock, side));
    if (thickness != null) bind(thickness, feature, "sheet.thickness");
    return feature;
  }

  /** Through-wall cut from an exact constrained sketch on the chosen sheet side. */
  public function sheetCut(source:SheetFeature,
      profile:ConstrainedSketchFeature, wall:Int, side:SheetSide = A):SheetCutFeature {
    check();
    return document.add(new SheetCutFeature(source, profile, wall, side));
  }

  /** Cut the child-side seam of one permanent bend without deleting its allowance strip. */
  /** Holes cut in the developed blank, on whichever walls each passes through square (see `SheetHolesFeature`). */
  public function sheetHoles(source:SheetFeature, holes:Array<HoleSpec>):SheetHolesFeature {
    check();
    return document.add(new SheetHolesFeature(source, holes));
  }

  public function sheetRip(source:SheetFeature, bend:Int):SheetRipFeature {
    check();
    return document.add(new SheetRipFeature(source, bend));
  }

  /** Close two graph-owned flange ends, with shared gap, relief and optional overlap dimensions. */
  public function sheetCorner(source:SheetFeature,
      first:SheetCornerEdge,
      second:SheetCornerEdge,
      gap:Dimension,
      relief:CornerRelief,
      reliefSize:Dimension,
      join:CornerJoin = Gap,
      ?overlap:Dimension):SheetCornerFeature {
    check();
    var feature = document.add(new SheetCornerFeature(source,
      first,
      second,
      join,
      gap.number(),
      overlap == null ? 0 : overlap.number(),
      relief,
      reliefSize.number()));
    bind(gap, feature, "sheet.corner.gap");
    bind(reliefSize, feature, "sheet.corner.relief-size");
    if (overlap != null) bind(overlap, feature, "sheet.corner.overlap");
    return feature;
  }

  /** Return hem on selected wall-side faces, with one shared straight-return dimension. */
  public function sheetHem(source:SheetFeature,
      faces:Array<Shape>,
      spec:HemSpec,
      length:Dimension,
      side:SheetSide = A):SheetHemFeature {
    check();
    var feature = document.add(new SheetHemFeature(source, faces, spec, length.number(), side));
    bind(length, feature, "sheet.hem.length");
    return feature;
  }

  /** Flange selected wall-side faces, with shared length/angle dimensions and an optional explicit radius. */
  public function sheetEdgeFlange(source:SheetFeature,
      faces:Array<Shape>,
      length:Dimension,
      angle:Dimension,
      ?radius:Dimension,
      lengthSpec:LengthSpec = Leg,
      position:FlangePosition = BendOutside,
      offset:Float = 0,
      gap1:Float = 0,
      gap2:Float = 0,
      extend1:Float = 0,
      extend2:Float = 0,
      reliefType:ReliefType = None,
      reliefSizing:ReliefSizing = Absolute,
      reliefWidth:Float = 0,
      reliefDepth:Float = 0):SheetEdgeFlangeFeature return flange(source, faces, null, length, angle, radius,
    lengthSpec, position, offset, gap1, gap2, extend1,
    extend2, reliefType, reliefSizing, reliefWidth, reliefDepth);

  /** An edge flange on edges named by wall and outline identity (`sketch:e1` on the base wall, `flange:tip` on a flange's wall). */
  public function sheetFlange(source:SheetFeature,
      edges:Array<SheetSelectedEdge>,
      length:Dimension,
      angle:Dimension,
      ?radius:Dimension,
      lengthSpec:LengthSpec = Leg,
      position:FlangePosition = BendOutside,
      offset:Float = 0,
      gap1:Float = 0,
      gap2:Float = 0,
      extend1:Float = 0,
      extend2:Float = 0,
      reliefType:ReliefType = None,
      reliefSizing:ReliefSizing = Absolute,
      reliefWidth:Float = 0,
      reliefDepth:Float = 0):SheetEdgeFlangeFeature return flange(source, null, edges, length, angle, radius,
    lengthSpec, position, offset, gap1, gap2, extend1,
    extend2, reliefType, reliefSizing, reliefWidth, reliefDepth);

  function flange(source:SheetFeature, faces:Null<Array<Shape>>, edges:Null<Array<SheetSelectedEdge>>, length:Dimension,
      angle:Dimension, radius:Null<Dimension>, lengthSpec:LengthSpec, position:FlangePosition, offset:Float, gap1:Float,
      gap2:Float,
      extend1:Float, extend2:Float, reliefType:ReliefType, reliefSizing:ReliefSizing, reliefWidth:Float,
      reliefDepth:Float):SheetEdgeFlangeFeature {
    check();
    var feature = document.add(new SheetEdgeFlangeFeature(source,
      faces,
      length.number(),
      angle.number(),
      radius == null ? null : radius.number(),
      lengthSpec,
      position,
      offset,
      gap1,
      gap2,
      extend1,
      extend2,
      null,
      null,
      null,
      reliefType,
      reliefSizing,
      reliefWidth,
      reliefDepth,
      edges));
    bind(length, feature, "sheet.length");
    bind(angle, feature, "sheet.angle");
    if (radius != null) bind(radius, feature, "sheet.radius");
    return feature;
  }

  /**
   * One closed polygon as a constrained sketch with every vertex fixed, in `plane` (XY when omitted). Edge `i` runs from point
   * `i` to point `i + 1` and is the entity `e<i>`, so a sheet base made from it names that wall edge `sketch:e<i>`.
   */
  public function polygonSketch(points:Array<Vector>, ?plane:Plane):ConstrainedSketchFeature {
    if (points.length < 3) throw new ParametricError("a polygon sketch needs at least three points");
    var sketch = new ConstrainedSketch(plane);
    for (i in 0...points.length) {
      sketch.addPoint(new SketchPoint("p" + i, points[i].x, points[i].y));
      sketch.addConstraint(SketchConstraint.fixed("fixed" + i, "p" + i));
    }
    for (i in 0...points.length) sketch.addEntity(SketchEntity.line("e" + i, "p" + i, "p" + ((i + 1) % points.length)));
    return constrainedSketch(sketch, new Map());
  }

  /**
   * One closed profile of straight edges, arcs and splines that code computed, in `plane` (XY when omitted): consecutive edges meet end to
   * start, nothing is solved. A `Named` edge keeps its name, any other edge `i` is `e<i>`; the face an extrude or revolve of
   * the profile makes from an edge is `sweptFace(sweep, edge)`. `dimensions` are shown beside it.
   */
  public function profile(edges:Array<ProfileEdge>, ?plane:Plane, ?dimensions:Array<ProfileDimension>):ProfileFeature {
    check();
    return document.add(new ProfileFeature(edges, plane == null ? Plane.XY() : plane, dimensions));
  }

  /**
   * The name, within `sweep` (an extrude or revolve of a `profile`), of the face it makes from the profile's edge `edge`:
   * the name a thread or surface detail on that face takes.
   */
  public static function sweptFace(sweep:Feature, edge:String):String {
    var source = Std.isOfType(sweep, RevolveFeature) ? (cast sweep:RevolveFeature).source
      : Std.isOfType(sweep, ExtrudeFeature) ? (cast sweep:ExtrudeFeature).source : null;
    if (source == null || !Std.isOfType(source, ProfileFeature))
      throw new ParametricError("a swept face belongs to an extrude or revolve of a profile");
    return 'side(${Document.faceTag(source)}:e.$edge)';
  }

  /** Circles of one radius at fixed centres, as a constrained sketch in `plane` (XY when omitted); circle `i` is the entity `c<i>`. */
  public function circlesSketch(centres:Array<Vector>, radius:Float, ?plane:Plane):ConstrainedSketchFeature {
    if (centres.length == 0) throw new ParametricError("a circles sketch needs at least one centre");
    var sketch = new ConstrainedSketch(plane);
    for (i in 0...centres.length) {
      sketch.addPoint(new SketchPoint("o" + i, centres[i].x, centres[i].y));
      sketch.addConstraint(SketchConstraint.fixed("fixed" + i, "o" + i));
      sketch.addEntity(SketchEntity.circle("c" + i, "o" + i, radius));
    }
    return constrainedSketch(sketch, new Map());
  }

  /** Record a constrained sketch and bind dimension constraint IDs to named parameters. */
  public function constrainedSketch(sketch:ConstrainedSketch,
      dimensions:Map<String, NamedParameter>):ConstrainedSketchFeature {
    check();
    var feature = document.add(new ConstrainedSketchFeature(sketch));
    for (constraintId in dimensions.keys()) {
      var dimension = dimensions.get(constraintId);
      if (dimension == null
        || dimension.document != document) throw new ParametricError("named parameter belongs to another builder");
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
    var feature = document.add(new ConstrainedSketchFeature(sketch, support, selection, xDirection, offset, flip));
    for (constraintId in dimensions.keys()) {
      var dimension = dimensions.get(constraintId);
      if (dimension == null
        || dimension.document != document) throw new ParametricError("named parameter belongs to another builder");
      dimension.bind(feature.dimension(constraintId));
    }
    return feature;
  }

  /** A block from the origin to (`width`, `depth`, `height`): `block` with every axis starting at the origin. */
  public function box(width:Dimension, depth:Dimension, height:Dimension):BlockFeature
    return block(width, depth, height, [BlockFeature.MIN, BlockFeature.MIN, BlockFeature.MIN]);

  /** A cylinder up +Z from the origin: `cylinderAlong` the Z axis from 0 to `height`. */
  public function cylinder(radius:Dimension, height:Dimension):CylinderAlongFeature
    return cylinderAlong(new Vector(), Vector.Z(), radius, 0, height);

  public function wire(source:Feature):WireFeature {
    check();
    return document.add(new WireFeature(source));
  }

  public function polyline(points:Array<Vector>, closed:Bool = false):PolylineFeature {
    check();
    return document.add(new PolylineFeature(points, closed));
  }

  public function grid(source:Feature,
      columns:Int, rows:Int, spacingX:Dimension, spacingY:Dimension):GridFeature {
    check();
    var feature = document.add(new GridFeature(source, columns, rows, spacingX.number(), spacingY.number()));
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
      == null)) throw new ParametricError("linear pattern second axis needs count, spacing, and direction");
    var feature = document.add(new LinearPatternFeature(source,
      count.number(),
      spacing.number(),
      direction,
      secondCount == null ? 1 : secondCount.number(),
      secondSpacing == null ? 1 : secondSpacing.number(),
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
      axisOrigin:Vector,
      axisDirection:Vector,
      radialDirection:Vector,
      orientInstances:Bool = true,
      ?startAngle:Dimension):PolarPatternFeature {
    check();
    var feature = document.add(new PolarPatternFeature(source,
      count.number(),
      radius.number(),
      angularSpan.number(),
      axisOrigin,
      axisDirection,
      radialDirection,
      orientInstances,
      startAngle == null ? 0 : startAngle.number()));
    bind(count, feature, "polar.count");
    bind(radius, feature, "polar.radius");
    bind(angularSpan, feature, "polar.angularSpan");
    if (startAngle != null) bind(startAngle, feature, "polar.startAngle");
    return feature;
  }

  public function blindHole(target:Feature,
      selection:SelectionRecipe,
      xDirection:Vector,
      x:Dimension,
      y:Dimension,
      diameter:Dimension,
      depth:Dimension,
      offset:Float = 0,
      flipped:Bool = false):HoleFeature {
    check();
    var feature = document.add(HoleFeature.plain(target,
      selection,
      xDirection,
      "blind",
      x.number(),
      y.number(),
      diameter.number(),
      depth.number(),
      offset,
      flipped));
    bindHolePosition(feature, x, y, diameter);
    bind(depth, feature, "hole.depth");
    return feature;
  }

  public function throughHole(target:Feature,
      selection:SelectionRecipe,
      xDirection:Vector,
      x:Dimension,
      y:Dimension,
      diameter:Dimension,
      offset:Float = 0,
      flipped:Bool = false):HoleFeature {
    check();
    var feature = document.add(HoleFeature.plain(target,
      selection,
      xDirection,
      "through-all",
      x.number(),
      y.number(),
      diameter.number(),
      1,
      offset,
      flipped));
    bindHolePosition(feature, x, y, diameter);
    return feature;
  }

  public function blindCounterbore(target:Feature,
      selection:SelectionRecipe,
      xDirection:Vector,
      x:Dimension,
      y:Dimension,
      diameter:Dimension,
      depth:Dimension,
      recessDiameter:Dimension,
      recessDepth:Dimension,
      offset:Float = 0,
      flipped:Bool = false):HoleFeature {
    check();
    var feature = document.add(HoleFeature.counterbore(target,
      selection,
      xDirection,
      "blind",
      x.number(),
      y.number(),
      diameter.number(),
      depth.number(),
      recessDiameter.number(),
      recessDepth.number(),
      offset,
      flipped));
    bindHolePosition(feature, x, y, diameter);
    bind(depth, feature, "hole.depth");
    bind(recessDiameter, feature, "hole.recessDiameter");
    bind(recessDepth, feature, "hole.recessDepth");
    return feature;
  }

  public function throughCounterbore(target:Feature,
      selection:SelectionRecipe,
      xDirection:Vector,
      x:Dimension,
      y:Dimension,
      diameter:Dimension,
      recessDiameter:Dimension,
      recessDepth:Dimension,
      offset:Float = 0,
      flipped:Bool = false):HoleFeature {
    check();
    var feature = document.add(HoleFeature.counterbore(target,
      selection,
      xDirection,
      "through-all",
      x.number(),
      y.number(),
      diameter.number(),
      1,
      recessDiameter.number(),
      recessDepth.number(),
      offset,
      flipped));
    bindHolePosition(feature, x, y, diameter);
    bind(recessDiameter, feature, "hole.recessDiameter");
    bind(recessDepth, feature, "hole.recessDepth");
    return feature;
  }

  public function blindCountersink(target:Feature,
      selection:SelectionRecipe,
      xDirection:Vector,
      x:Dimension,
      y:Dimension,
      diameter:Dimension,
      depth:Dimension,
      mouthDiameter:Dimension,
      includedAngle:Dimension,
      offset:Float = 0,
      flipped:Bool = false):HoleFeature {
    check();
    var feature = document.add(HoleFeature.countersink(target,
      selection,
      xDirection,
      "blind",
      x.number(),
      y.number(),
      diameter.number(),
      depth.number(),
      mouthDiameter.number(),
      includedAngle.number(),
      offset,
      flipped));
    bindHolePosition(feature, x, y, diameter);
    bind(depth, feature, "hole.depth");
    bind(mouthDiameter, feature, "hole.recessDiameter");
    bind(includedAngle, feature, "hole.includedAngle");
    return feature;
  }

  public function throughCountersink(target:Feature,
      selection:SelectionRecipe,
      xDirection:Vector,
      x:Dimension,
      y:Dimension,
      diameter:Dimension,
      mouthDiameter:Dimension,
      includedAngle:Dimension,
      offset:Float = 0,
      flipped:Bool = false):HoleFeature {
    check();
    var feature = document.add(HoleFeature.countersink(target,
      selection,
      xDirection,
      "through-all",
      x.number(),
      y.number(),
      diameter.number(),
      1,
      mouthDiameter.number(),
      includedAngle.number(),
      offset,
      flipped));
    bindHolePosition(feature, x, y, diameter);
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
    return document.add(new BooleanFeature(first, second, BooleanOperation.Fuse));
  }

  public function subtract(first:Feature, second:Feature):BooleanFeature {
    check();
    return document.add(new BooleanFeature(first, second, BooleanOperation.Cut));
  }

  public function intersect(first:Feature, second:Feature):BooleanFeature {
    check();
    return document.add(new BooleanFeature(first, second, BooleanOperation.Common));
  }

  public function extrude(source:Feature,
      amount:Dimension,
      ?direction:Vector,
      reversed:Bool = false,
      symmetric:Bool = false):ExtrudeFeature {
    check();
    if (direction == null) {
      if (Std.isOfType(source, ConstrainedSketchFeature)) {
        var constrained:ConstrainedSketchFeature = cast source;
        direction = constrained.sketch().plane.normal;
      } else if (Std.isOfType(source, SketchFeature)) {
        var primitive:SketchFeature = cast source;
        direction = primitive.plane.normal;
      } else if (Std.isOfType(source, PolygonFeature)) {
        var polygon:PolygonFeature = cast source;
        direction = polygon.plane.normal;
      } else if (Std.isOfType(source, ProfileFeature)) {
        var profile:ProfileFeature = cast source;
        direction = profile.plane.normal;
      } else {
        direction = Vector.Z();
      }
    }
    var feature = document.add(ExtrudeFeature.along(source, amount.number(), direction, reversed, symmetric));
    bind(amount, feature, "extrude.amount");
    return feature;
  }

  public function pocket(target:Feature, profile:Feature, depth:Dimension):PocketFeature {
    check();
    var feature = document.add(PocketFeature.blind(target, profile, depth.number()));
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
  public function addFeature<T:Feature>(feature:T):T {
    check();
    if (!cadkit.parametric.FeatureTypeRegistry.isRegistered(feature.serializationType()))
      throw new ParametricError("feature type is not registered: " + feature.serializationType());
    return document.add(feature);
  }

  /** A closed polygon face through `points` (the plane's own x/y), on `plane` (XY by default): a profile to revolve or extrude. */
  public function polygon(points:Array<Vector>, ?plane:Plane):PolygonFeature {
    check();
    return document.add(new PolygonFeature(points, plane == null ? Plane.XY() : plane));
  }

  /**
   * A block of sizes x, y, z against the origin: centred in x and y and resting on z = 0 unless `align` says otherwise
   (`BlockFeature.MIN`, `CENTRE` or `MAX` per axis). Sizes may be named dimensions.
   */
  public function block(x:Dimension, y:Dimension, z:Dimension, ?align:Array<String>):BlockFeature {
    check();
    var feature = document.add(new BlockFeature(x.number(), y.number(), z.number(), align));
    bind(x, feature, "block.x");
    bind(y, feature, "block.y");
    bind(z, feature, "block.z");
    return feature;
  }

  /** An axis-aligned box between two corners; any extent may be a named dimension. */
  public function boxBetween(x0:Dimension, x1:Dimension, y0:Dimension, y1:Dimension, z0:Dimension,
      z1:Dimension):BoxBetweenFeature {
    check();
    var feature = document.add(new BoxBetweenFeature(x0.number(), x1.number(), y0.number(), y1.number(), z0.number(),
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
  public function thread(source:Feature, face:String, spec:cadkit.threads.ThreadSpec,
      start:cadkit.threads.ThreadedFace.ThreadStart,
      ?length:Float, offset:Float = 0):cadkit.parametric.features.FaceDetailFeature {
    check();
    return document.add(new cadkit.parametric.features.FaceDetailFeature(source, face,
      cadkit.parametric.features.FaceDetailFeature.FaceDetail.Thread(spec, start, length, offset)));
  }

  /** Knurling, a scale or a display on the face `source` names `face`. */
  public function surfaceDetail(source:Feature, face:String,
      detail:cadkit.threads.SurfaceDetail):cadkit.parametric.features.FaceDetailFeature {
    check();
    return document.add(new cadkit.parametric.features.FaceDetailFeature(source, face,
      cadkit.parametric.features.FaceDetailFeature.FaceDetail.Surface(detail)));
  }

  /**
   * A supplier's model by its library and file digest (`PinnedAssets` resolves and checks it); with `solids`, only the first
   * that many solids, fused. The document holds the reference, not the model.
   */
  public function pinnedAsset(library:String, sha256:String,
      solids:Int = 0):cadkit.parametric.features.PinnedAssetFeature {
    check();
    return document.add(new cadkit.parametric.features.PinnedAssetFeature(library, sha256, solids));
  }

  /** Lettering as a solid (`StrokeText`): `text` `height` high in `stroke`-wide strokes, from z0 to z1, centred on (x, y). */
  public function strokeText(text:String, height:Dimension, stroke:Dimension, z0:Dimension, z1:Dimension,
      mirror:Bool = false, x:Dimension = 0,
      y:Dimension = 0, rotation:Dimension = 0):cadkit.parametric.features.StrokeTextFeature {
    check();
    var feature = document.add(new cadkit.parametric.features.StrokeTextFeature(text, height.number(), stroke.number(),
      z0.number(), z1.number(),
      mirror, x.number(), y.number(), rotation.number()));
    bind(height, feature, "text.height");
    bind(stroke, feature, "text.stroke");
    return feature;
  }

  /** A cylinder on the line through `origin` along `axis`, between stations `from` and `to` along it. */
  public function cylinderAlong(origin:Vector, axis:Vector, radius:Dimension, from:Dimension,
      to:Dimension):CylinderAlongFeature {
    check();
    var feature = document.add(new CylinderAlongFeature(origin, axis, radius.number(), from.number(), to.number()));
    bind(radius, feature, "cylinder.radius");
    bind(from, feature, "cylinder.from");
    bind(to, feature, "cylinder.to");
    return feature;
  }

  /**
   * `target` less every tool in one step (one native multi-tool cut, so tools may overlap each other). `labels` name the tools
   * that have no label of their own; they are this step's sub-steps in the history.
   */
  /**
   * `target` with every tool cut away in one step. `labels`, when given, title the tools in the history (one per tool); faces
   * are named from the tools' own features either way, so label only cuts a person looks for.
   */
  public function cutAll(target:Feature, tools:Array<Feature>, ?labels:Array<String>):CutAllFeature {
    check();
    if (labels != null) {
      if (labels.length != tools.length) throw new ParametricError("cutAll needs one label per tool");
      for (i in 0...tools.length) if (tools[i].label == "") {
        tools[i].label = labels[i];
        nameAfterLabel(tools[i]);
      }
    }
    return document.add(new CutAllFeature(target, tools));
  }

  /** `target` with the holes `specs` describe cut in one step, each named by its spec. */
  public function holes(target:Feature, specs:Array<HoleSpec>):HolesFeature {
    check();
    return document.add(new HolesFeature(target, specs));
  }

  /** A ball of `radius` about `centre`, its poles on the vertical axis through it. */
  public function sphere(centre:Vector, radius:Dimension):cadkit.parametric.features.SphereFeature {
    check();
    var feature = document.add(new cadkit.parametric.features.SphereFeature(centre, radius.number()));
    bind(radius, feature, "sphere.radius");
    return feature;
  }

  /** A cylinder on the vertical axis through (`x`, `y`), from z0 to z1: a post, a bore, a counterbore. */
  public function cylinderZ(radius:Dimension, z0:Dimension, z1:Dimension, x:Float = 0, y:Float = 0):CylinderAlongFeature
    return cylinderAlong(new Vector(x, y, 0), Vector.Z(), radius, z0, z1);

  /** Several solids fused into one, in one step; a single solid is itself, with no step. */
  public function unionAll(parts:Array<Feature>):Feature {
    check();
    if (parts.length == 1) return parts[0];
    return document.add(new UnionAllFeature(parts));
  }

  /** A named datum frame (a reference-plane element) that placed features can be relative to. */
  public function datum(name:String, frame:Plane):ReferencePlaneElement {
    check();
    var element = document.createReferencePlane(name, frame);
    declaredDatums.push(element);
    return element;
  }

  /** The datum frames recorded so far, in order. */
  public function datums():Array<ReferencePlaneElement> return declaredDatums.copy();

  /**
   * `source` moved rigidly from its own frame into `frame` (relative to `datum` when given). The origin may be named
   * dimensions, so they drive where the body sits; the orientation is exact.
   */
  public function place(source:Feature, x:Dimension, y:Dimension, z:Dimension, xDirection:Vector, normal:Vector,
      ?datum:ReferencePlaneElement):PlaceFeature {
    check();
    var reference = datum == null ? null : new ElementReference(document.id, datum.id);
    var feature = document.add(new PlaceFeature(source,
      new Plane(new Vector(x.number(), y.number(), z.number()), xDirection, normal),
      reference));
    bind(x, feature, "place.x");
    bind(y, feature, "place.y");
    bind(z, feature, "place.z");
    return feature;
  }

  /** `source` moved rigidly into `frame` (relative to `datum` when given), all values fixed. */
  /** `source` moved by an assembly frame: its origin, and its rotation as the x direction and normal it carries the axes to. */
  public function placeFrame(source:Feature, frame:materia.assembly.AssemblyRecord.AssemblyFrame):PlaceFeature {
    var x = materia.assembly.AssemblyFrames.transformVector(frame, 1, 0, 0),
      z = materia.assembly.AssemblyFrames.transformVector(frame, 0, 0, 1);
    return place(source, frame.x, frame.y, frame.z, new Vector(x.x, x.y, x.z), new Vector(z.x, z.y, z.z));
  }

  public function placeIn(source:Feature, frame:Plane, ?datum:ReferencePlaneElement):PlaceFeature
    return place(source, frame.origin.x, frame.origin.y, frame.origin.z, frame.xDirection, frame.normal, datum);

  public function rotate(source:Feature, pivot:Vector, axis:Vector, angle:Dimension):RotationFeature {
    check();
    var feature = document.add(new RotationFeature(source, pivot, axis, angle.number()));
    bind(angle, feature, "rotation.angle");
    return feature;
  }

  public function mirror(source:Feature, planeOrigin:Vector, planeNormal:Vector, mode:String = "copy"):MirrorFeature {
    check();
    return document.add(new MirrorFeature(source, planeOrigin, planeNormal, mode));
  }

  public function revolve(source:Feature, origin:Vector, axis:Vector, angle:Dimension):RevolveFeature {
    check();
    var feature = document.add(new RevolveFeature(source,
      origin.x,
      origin.y,
      origin.z,
      axis.x,
      axis.y,
      axis.z,
      angle.number()));
    bind(angle, feature, "revolve.angle");
    return feature;
  }

  public function loft(sections:Array<Feature>, ruled:Bool = false):LoftFeature {
    check();
    return document.add(new LoftFeature(sections, ruled));
  }

  public function sweep(profile:Feature, path:Feature):SweepFeature {
    check();
    return document.add(new SweepFeature(profile, path));
  }

  public function offset(source:Feature, distance:Dimension):OffsetFeature {
    check();
    var feature = document.add(new OffsetFeature(source, distance.number()));
    bind(distance, feature, "offset.distance");
    return feature;
  }

  public function shell(source:Feature, thickness:Dimension, selection:SelectionRecipe):ShellFeature {
    check();
    var feature = document.add(new ShellFeature(source, thickness.number(), selection));
    bind(thickness, feature, "shell.thickness");
    return feature;
  }

  public function project(source:Feature, target:Feature, direction:Vector):ProjectFeature {
    check();
    return document.add(new ProjectFeature(source, target, direction));
  }

  public function fillet(source:Feature, radius:Dimension, selection:SelectionRecipe):FilletFeature {
    check();
    var feature = document.add(new FilletFeature(source, radius.number(), null, null, selection));
    bind(radius, feature, "fillet.radius");
    return feature;
  }

  public function chamfer(source:Feature, distance:Dimension, selection:SelectionRecipe):ChamferFeature {
    check();
    var feature = document.add(new ChamferFeature(source, distance.number(), null, null, selection));
    bind(distance, feature, "chamfer.distance");
    return feature;
  }

  public function output(feature:Feature):Void {
    check();
    document.setOutput(feature);
  }

  public function unsupported(operation:String):Feature {
    check();
    throw new ParametricError("operation cannot be recorded: " + operation);
  }

  /**
   * The identity of the steps recorded so far, without evaluating them: the canonical digest of the document as saved
   * (`materia.project.CanonicalJson`), so two recordings of the same steps have the same digest whatever wrote them.
   */
  public function digest():String {
    check();
    document.outputFeature();
    return materia.project.CanonicalJson.digest(cadkit.parametric.DocumentCodec.record(document));
  }

  /** Recompute and transfer ownership to the caller. */
  public function finish():Document {
    check();
    try {
      document.outputFeature();
      document.recompute();
      finished = true;
      return document;
    } catch (error:Dynamic) {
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

  public static function build(callback:DocumentBuilder->Void):Document {
    var builder = new DocumentBuilder();
    try {
      callback(builder);
      return builder.finish();
    } catch (error:Dynamic) {
      builder.close();
      throw error;
    }
  }
}
