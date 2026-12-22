package cadkit.parametric.recording;

import std.text.StringBuilder;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.Document;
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
import cadkit.sheetmetal.SheetBaseFeature;
import cadkit.sheetmetal.SheetFeature;
import cadkit.sheetmetal.SheetEdgeFlangeFeature;
import cadkit.sheetmetal.SheetEdgeFeature.SheetSelectedEdge;
import cadkit.sheetmetal.SheetHemFeature;
import cadkit.sheetmetal.SheetRipFeature;
import cadkit.sheetmetal.SheetCutFeature;
import cadkit.sheetmetal.SheetHolesFeature;
import cadkit.sheetmetal.SheetCornerFeature;
import cadkit.sheetmetal.SheetEdgeReference;
import cadkit.sheetmetal.CornerJoin;
import cadkit.sheetmetal.CornerRelief;
import cadkit.sheetmetal.HemSpec;
import cadkit.sheetmetal.LengthSpec;
import cadkit.sheetmetal.FlangePosition;
import cadkit.sheetmetal.ReliefType;
import cadkit.sheetmetal.ReliefSizing;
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

  @:allow(cadkit.parametric.recording)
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
    return DocumentBuilderSketches.rectangle(this, document, width, height, plane);
  }

  public function roundedRectangle(width:Dimension, height:Dimension, radius:Dimension, ?plane:Plane):SketchFeature {
    check();
    return DocumentBuilderSketches.roundedRectangle(this, document, width, height, radius, plane);
  }

  public function circle(radius:Dimension, ?plane:Plane):SketchFeature {
    check();
    return DocumentBuilderSketches.circle(this, document, radius, plane);
  }

  public function slot(length:Dimension, width:Dimension, ?plane:Plane):SketchFeature {
    check();
    return DocumentBuilderSketches.slot(this, document, length, width, plane);
  }

  /** Base stock from one closed constrained-sketch region, with an optional shared thickness dimension. */
  public function sheetBase(source:ConstrainedSketchFeature,
      stock:SheetMaterial,
      ?thickness:Dimension,
      side:SheetSide = A):SheetBaseFeature {
    check();
    return DocumentBuilderSheetMetal.sheetBase(this, document, source, stock, thickness, side);
  }

  /** Through-wall cut from an exact constrained sketch on the chosen sheet side. */
  public function sheetCut(source:SheetFeature,
      profile:ConstrainedSketchFeature, wall:Int, side:SheetSide = A):SheetCutFeature {
    check();
    return DocumentBuilderSheetMetal.sheetCut(document, source, profile, wall, side);
  }

  /** Holes cut in the developed blank, on whichever walls each passes through square (see `SheetHolesFeature`). */
  public function sheetHoles(source:SheetFeature, holes:Array<HoleSpec>):SheetHolesFeature {
    check();
    return DocumentBuilderSheetMetal.sheetHoles(document, source, holes);
  }

  /** Cut the child-side seam of one permanent bend without deleting its allowance strip. */
  public function sheetRip(source:SheetFeature, bend:Int):SheetRipFeature {
    check();
    return DocumentBuilderSheetMetal.sheetRip(document, source, bend);
  }

  /** Close two graph-owned flange ends, with shared gap, relief and optional overlap dimensions. */
  public function sheetCorner(source:SheetFeature,
      first:SheetEdgeReference,
      second:SheetEdgeReference,
      gap:Dimension,
      relief:CornerRelief,
      reliefSize:Dimension,
      join:CornerJoin = Gap,
      ?overlap:Dimension):SheetCornerFeature {
    check();
    return DocumentBuilderSheetMetal.sheetCorner(this, document, source, first, second, gap, relief, reliefSize, join,
      overlap);
  }

  /** Return hem on selected wall sides (`SheetEdgeReference.fromFace` turns a pick into one), with one shared straight-return dimension. */
  public function sheetHem(source:SheetFeature,
      edges:Array<SheetEdgeReference>,
      spec:HemSpec,
      length:Dimension,
      side:SheetSide = A):SheetHemFeature {
    check();
    return DocumentBuilderSheetMetal.sheetHem(this, document, source, edges, spec, length, side);
  }

  /** Flange selected wall sides, with shared length/angle dimensions and an optional explicit radius. */
  public function sheetEdgeFlange(source:SheetFeature,
      edges:Array<SheetEdgeReference>,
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
      reliefDepth:Float = 0):SheetEdgeFlangeFeature {
    check();
    return DocumentBuilderSheetMetal.sheetEdgeFlange(this, document, source, edges, length, angle, radius, lengthSpec,
      position, offset, gap1, gap2, extend1, extend2, reliefType, reliefSizing, reliefWidth, reliefDepth);
  }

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
      reliefDepth:Float = 0):SheetEdgeFlangeFeature {
    check();
    return DocumentBuilderSheetMetal.sheetFlange(this, document, source, edges, length, angle, radius, lengthSpec,
      position, offset, gap1, gap2, extend1, extend2, reliefType, reliefSizing, reliefWidth, reliefDepth);
  }

  /**
   * One closed polygon as a constrained sketch with every vertex fixed, in `plane` (XY when omitted). Edge `i` runs from point
   * `i` to point `i + 1` and is the entity `e<i>`, so a sheet base made from it names that wall edge `sketch:e<i>`.
   */
  public function polygonSketch(points:Array<Vector>, ?plane:Plane):ConstrainedSketchFeature {
    check();
    return DocumentBuilderSketches.polygonSketch(this, document, points, plane);
  }

  /**
   * One closed profile of straight edges, arcs and splines that code computed, in `plane` (XY when omitted): consecutive edges meet end to
   * start, nothing is solved. A `Named` edge keeps its name, any other edge `i` is `e<i>`; the face an extrude or revolve of
   * the profile makes from an edge is `sweptFace(sweep, edge)`. `dimensions` are shown beside it.
   */
  public function profile(edges:Array<ProfileEdge>, ?plane:Plane, ?dimensions:Array<ProfileDimension>):ProfileFeature {
    check();
    return DocumentBuilderSketches.profile(document, edges, plane, dimensions);
  }

  /**
   * The name, within `sweep` (an extrude or revolve of a `profile`), of the face it makes from the profile's edge `edge`:
   * the name a thread or surface detail on that face takes.
   */
  public static function sweptFace(sweep:Feature, edge:String):String
    return DocumentBuilderSketches.sweptFace(sweep, edge);

  /** Circles of one radius at fixed centres, as a constrained sketch in `plane` (XY when omitted); circle `i` is the entity `c<i>`. */
  public function circlesSketch(centres:Array<Vector>, radius:Float, ?plane:Plane):ConstrainedSketchFeature {
    check();
    return DocumentBuilderSketches.circlesSketch(this, document, centres, radius, plane);
  }

  /** Record a constrained sketch and bind dimension constraint IDs to named parameters. */
  public function constrainedSketch(sketch:ConstrainedSketch,
      dimensions:Map<String, NamedParameter>):ConstrainedSketchFeature {
    check();
    return DocumentBuilderSketches.constrainedSketch(this, document, sketch, dimensions);
  }

  public function attachedConstrainedSketch(sketch:ConstrainedSketch,
      support:Feature,
      selection:SelectionRecipe,
      xDirection:Vector,
      dimensions:Map<String, NamedParameter>,
      offset:Float = 0,
      flip:Bool = false):ConstrainedSketchFeature {
    check();
    return DocumentBuilderSketches.attachedConstrainedSketch(document, sketch, support, selection, xDirection,
      dimensions, offset, flip);
  }

  /** A block from the origin to (`width`, `depth`, `height`): `block` with every axis starting at the origin. */
  public function box(width:Dimension, depth:Dimension, height:Dimension):BlockFeature
    return block(width, depth, height, [BlockFeature.MIN, BlockFeature.MIN, BlockFeature.MIN]);

  /** A cylinder up +Z from the origin: `cylinderAlong` the Z axis from 0 to `height`. */
  public function cylinder(radius:Dimension, height:Dimension):CylinderAlongFeature
    return cylinderAlong(new Vector(), Vector.Z(), radius, 0, height);

  public function wire(source:Feature):WireFeature {
    check();
    return DocumentBuilderSketches.wire(document, source);
  }

  public function polyline(points:Array<Vector>, closed:Bool = false):PolylineFeature {
    check();
    return DocumentBuilderSketches.polyline(document, points, closed);
  }

  public function grid(source:Feature,
      columns:Int, rows:Int, spacingX:Dimension, spacingY:Dimension):GridFeature {
    check();
    return DocumentBuilderFeatures.grid(this, document, source, columns, rows, spacingX, spacingY);
  }

  public function linearPattern(source:Feature,
      count:Dimension,
      spacing:Dimension,
      direction:Vector,
      ?secondCount:Dimension,
      ?secondSpacing:Dimension,
      ?secondDirection:Vector):LinearPatternFeature {
    check();
    return DocumentBuilderFeatures.linearPattern(this, document, source, count, spacing, direction, secondCount,
      secondSpacing, secondDirection);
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
    return DocumentBuilderFeatures.polarPattern(this, document, source, count, radius, angularSpan, axisOrigin,
      axisDirection, radialDirection, orientInstances, startAngle);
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
    return DocumentBuilderHoles.blindHole(this, document, target, selection, xDirection, x, y, diameter, depth, offset,
      flipped);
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
    return DocumentBuilderHoles.throughHole(this, document, target, selection, xDirection, x, y, diameter, offset,
      flipped);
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
    return DocumentBuilderHoles.blindCounterbore(this, document, target, selection, xDirection, x, y, diameter, depth,
      recessDiameter, recessDepth, offset, flipped);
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
    return DocumentBuilderHoles.throughCounterbore(this, document, target, selection, xDirection, x, y, diameter,
      recessDiameter, recessDepth, offset, flipped);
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
    return DocumentBuilderHoles.blindCountersink(this, document, target, selection, xDirection, x, y, diameter, depth,
      mouthDiameter, includedAngle, offset, flipped);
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
    return DocumentBuilderHoles.throughCountersink(this, document, target, selection, xDirection, x, y, diameter,
      mouthDiameter, includedAngle, offset, flipped);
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
    return DocumentBuilderFeatures.extrude(this, document, source, amount, direction, reversed, symmetric);
  }

  public function pocket(target:Feature, profile:Feature, depth:Dimension):PocketFeature {
    check();
    return DocumentBuilderFeatures.pocket(this, document, target, profile, depth);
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
    return DocumentBuilderSketches.polygon(document, points, plane);
  }

  /**
   * A block of sizes x, y, z against the origin: centred in x and y and resting on z = 0 unless `align` says otherwise
   (`BlockFeature.MIN`, `CENTRE` or `MAX` per axis). Sizes may be named dimensions.
   */
  public function block(x:Dimension, y:Dimension, z:Dimension, ?align:Array<String>):BlockFeature {
    check();
    return DocumentBuilderFeatures.block(this, document, x, y, z, align);
  }

  /** An axis-aligned box between two corners; any extent may be a named dimension. */
  public function boxBetween(x0:Dimension, x1:Dimension, y0:Dimension, y1:Dimension, z0:Dimension,
      z1:Dimension):BoxBetweenFeature {
    check();
    return DocumentBuilderFeatures.boxBetween(this, document, x0, x1, y0, y1, z0, z1);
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
    return DocumentBuilderFeatures.strokeText(this, document, text, height, stroke, z0, z1, mirror, x, y, rotation);
  }

  /** A cylinder on the line through `origin` along `axis`, between stations `from` and `to` along it. */
  public function cylinderAlong(origin:Vector, axis:Vector, radius:Dimension, from:Dimension,
      to:Dimension):CylinderAlongFeature {
    check();
    return DocumentBuilderFeatures.cylinderAlong(this, document, origin, axis, radius, from, to);
  }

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
    return DocumentBuilderHoles.holes(document, target, specs);
  }

  /** A ball of `radius` about `centre`, its poles on the vertical axis through it. */
  public function sphere(centre:Vector, radius:Dimension):cadkit.parametric.features.SphereFeature {
    check();
    return DocumentBuilderFeatures.sphere(this, document, centre, radius);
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
    return DocumentBuilderFeatures.place(this, document, source, x, y, z, xDirection, normal, datum);
  }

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
    return DocumentBuilderFeatures.rotate(this, document, source, pivot, axis, angle);
  }

  public function mirror(source:Feature, planeOrigin:Vector, planeNormal:Vector, mode:String = "copy"):MirrorFeature {
    check();
    return document.add(new MirrorFeature(source, planeOrigin, planeNormal, mode));
  }

  public function revolve(source:Feature, origin:Vector, axis:Vector, angle:Dimension):RevolveFeature {
    check();
    return DocumentBuilderFeatures.revolve(this, document, source, origin, axis, angle);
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
    return DocumentBuilderFeatures.offset(this, document, source, distance);
  }

  public function shell(source:Feature, thickness:Dimension, selection:SelectionRecipe):ShellFeature {
    check();
    return DocumentBuilderFeatures.shell(this, document, source, thickness, selection);
  }

  public function project(source:Feature, target:Feature, direction:Vector):ProjectFeature {
    check();
    return document.add(new ProjectFeature(source, target, direction));
  }

  public function fillet(source:Feature, radius:Dimension, selection:SelectionRecipe):FilletFeature {
    check();
    return DocumentBuilderFeatures.fillet(this, document, source, radius, selection);
  }

  public function chamfer(source:Feature, distance:Dimension, selection:SelectionRecipe):ChamferFeature {
    check();
    return DocumentBuilderFeatures.chamfer(this, document, source, distance, selection);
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

  public static function build(callback:DocumentBuilder->Void):Document {
    var builder = new DocumentBuilder();
    try {
      callback(builder);
      return builder.finish();
    } catch (error:Exception) {
      builder.close();
      throw error;
    }
  }
}
