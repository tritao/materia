package materia.machine.structural;

import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.Vector;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentNumberKey;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.project.JsonText;
import materia.project.Patterns;
import std.thread.Once;

typedef MountNutStation = {
  var connector:String;
  var x:Float;
  var y:Float;
}

/** Removable anti-rotation cage. Nuts/washer bearing bypass the cage and bear
 * directly on the host underside. A separate drilled cover prevents loss when
 * the bolts are withdrawn. Neither cage nor cover substitutes for a nut.
 * Frame: XY stock centred on origin, bottom z=0, washer mouths at z=10.
 */
class LinearMountNutCassette extends MachineComponent {
  static final recipe = Once<ComponentType>();
  public final length:Float;
  public final width:Float;
  public final height:Float;
  public final nut:materia.machine.standard.HexNut;
  public final washer:materia.machine.standard.FlatWasher;
  final stations:Array<MountNutStation>;
  public final sourceFingerprint:String;
  public final compact:Bool;
  static function inputs():Array<ComponentParameter> return [
    P.length("length", 440),
    P.length("width", 24),
    P.choice("size", ["M6"], "M6"),
    P.choice("layout", ["end-service", "compact-centre-service"], "end-service"),
    P.text("stations", "[]"),
    P.requiredText("sourceFingerprint")
  ];
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.structural.linear-mount-nut-cassette",
      inputs(),
      v -> LinearMountNutCassette(v),
      false, {
        materialEditable: false,
        metadataInputs: ComponentValues().setToken("sourceFingerprint",
          std.crypto.Sha256
          .digest(std.bytes.Bytes.ofString("metadata-only; derive production source from MountedElement"))
          .toHex()).setToken("stations",
          '[{"connector":"metadata-example","x":0,"y":0}]')
      })
      .numbered(v -> 'NUT-CASSETTE-${v.token("size")}-${v.token("layout").toUpperCase()}').purchaseKeyed(v -> {
        final rows = JsonText.parse(v.token("stations"), "nut cassette stations").asList();
        if (rows == null) throw "Nut cassette needs actual element connectors";
        final coordinates = [for (entry in rows) {
          final row = entry.asObject();
          final rx = row?.number("x");
          final ry = row?.number("y");
          if (rx == null || ry == null) throw "Missing nut cassette coordinates";
          ComponentNumberKey.encode(rx) + "," + ComponentNumberKey.encode(ry);
        }];
        return [
          ComponentNumberKey.encode(v.number("length")),
          ComponentNumberKey.encode(v.number("width")),
          v.token("size"),
          v.token("layout"),
          coordinates.join(";")
        ].join("|");
      }).procured(_ -> Make("machining")));
  }
  public function new(?overrides:ComponentValues) {
    final v = P.resolve(inputs(), overrides, false);
    length = v.number("length");
    width = v.number("width");
    height = 10;
    compact = v.token("layout") == "compact-centre-service";
    nut = materia.machine.standard.HexNut.metric(v.token("size"));
    washer = materia.machine.standard.FlatWasher.metric(v.token("size"));
    sourceFingerprint = v.token("sourceFingerprint");
    if (!Patterns.compile("^[0-9a-f]{64}$").isMatch(sourceFingerprint))
      throw "Nut cassette needs its mounted-element source identity";
    if (!Math.isFinite(length) || !Math.isFinite(width)
      || length <= 0 || width < washer.outerDiameter + 4) {
      throw "Nut cassette stock does not enclose its hardware";
    }
    stations = [];
    final raw = JsonText.parse(v.token("stations"), "nut cassette stations").asList();
    final seen:Map<String, Bool> = [];
    if (raw == null || raw.length == 0) throw "Nut cassette needs actual element connectors";
    for (entry in raw) {
      final row = entry.asObject();
      final id = row?.string("connector");
      if (id == null || id.trim() == "" || seen.exists(id)) throw "Invalid nut cassette connector identity";
      seen.set(id, true);
      final x = row?.number("x");
      final y = row?.number("y");
      if (x == null || y == null) throw "Missing nut cassette coordinates";
      final r = washer.outerDiameter / 2 + 0.25;
      if (!Math.isFinite(x) || !Math.isFinite(y) || Math.abs(x) + r + 2 > width / 2 || Math.abs(y) + r + (compact
        ? 2 : 14) > length / 2) {
        throw "Nut cassette pocket breaks its stock/end fastener allowance: " + id;
      }
      for (previous in stations) {
        if (Math.sqrt(Math.pow(x - previous.x,
          2) + Math.pow(y - previous.y, 2)) < 2 * r + 2) {
          throw "Nut cassette pockets overlap";
        }
      }
      stations.push({connector: id, x: x, y: y});
    }
    if (compact && (stations.length != 2
      || Math.abs(stations[0].x) + Math.abs(stations[1].x) > 1e-9 || Math.abs(stations[0].y + stations[1].y) > 1e-9
      || Math.abs(stations[0].y) < 18)) {
      throw "Compact cassette requires the opposed two-bolt cleat pattern";
    }
    v.setToken("stations", materia.project.CanonicalJson.write(stations));
    super("LINEAR-MOUNT-NUT-CASSETTE", "Removable M6 mount nut cassette", "steel C45", false, v);
    addFacet(EngineeringMetadata(ComponentValues().setToken("errorsBasis", "Assumed").setToken("source",
      "").setToken("ratingsBasis", "Stated")));
    lockManufacturingMaterial("steel C45");
    final stock = {x: -width / 2, y: -length / 2, z: 0.0, width: width, depth: length, height: height};
    for (hole in serviceThreads()) materia.casting.InsertStages.validateServiceHole(hole, stock);
    addFacet(InsertHoles.facet(serviceThreads(), width, length, height));
    addConnector("mount", Mount, F.axial(0, 0, 0));
  }
  public static function fromElement(element:MountedElement,
      placement:materia.assembly.AssemblyRecord.AssemblyFrame,
      length:Float,
      width:Float = 24,
      compact:Bool = false):LinearMountNutCassette {
    materia.machine.design.DesignGeometry.validateFrame(placement);
    final rows:Array<MountNutStation> = [];
    for (c in element.connectors) {
      final pose = F.compose(placement, c.frame);
      final normal = F.transformVector(pose, 0, 1, 0);
      if (Math.abs(normal.x) + Math.abs(normal.y) > 1e-6
        || normal.z < 1 - 1e-6) {
        throw "Cassette requires mounted-element bolt axes normal to its top plane";
      }
      rows.push({connector: c.name, x: pose.x, y: pose.y});
    }
    return LinearMountNutCassette(ComponentValues().setNumber("length",
      length).setNumber("width", width).setToken("layout",
      compact ? "compact-centre-service" : "end-service").setToken("size",
      element.thread.designation).setToken("stations",
      materia.project.CanonicalJson.write(rows)).setToken("sourceFingerprint",
      element.fingerprint("nut-cassette")));
  }
  public function pocketStations():Array<MountNutStation> return stations.map(s -> ({
    connector: s.connector,
    x: s.x,
    y: s.y
  }));
  public function coverThreads():Array<materia.casting.InsertHole> {
    final choice = InsertHoles.metricThread(materia.machine.standard.FastenerThreads.coarse(3).mating());
    return [for (end in [-1, 1]) {
      final hole = InsertHoles.records(InsertHoles.tappedBlind(choice, height, C45Bright))[0];
      ({
        id: end < 0 ? "cover-front" : "cover-back",
        frame: compact ? F.translation(0, end * 4, 0) : F.translation(end < 0 ? 6.5 : -6.5,
          end * (length / 2 - 8),
          0),
        diameter: hole.diameter,
        depth: hole.depth,
        extent: hole.extent,
        thread: hole.thread,
        tapDrill: hole.tapDrill,
        threadDepth: hole.threadDepth,
        clearanceDiameter: hole.clearanceDiameter,
        counterbore: hole.counterbore,
        relief: hole.relief,
        limits: hole.limits
      }:materia.casting.InsertHole);
    }];
  }
  public function serviceThreads():Array<materia.casting.InsertHole> {
    final holes = coverThreads();
    if (compact) return holes; // Centre cover threads also take the retrieval tool.
    final choice = InsertHoles.metricThread(materia.machine.standard.FastenerThreads.coarse(3).mating());
    for (end in [-1, 1]) {
      final hole = InsertHoles.records(InsertHoles.tappedBlind(choice, 7.75, C45Bright))[0];
      holes.push({
        id: end < 0 ? "pull-front" : "pull-back",
        frame: F.fromRotationMatrix(0,
          end * length / 2,
          height / 2,
          end < 0 ? [1, 0, 0, 0, 0, 1, 0, -1, 0] : [1, 0, 0, 0, 0, -1, 0, 1, 0]),
        diameter: hole.diameter,
        depth: hole.depth,
        extent: hole.extent,
        thread: hole.thread,
        tapDrill: hole.tapDrill,
        threadDepth: hole.threadDepth,
        clearanceDiameter: hole.clearanceDiameter,
        counterbore: hole.counterbore,
        relief: hole.relief,
        limits: hole.limits
      });
    }
    return holes;
  }
  public function cover():LinearMountSteel {
    final holes:Array<materia.casting.InsertHole> = [];
    for (s in stations) {
      final hole = InsertHoles.records(InsertHoles.through(nut.spec.diameter + 1, 2))[0];
      var limits = hole.limits;
      if (compact) {
        // Loss-prevention sheet only; nuts and washers bear directly on the RHS.
        // A 100 N handling load is below 2 * 2 mm ligaments * 2 mm sheet *
        // 235/1.5 MPa. This is not a relaxation of any structural bolt/thread rule.
        final overrides = limits.overrides.concat([{name: "minWall", value: 2.0}]);
        limits = {
          policyId: limits.policyId,
          threaded: limits.threaded,
          minBack: limits.minBack,
          minWall: 2,
          minClearance: limits.minClearance,
          overrides: overrides
        };
      }
      holes.push({
        id: s.connector,
        frame: F.withTranslation(hole.frame, s.x, s.y, hole.frame.z),
        diameter: hole.diameter,
        depth: hole.depth,
        extent: hole.extent,
        thread: hole.thread,
        tapDrill: hole.tapDrill,
        threadDepth: hole.threadDepth,
        clearanceDiameter: hole.clearanceDiameter,
        counterbore: hole.counterbore,
        relief: hole.relief,
        limits: limits
      });
    }
    for (h in coverThreads()) {
      final hole = InsertHoles.records(InsertHoles.through(3.4, 2))[0];
      holes.push({
        id: h.id,
        frame: F.withTranslation(hole.frame, h.frame.x, h.frame.y, hole.frame.z),
        diameter: hole.diameter,
        depth: hole.depth,
        extent: hole.extent,
        thread: hole.thread,
        tapDrill: hole.tapDrill,
        threadDepth: hole.threadDepth,
        clearanceDiameter: hole.clearanceDiameter,
        counterbore: hole.counterbore,
        relief: hole.relief,
        limits: hole.limits
      });
    }
    return LinearMountSteel(ComponentValues().setNumber("width", width).setNumber("length",
      length).setNumber("thickness",
      2).setToken("role",
      "carrier").setToken("holes",
      InsertHoles.fromNeutral(holes)));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final cage = b.label(b.boxBetween(-width / 2, width / 2, -length / 2, length / 2, 0, height), "Cage");
    final drilled = InsertHoles.recordDrilled(b, cage, serviceThreads(), width, length, height);
    if (stations.length == 0) return drilled;
    final tools:Array<materia.cad.parametric.Feature> = [];
    final labels:Array<String> = [];
    for (k => s in stations) {
      final plane = materia.cad.modeling.Plane(Vector(s.x, s.y, -0.1), Vector.X(), Vector.Z());
      tools.push(b.extrude(b.polygon(materia.cad.modeling.Polygon.regular(6, nut.acrossFlats + 0.5), plane),
        height - washer.thickness + 0.1));
      labels.push('Nut pocket ${k + 1}');
      tools.push(b.cylinderZ((washer.outerDiameter + 0.5) / 2, height - washer.thickness, height + 0.1, s.x, s.y));
      labels.push('Washer seat ${k + 1}');
    }
    return b.label(b.cutAll(drilled, tools, labels), "Nut stations");
  }

}
