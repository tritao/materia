package materia.machine.motion;

import materia.assembly.AssemblyFrames;
import materia.cad.InertiaTensor;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.ConnectorRole;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.motion.LinearRailProfile.LinearRailProfileSpec;
import std.thread.Once;

/**
 * A cut length of profile rail for a catalogue carriage. Its drawing is one of two, chosen explicitly and saved with
 * it: `nominal`, the catalogue section with grooves (`ProfileRailShapes`), or `measured`, the running section taken
 * from the pinned HIWIN CAD (HG rails). The drawing changes neither its part number nor its datasheet mass. Mounting
 * holes are counterbored from the rail table and expose named connectors. CAD frame: the cross-section is centred
 * on x=0, spans y=-railHeight..0, and runs along +Z.
 */
class LinearRail extends MachineComponent {
  public static inline final NOMINAL = "nominal";
  public static inline final MEASURED = "measured";

  /** Runs along +Z with its top (+Y) up, whatever its cut length. */
  override public function presentationView():Null<materia.machine.component.ComponentView> return materia.machine
    .component.ComponentView
    .lengthAlongZ();

  public final holePositions:Array<Float>;
  /** `NOMINAL` or `MEASURED`. */
  public final drawing:String;

  /**
   * The rail for carriage `profile`, drawn `measured` where the pinned CAD has its section and `nominal` otherwise,
   * unless `drawing` says which.
   */
  public static function metric(profile:String, length:Float, ?drawing:String):LinearRail {
    final spec = LinearRailSystem.catalog().get(profile);
    return LinearRail(spec, length, drawing ?? (if (hasMeasuredSection(spec)) MEASURED else NOMINAL));
  }

  public static function custom(spec:LinearRailProfileSpec, length:Float):LinearRail return LinearRail(spec,
    length,
    NOMINAL,
    true);

  public static function hasMeasuredSection(spec:LinearRailProfileSpec):Bool return HgReferenceData.rails()
    .contains(spec.rail);

