package machinekit.motion;

import cadkit.InertiaTensor;
import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.ConnectorRole;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import machinekit.motion.LinearRailProfile.LinearRailProfileSpec;
import materia.assembly.AssemblyFrames;

/**
 * A cut length of profile rail for a catalogue carriage. Its drawing is one of two, chosen explicitly and saved with
 * it: `nominal`, the catalogue section with grooves (`ProfileRailShapes`), or `measured`, the running section taken
 * from the pinned HIWIN CAD (HG rails). The drawing changes neither its part number nor its datasheet mass. Mounting
 * holes are counterbored from the rail table and expose named connectors. CAD frame: the cross-section is centred
 * on x=0, spans y=-railHeight..0, and runs along +Z.
 */
class LinearRail extends MachineComponent {
  public static inline var NOMINAL = "nominal";
  public static inline var MEASURED = "measured";

  /** Runs along +Z with its top (+Y) up, whatever its cut length. */
  override public function presentationView():Null<machinekit.component.ComponentView
    > return machinekit.component.ComponentView.lengthAlongZ();

  public final spec:LinearRailProfileSpec;
  public final length:Float;
  public final holePositions:Array<Float>;
  /** `NOMINAL` or `MEASURED`. */
  public final drawing:String;

  /**
	 * The rail for carriage `profile`, drawn `measured` where the pinned CAD has its section and `nominal` otherwise,
	 * unless `drawing` says which.
	 */
  public static function metric(profile:String, length:Float, ?drawing:String):LinearRail {
    var spec = LinearRailSystem.catalog().get(profile);
    return new LinearRail(spec, length, drawing == null ? (hasMeasuredSection(spec) ? MEASURED : NOMINAL) : drawing);
  }

  public static function custom(spec:LinearRailProfileSpec, length:Float):LinearRail return new LinearRail(
    spec,
    length,
    NOMINAL,
    true
  );

  public static function hasMeasuredSection(spec:LinearRailProfileSpec):Bool return HgReferenceData
    .rails().indexOf(spec.rail) >= 0;

  function new(spec:LinearRailProfileSpec, length:Float, drawing:String, codeOnly:Bool = false) {
    if (!(length > 2 * spec.railEndMargin)) throw 'Linear rail length must exceed twice the end margin';
    if (!(spec.railWidth > 0) || !(spec.railHeight > 0) || !(spec.railHolePitch > 0)
      || !(spec.railEndMargin > 0)) throw 'Linear rail profile "${spec.designation}" has invalid rail dimensions';
    if (drawing != NOMINAL && drawing != MEASURED) throw 'Unknown linear rail drawing "$drawing"';
    if (drawing == MEASURED && !hasMeasuredSection(spec)) throw 'No measured section for rail ${spec.rail}';
    var lengthText = Dimension.format(length);
    super(
      codeOnly ? customDesignation("LINEAR-RAIL", {spec:spec, length:length}) : '${spec.family}-${spec.rail}-L$lengthText',
      '${spec.family} ${spec.rail} profile rail, $lengthText mm long',
      "steel",
      codeOnly
    );
    if (codeOnly) addFacet(new machinekit.component.ProcurementIntent(Buy(null, null, null)));
    if (spec.ratings.length > 0 && spec.ratings[0].source != null && StringTools.trim(spec.ratings[0].source).length > 0)
      addFacet(new machinekit.component.EngineeringMetadata(new ComponentValues()
      .setToken("ratingsBasis", "Catalog").setToken("errorsBasis", "Assumed")
      .setToken("source", spec.ratings[0].source)));
    this.spec = spec;
    this.length = length;
    this.drawing = drawing;
    holePositions = [];
    var position = spec.railEndMargin;
    while (position <= length - spec.railEndMargin + 1e-9) {
      holePositions.push(position);
      position += spec.railHolePitch;
    }
    for (z in holePositions) if (z < spec.railBore.counterbore / 2
      || z > length - spec.railBore.counterbore / 2) throw 'Rail ${spec.rail} counterbore crosses its cut end';
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, 0));
    // The face the rail is bolted down by, at its start: +Y (a connector's axis) up into the rail, +Z along it.
    addConnector("base", Mount, AssemblyFrames.translation(0, -spec.railHeight, 0));
    for (i in 0...holePositions.length) addConnector(
      'mount${i + 1}',
      Mount,
      AssemblyFrames.alongY(0, 0, holePositions[i], 0, 1, 0)
    );
    // Datasheet mass per metre, centred on the section's bounding box.
    var kg = spec.railMassKgPerMetre * length / 1000, w = spec.railWidth, h = spec.railHeight;
    declareMass(
      kg,
      new Vector(0, -h / 2, length / 2),
      new InertiaTensor(
        kg * (h * h + length * length) / 12,
        0,
        0,
        kg * (w * w + length * length) / 12,
        0,
        kg * (w * w + h * h) / 12
      )
    );
  }

  /** The rail table's counterbored mounting hole. */
  public function mountingHole(): {
    diameter: Float,
    counterboreDiameter: Float,
    counterboreDepth: Float,
    reference: String
  } return {
    diameter: spec.railBore.through,
    counterboreDiameter: spec.railBore.counterbore,
    counterboreDepth: spec.railBore.depth,
    reference: LinearRailSystem.catalog().metadata(spec.designation).source
  };

  public function mountingConnectors():Array<machinekit.component.Connector
    > return [for (index in 0...holePositions.length) connector('mount${index+1}')];

  /**
	 * The bottom face the rail is bolted down by: the counterbored holes along it, for the catalogue screw. The screw bears
	 * on the counterbore floor, so the grip is the rail's height less the counterbore depth.
	 */
  override public function fasteningFaces():Array<machinekit.component.BoltedFace> {
    var mounting = spec.railMountScrew;
    if (mounting == null || mounting.size == null) throw "Invalid rail mounting screw";
    var bore = spec.railBore;
    var frame = machinekit.component.BoltedFace.frameOf({x: 0, y: -spec.railHeight, z: 0}, {x: 0, y: 1, z: 0}, {x: 1, y: 0, z: 0});
    // The face's y axis runs along -Z of the rail.
    return [machinekit.component.BoltedFace.clamped(
      "base",
      frame,
      [for (z in holePositions) {x: 0.0, y: -z}],
      bore.through,
      spec.railHeight - bore.depth,
      mounting.size,
      {diameter: bore.counterbore, depth: bore.depth}
    )];
  }

  public function mountingThread():cadkit.threads.ThreadSpec {
    var mounting = spec.railMountScrew;
    if (mounting == null || mounting.size == null || !Math.isFinite(mounting.length)
      || mounting.length <= 0) throw "Invalid rail mounting screw";
    var screw = machinekit.standard.SocketHeadCapScrew.catalog().get(mounting.size);
    return machinekit.standard.FastenerThreads.metric(screw.diameter, screw.pitch).mating();
  }

  override public function hasGeometry():Bool return true;

  /** The envelope is the plain section; each drawing is drilled with the counterbored mounting holes. */
  override public function record(b:cadkit.parametric.recording.DocumentBuilder, detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    machinekit.component.PartRecordings.recipeInputs(this, b);
    if (detail == Envelope) return ProfileRailShapes.envelope(b, spec.railWidth, -spec.railHeight, spec.railHeight, 0, length, "base", "top");
    if (drawing == NOMINAL) return ProfileRailShapes.rail(b, spec, length, holePositions);
    return b.label(b.holes(measuredRail(b, spec.rail, length), ProfileRailShapes.railHoles(spec, holePositions)), "Mounting holes");
  }

  /**
   * The undrilled running section of HG rail `rail` from the pinned CAD, `length` long along +Z. Supplier STEP endpoints
   * differ by up to 0.00000024 mm (HGR45R): each edge starts where the one before ends, so segments weld within that
   * tolerance, never across a gap.
   */
  public static function measuredRail(b:cadkit.parametric.recording.DocumentBuilder, rail:String, length:Float):cadkit.parametric.Feature {
    if (!Math.isFinite(length) || !(length > 0)) throw 'Rail $rail needs a finite positive length';
    var section = HgReferenceData.section(rail), first = new Vector(section[0][0], section[0][1]), current = first;
    var edges:Array<cadkit.parametric.recording.DocumentBuilder.OutlineEdge> = [];
    for (i in 0...section.length) {
      var s = section[i], end = i == section.length - 1 ? first : new Vector(s[2], s[3]);
      if (Math.abs(current.x - s[0]) > 1e-6 || Math.abs(current.y - s[1]) > 1e-6) throw 'Disconnected $rail section';
      edges.push(s.length == 4 ? Straight(current, end) : arcThrough(current, new Vector(s[4], s[5]), end));
      current = end;
    }
    return b.label(b.extrude(b.outlineSketch(edges, ProfileRailShapes.sectionAt(0)), length), "Measured section");
  }

  /** The measured section as a solid, for audits that compare it with the supplier CAD. The caller closes it. */
  public static function measuredSection(rail:String, length:Float):Part
    return machinekit.component.PartRecordings.evaluate(b -> measuredRail(b, rail, length));

  /** The arc from `start` through `middle` to `end`, about the centre of the circle through all three. */
  static function arcThrough(start:Vector, middle:Vector, end:Vector):cadkit.parametric.recording.DocumentBuilder.OutlineEdge {
    var ax = start.x, ay = start.y, bx = middle.x, by = middle.y, cx = end.x, cy = end.y;
    var d = 2 * (ax * (by - cy) + bx * (cy - ay) + cx * (ay - by));
    if (Math.abs(d) < 1e-12) return Straight(start, end);
    var a2 = ax * ax + ay * ay, b2 = bx * bx + by * by, c2 = cx * cx + cy * cy;
    var ox = (a2 * (by - cy) + b2 * (cy - ay) + c2 * (ay - by)) / d, oy = (a2 * (cx - bx) + b2 * (ax - cx) + c2 * (bx - ax)) / d;
    // Counter-clockwise when the end lies to the left of the line from start through middle.
    var clockwise = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax) < 0;
    return Arc(new Vector(ox, oy), Math.sqrt((ax - ox) * (ax - ox) + (ay - oy) * (ay - oy)), Math.atan2(ay - oy, ax - ox), Math.atan2(cy - oy,
      cx - ox), clockwise);
  }

  private static final recipeTypeCache = new machinekit.cache.Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> new ComponentType(
      "machinekit.motion.linear-rail",
      [
        ComponentRecipeSupport.catalog("profile", LinearRailSystem.catalog(), "MGN12C"),
        ComponentRecipeSupport.length("length", 100),
        ComponentRecipeSupport.choice("geometry", [NOMINAL, MEASURED], NOMINAL)
      ],
      v -> new LinearRail(LinearRailSystem.catalog().get(v.token("profile")), v.number("length"), v.token("geometry")),
      false,
      false,
      ["geometry"]
    ).numbered(v -> {
      var profile = v.token("profile");
      var rail = LinearRailSystem.catalog().get(profile).rail;
      return rail + "-" + Dimension.format(v.number("length")) + "-" + profile;
    }).procured(_ -> Buy(null, null, null)));
  }

  override public function componentType():Null<ComponentType> return codeOnly ? null : recipeType();

  override public function values():ComponentValues {
    return new ComponentValues().setToken("profile", this.spec.designation).setNumber("length", this.length).setToken(
      "geometry",
      drawing
    ).setToken(
      "material",
      materialSpec()
    );
  }

}