  function new(public final spec:LinearRailProfileSpec, public final length:Float, drawing:String,
      codeOnly:Bool = false) {
    if (!(length > 2 * spec.railEndMargin)) throw 'Linear rail length must exceed twice the end margin';
    if (!(spec.railWidth > 0) || !(spec.railHeight > 0) || !(spec.railHolePitch > 0)
      || !(spec.railEndMargin > 0)) {
      throw 'Linear rail profile "${spec.designation}" has invalid rail dimensions';
    }
    if (drawing != NOMINAL && drawing != MEASURED) throw 'Unknown linear rail drawing "$drawing"';
    if (drawing == MEASURED && !hasMeasuredSection(spec)) throw 'No measured section for rail ${spec.rail}';
    final lengthText = Dimension.format(length);
    super(codeOnly ? MachineComponent.customDesignation("LINEAR-RAIL",
      {spec: spec, length: length}) : '${spec.family}-${spec.rail}-L$lengthText',
      '${spec.family} ${spec.rail} profile rail, $lengthText mm long',
      "steel",
      codeOnly);
    this.drawing = drawing;
    holePositions = [];
    if (codeOnly) addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null)));
    if (spec.ratings.length > 0 && spec.ratings[0].source != null
      && spec.ratings[0].source.trim() != "") {
      addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
        .setToken("ratingsBasis", "Catalog").setToken("errorsBasis", "Assumed")
        .setToken("source", spec.ratings[0].source)));
    }
    var position = spec.railEndMargin;
    while (position <= length - spec.railEndMargin + 1e-9) {
      holePositions.push(position);
      position += spec.railHolePitch;
    }
    for (z in holePositions) {
      if (z < spec.railBore.counterbore / 2
        || z > length - spec.railBore.counterbore / 2) {
        throw 'Rail ${spec.rail} counterbore crosses its cut end';
      }
    }
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, 0));
    // The face the rail is bolted down by, at its start: +Y (a connector's axis) up into the rail, +Z along it.
    addConnector("base", Mount, AssemblyFrames.translation(0, -spec.railHeight, 0));
    for (i in 0...holePositions.length) {
      addConnector('mount${i + 1}',
        Mount,
        AssemblyFrames.alongY(0, 0, holePositions[i], 0, 1, 0));
    }
    // Datasheet mass per metre, centred on the section's bounding box.
    final kg = spec.railMassKgPerMetre * length / 1000;
    final w = spec.railWidth;
    final h = spec.railHeight;
    declareMass(kg,
      Vector(0, -h / 2, length / 2),
      InertiaTensor(kg * (h * h + length * length) / 12,
      0,
      0,
      kg * (w * w + length * length) / 12,
      0,
      kg * (w * w + h * h) / 12));
  }

  /** The rail table's counterbored mounting hole. */
  public function mountingHole():{
    diameter:Float,
    counterboreDiameter:Float,
    counterboreDepth:Float,
    reference:String
  } return {
    diameter: spec.railBore.through,
    counterboreDiameter: spec.railBore.counterbore,
    counterboreDepth: spec.railBore.depth,
    reference: LinearRailSystem.catalog().metadata(spec.designation).source
  };

  public function mountingConnectors():Array<materia.machine.component.Connector> return [for (index in 0..
    .holePositions
    .length) connector('mount${index+1}')];

  /**
   * The bottom face the rail is bolted down by: the counterbored holes along it, for the catalogue screw. The screw bears
   * on the counterbore floor, so the grip is the rail's height less the counterbore depth.
   */
  override public function fasteningFaces():Array<materia.machine.component.BoltedFace> {
    final mounting = spec.railMountScrew;
    if (mounting == null || mounting.size == null) throw "Invalid rail mounting screw";
    final bore = spec.railBore;
    final frame = materia.machine.component.BoltedFace.frameOf({x: 0, y: -spec.railHeight, z: 0}, {x: 0, y: 1, z: 0}, {
      x: 1,
      y: 0,
      z: 0
    });
    // The face's y axis runs along -Z of the rail.
    return [materia.machine.component.BoltedFace.clamped("base",
      frame,
      [for (z in holePositions) {x: 0.0, y: -z}],
      bore.through,
      spec.railHeight - bore.depth, {size: mounting.size, recess: {diameter: bore.counterbore, depth: bore.depth}})];
  }

  public function mountingThread():materia.cad.threads.ThreadSpec {
    final mounting = spec.railMountScrew;
    if (mounting == null || mounting.size == null || !Math.isFinite(mounting.length)
      || mounting.length <= 0) {
      throw "Invalid rail mounting screw";
    }
    final screw = materia.machine.standard.SocketHeadCapScrew.catalog().get(mounting.size);
    return materia.machine.standard.FastenerThreads.metric(screw.diameter, screw.pitch).mating();
  }

  override public function hasGeometry():Bool return true;

  /** The envelope is the plain section; each drawing is drilled with the counterbored mounting holes. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    if (detail == Envelope) {
      return ProfileRailShapes.envelope(b, {
        width: spec.railWidth,
        bottom: -spec.railHeight,
        height: spec.railHeight,
        z0: 0,
        z1: length,
        bottomName: "base",
        topName: "top"
      });
    }
    if (drawing == NOMINAL) return ProfileRailShapes.rail(b, spec, length, holePositions);
    return b.label(b.holes(measuredRail(b, spec.rail, length), ProfileRailShapes.railHoles(spec, holePositions)),
      "Mounting holes");
  }

  /**
   * The undrilled running section of HG rail `rail` from the pinned CAD, `length` long along +Z. Supplier STEP endpoints
   * differ by up to 0.00000024 mm (HGR45R): each edge starts where the one before ends, so segments weld within that
   * tolerance, never across a gap.
   */
  public static function measuredRail(b:materia.cad.parametric.recording.DocumentBuilder, rail:String,
      length:Float):materia.cad.parametric.Feature {
    if (!Math.isFinite(length) || !(length > 0)) throw 'Rail $rail needs a finite positive length';
    final section = HgReferenceData.section(rail);
    final first = Vector(section[0][0], section[0][1]);
    var current = first;
    final edges:Array<materia.cad.parametric.features.ProfileFeature.ProfileEdge> = [];
    for (i in 0...section.length) {
      final s = section[i];
      final end = i == section.length - 1 ? first : Vector(s[2], s[3]);
      if (Math.abs(current.x - s[0]) > 1e-6 || Math.abs(current.y - s[1]) > 1e-6) throw 'Disconnected $rail section';
      edges.push(s.length == 4 ? Straight(current, end) : arcThrough(current, Vector(s[4], s[5]), end));
      current = end;
    }
    return b.label(b.extrude(b.profile(edges, ProfileRailShapes.sectionAt(0)), length), "Measured section");
  }

  /** The measured section as a solid, for audits that compare it with the supplier CAD. The caller closes it. */
  public static function measuredSection(rail:String, length:Float):Part
    return materia.machine.component.PartRecordings.evaluate(b -> measuredRail(b, rail, length));

  /** The arc from `start` through `middle` to `end`, about the centre of the circle through all three. */
  static function arcThrough(start:Vector, middle:Vector,
      end:Vector):materia.cad.parametric.features.ProfileFeature.ProfileEdge {
    final ax = start.x;
    final ay = start.y;
    final bx = middle.x;
    final by = middle.y;
    final cx = end.x;
    final cy = end.y;
    final d = 2 * (ax * (by - cy) + bx * (cy - ay) + cx * (ay - by));
    if (Math.abs(d) < 1e-12) return Straight(start, end);
    final a2 = ax * ax + ay * ay;
    final b2 = bx * bx + by * by;
    final c2 = cx * cx + cy * cy;
    final ox = (a2 * (by - cy) + b2 * (cy - ay) + c2 * (ay - by)) / d;
    final oy = (a2 * (cx - bx) + b2 * (ax - cx) + c2 * (bx - ax)) / d;
    // Counter-clockwise when the end lies to the left of the line from start through middle.
    final clockwise = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax) < 0;
    return Arc(Vector(ox, oy), Math.sqrt((ax - ox) * (ax - ox) + (ay - oy) * (ay - oy)),
      Math.atan2(ay - oy, ax - ox), Math.atan2(cy - oy,
      cx - ox), clockwise);
  }

  private static final recipeTypeCache = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.motion.linear-rail",
      [
        ComponentRecipeSupport.catalog("profile", LinearRailSystem.catalog(), "MGN12C"),
        ComponentRecipeSupport.length("length", 100),
        ComponentRecipeSupport.choice("geometry", [NOMINAL, MEASURED], NOMINAL)
      ],
      v -> LinearRail(LinearRailSystem.catalog().get(v.token("profile")), v.number("length"), v.token("geometry")),
      false, {bomExcludedInputs: ["geometry"]}).numbered(v -> {
        final profile = v.token("profile");
        final rail = LinearRailSystem.catalog().get(profile).rail;
        return rail + "-" + Dimension.format(v.number("length")) + "-" + profile;
      }).procured(_ -> Buy(null, null, null)));
  }

  override public function componentType():Null<ComponentType> return codeOnly ? null : recipeType();

  override public function values():ComponentValues {
    return ComponentValues().setToken("profile", this.spec.designation).setNumber("length",
      this.length).setToken("geometry",
      drawing).setToken("material",
      materialSpec());
  }

}
