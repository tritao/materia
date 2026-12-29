import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyMateKind;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.Geometry;
import materia.cad.Shape;
import materia.cad.parametric.AssemblyDocuments;
import materia.cad.parametric.Definition;
import materia.cad.parametric.DefinitionEvaluator;
import materia.cad.parametric.DefinitionEvaluatorRegistry;
import materia.cad.parametric.DefinitionInput;
import materia.cad.parametric.DefinitionOutput;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.GeometricConnectors;
import materia.cad.parametric.GeometricConnectors.GeometricCandidates;
import materia.cad.parametric.GeometricConnectors.GeometricConnectorError;
import materia.cad.parametric.GeometricConnectors.GeometricFeatureKind;
import materia.cad.parametric.ParameterKind;
import materia.kinematics.AssemblyConstraintSolver;
import materia.kinematics.AssemblyConstraintSolver.ConstraintBody;
import materia.kinematics.AssemblyConstraintSolver.ConstraintMate;
import materia.kinematics.AssemblyConstraintSolver.ConstraintMateKind;
import materia.spatial.Transform3;

/** A 40 mm deep, 10 mm thick plate of the given width with a radius-5 bore through it, 20 mm from its near edge. */
private class PlateEvaluator implements DefinitionEvaluator {
  public function new() {}

  public function evaluate(definition:Definition, instance:materia.cad.parametric.InstanceElement,
      output:String):Shape return GeometricConnectorSmoke.plate(instance.resolved("width"));
}

/** A radius-5 pin, 30 mm long, standing on the origin along z. */
private class PinEvaluator implements DefinitionEvaluator {
  public function new() {}

  public function evaluate(definition:Definition,
      instance:materia.cad.parametric.InstanceElement, output:String):Shape return Shape.cylinder(5,
    30);
}

/**
  Mates on faces instead of connectors (plan C4.4): a pin seated on a
  plate's top face and in its bore, through geometric connectors that a
  document keeps as topology fingerprints and frames again from the current
  geometry, so the pin follows the bore when the plate is edited.
 */
class GeometricConnectorSmoke {
  public static function run():Void {
    checkEdgeAnchors();
    checkFrames();
    checkCompatibility();
    DefinitionEvaluatorRegistry.register("cadkit.test.mate-plate", PlateEvaluator());
    DefinitionEvaluatorRegistry.register("cadkit.test.mate-pin", PinEvaluator());
    final document = Document();
    final plateDefinition = document.createDefinition("Plate",
      "cadkit.test.mate-plate",
      [DefinitionInput("width", ParameterKind.Length, "mm", 60)],
      [DefinitionOutput("body", DefinitionOutput.Geometry)]);
    final pinDefinition = document.createDefinition("Pin",
      "cadkit.test.mate-pin",
      [],
      [DefinitionOutput("body", DefinitionOutput.Geometry)]);

    // In memory: connectors captured on the shapes are ordinary connectors with a reference; the mates place the pin.
    final plateShape = plate(60);
    final pinShape = Shape.cylinder(5, 30);
    final authored = pinOnPlate(plateShape, pinShape);
    final base = GeometricConnectors.reference(authored.definitions[1].connectors[0]);
    check(base != null && base.flip && base.feature == GeometricFeatureKind.Plane,
      "a connector's reference keeps its feature and flip");
    expectSeated(authored, 30, "in memory");

    // In a document: the records keep the references and last frames; `reframe` frames them from the evaluated geometry.
    final root = AssemblyDocuments.fromDefinition(document,
      authored,
      (path, occurrence, component) -> occurrence.definition == "plate" ? plateDefinition : pinDefinition);
    expectSeated(AssemblyDocuments.toDefinition(root), 30, "from the document's last frames");
    expectSeated(AssemblyDocuments.reframe(root), 30, "framed from the document");
    final reloaded = DocumentCodec.decode(DocumentCodec.encode(document), false, false);
    expectSeated(AssemblyDocuments.reframe(reloaded.element(root.id)), 30, "after a save and reload");
    reloaded.close();

    // Widening the plate moves its bore: the records' frames are the old ones until reframed; then the pin follows.
    plateDefinition.setDefault("width", 90);
    expectSeated(AssemblyDocuments.toDefinition(root), 30, "before reframing");
    expectSeated(AssemblyDocuments.reframe(root), 45, "after the plate is widened");

    // Two plates of different widths cannot share one bore connector.
    var twoPlates = AssemblyDocuments.reframe(root);
    twoPlates.occurrences.push({id: "spare", definition: "plate", initialPose: AssemblyFrames.translation(0, 200, 0)});
    twoPlates = {
      schemaVersion: twoPlates.schemaVersion,
      id: "two-plates",
      lengthUnit: twoPlates.lengthUnit,
      definitions: twoPlates.definitions,
      occurrences: twoPlates.occurrences,
      joints: twoPlates.joints,
      couplings: twoPlates.couplings,
      assemblies: twoPlates.assemblies,
      exposedConnectors: twoPlates.exposedConnectors,
      mates: twoPlates.mates,
      actuators: twoPlates.actuators,
      encoders: twoPlates.encoders,
      elasticNetworks: twoPlates.elasticNetworks,
      sensors: twoPlates.sensors,
      switches: twoPlates.switches
    };
    final spareRoot = AssemblyDocuments.fromDefinition(document,
      twoPlates,
      (path, occurrence, component) -> occurrence.definition == "plate" ? plateDefinition : pinDefinition);
    for (element in document.allElements()) {
      final id = element.property("cadkit.assembly.id");
      if (id != null
        && '${id.value}' == "spare") {
        cast(element, materia.cad.parametric.InstanceElement).setOverride("width",
          70);
      }
    }
    check(diagnosticCode(() -> AssemblyDocuments.reframe(spareRoot)) == "assembly.instance-dependent",
      "occurrences that place a connector differently are reported");
    expectSeated(AssemblyDocuments.reframe(root), 45, "the first assembly is unaffected");

    // A connector on geometry the part does not have is reported, not guessed.
    final ball = Shape.sphere(8);
    final withBall = pinOnPlate(plateShape, pinShape);
    withBall.definitions[1].connectors
      .push(GeometricConnectors.connector(GeometricConnectors.capture("ball", ball, CadKit.ShapeKind.Face, 0),
      ball));
    var code = "";
    try GeometricConnectors.reframe(withBall,
      (scope, component) -> [GeometricCandidates.ofShape(component == "plate" ? plateShape : pinShape)])
    catch (error:GeometricConnectorError) code = error.code;
    check(code == "unresolved", 'a connector whose face is gone is reported: "$code"');

    // An editor holding only meshes and face descriptors captures and reframes the same connectors.
    final described = GeometricConnectors.captureDescribed("bore",
      GeometricConnectors.describeFaces(plateShape),
      face(plateShape, CadKit.SurfaceKind.Cylinder, 0));
    near(described.frame.x, 30, "a bore captured from descriptors is framed like one captured from the shape");
    final widePlate = plate(90);
    final fromMeshes = GeometricConnectors.reframe(authored,
      (scope, component) -> [GeometricCandidates.ofDescriptors(GeometricConnectors.describeFaces(component
      == "plate" ? widePlate : pinShape))]);
    expectSeated(fromMeshes, 45, "reframed from descriptors");
    widePlate.close();

    // A mate that asks a face for what it does not define is refused when authored.
    final pointOnPlaneBase = pinOnPlate(plateShape, pinShape);
    final pointOnPlane:AssemblyDefinition = {
      schemaVersion: pointOnPlaneBase.schemaVersion,
      id: pointOnPlaneBase.id,
      lengthUnit: pointOnPlaneBase.lengthUnit,
      definitions: pointOnPlaneBase.definitions,
      occurrences: pointOnPlaneBase.occurrences,
      joints: pointOnPlaneBase.joints,
      couplings: pointOnPlaneBase.couplings,
      assemblies: pointOnPlaneBase.assemblies,
      exposedConnectors: pointOnPlaneBase.exposedConnectors,
      mates: [{
        id: "touch",
        kind: AssemblyMateKind.Coincident,
        first: "plate",
        firstConnector: "top",
        second: "pin",
        secondConnector: "base",
        axis: AssemblyVector(0, 0, 1)
      }],
      actuators: pointOnPlaneBase.actuators,
      encoders: pointOnPlaneBase.encoders,
      elasticNetworks: pointOnPlaneBase.elasticNetworks,
      sensors: pointOnPlaneBase.sensors,
      switches: pointOnPlaneBase.switches
    };
    check(diagnosticCode(() -> AssemblyDocuments.fromDefinition(Document(),
      pointOnPlane)) == "assembly.incompatible-mate",
      "a coincident mate on a planar face is refused");

    ball.close();
    plateShape.close();
    pinShape.close();
    document.close();
  }

  static function diagnosticCode(action:() -> Void):String {
    try action() catch (error:materia.cad.parametric.AssemblyDocuments.AssemblyDocumentDiagnostic) return error.code;
    return "";
  }

  /** What each feature defines decides the mates it takes. */
  static function checkCompatibility():Void {
    check(GeometricConnectors.compatible(GeometricFeatureKind.Plane,
      AssemblyMateKind.Planar) && !GeometricConnectors.compatible(GeometricFeatureKind.Plane,
      AssemblyMateKind.Coaxial) && !GeometricConnectors.compatible(GeometricFeatureKind.Plane,
      AssemblyMateKind.Distance),
      "a plane takes planar mates, not point or axis ones");
    check(GeometricConnectors.compatible(GeometricFeatureKind.Axis,
      AssemblyMateKind.Coaxial) && !GeometricConnectors.compatible(GeometricFeatureKind.Axis,
      AssemblyMateKind.Planar),
      "an axis takes coaxial mates");
    check(GeometricConnectors.compatible(GeometricFeatureKind.Sphere,
      AssemblyMateKind.Coincident) && !GeometricConnectors.compatible(GeometricFeatureKind.Sphere,
      AssemblyMateKind.Parallel),
      "a sphere has a center, no direction");
    check(GeometricConnectors.compatible(GeometricFeatureKind.Circle,
      AssemblyMateKind.Lock) && !GeometricConnectors.compatible(GeometricFeatureKind.Line,
      AssemblyMateKind.Lock),
      "only a circle has a whole frame");
  }

  static function frameToTransform(frame:AssemblyFrame):Transform3 {
    return Transform3(frame.x, frame.y, frame.z, frame.qx, frame.qy, frame.qz, frame.qw);
  }

  static function transformToFrame(t:Transform3):AssemblyFrame {
    return AssemblyFrame(t.x, t.y, t.z, t.qx, t.qy, t.qz, t.qw);
  }

  /** The pin's base is on the plate's top (z = 10) and its axis in the bore at (x, 20); it may still turn. */
  static function expectSeated(definition:AssemblyDefinition, x:Float, label:String):Void {
    final comps = [for (c in definition.definitions) c.id => c];
    final bodies:Array<ConstraintBody> = [];
    for (occ in definition.occurrences) {
      final comp = comps.get(occ.definition);
      final ports = Map<String, Transform3>();
      if (comp != null) {
        for (conn in comp.connectors) ports.set(conn.name, frameToTransform(conn.frame));
      }
      bodies.push({
        id: occ.id,
        initialPose: frameToTransform(occ.initialPose),
        grounded: occ.grounded == true,
        ports: ports
      });
    }
    final mates:Array<ConstraintMate> = [];
    for (m in definition.mates ?? []) {
      final kind = switch m.kind {
        case AssemblyMateKind.Planar: ConstraintMateKind.Planar;
        case AssemblyMateKind.Coaxial: ConstraintMateKind.Coaxial;
        case AssemblyMateKind.Coincident: ConstraintMateKind.Coincident;
        case AssemblyMateKind.Parallel: ConstraintMateKind.Parallel;
        case AssemblyMateKind.Perpendicular: ConstraintMateKind.Perpendicular;
        case AssemblyMateKind.Distance: ConstraintMateKind.Distance;
        case AssemblyMateKind.Angle: ConstraintMateKind.Angle;
        case AssemblyMateKind.Lock: ConstraintMateKind.Fixed;
      };
      mates.push({
        id: m.id,
        fromBody: m.first,
        fromPort: m.firstConnector,
        toBody: m.second,
        toPort: m.secondConnector,
        kind: kind,
        distance: m.value
      });
    }
    final result = AssemblyConstraintSolver.solve(bodies, mates, {lengthUnit: definition.lengthUnit ?? "mm"});
    check(result.converged && result.freeDofs == 1,
      '$label: the pin is seated with one turn free (${result.status}, ${result.freeDofs})');
    final pinPose = transformToFrame(result.poses.get("pin") ?? Transform3.identity());
    final pinDef = comps.get("pin");
    final baseLocal = pinDef?.connectors?.find(c -> c.name == "base")?.frame ?? AssemblyFrames.identity();
    final sideLocal = pinDef?.connectors?.find(c -> c.name == "side")?.frame ?? AssemblyFrames.identity();
    final base = AssemblyFrames.compose(pinPose, baseLocal);
    final side = AssemblyFrames.compose(pinPose, sideLocal);
    near(base.z, 10, '$label: the pin stands on the plate');
    near(side.x, x, '$label: the pin is in the bore (x)');
    near(side.y, 20, '$label: the pin is in the bore (y)');
    final up = AssemblyFrames.transformVector(side, 0, 0, 1);
    near(Math.abs(up.z), 1, '$label: the pin stands upright');
  }

  /**
    Edge fingerprints save their midpoint anchor and resolve to the same edge.
   */
  static function checkEdgeAnchors():Void {
    final box = Shape.box(30, 20, 10);
    for (index in [0, 5, 11]) {
      final edge = box.subshape(CadKit.ShapeKind.Edge, index);
      final fingerprint = materia.cad.parametric.TopologyFingerprint.capture(edge);
      final middle = edge.positionAt(0.5);
      final start = edge.subshape(CadKit.ShapeKind.Vertex, 0);
      start.close();
      edge.close();
      check(fingerprint.midpoint && Math.abs(fingerprint.x - middle.get_x()) < 1e-9,
        'edge $index is anchored at its midpoint');
      final saved = DocumentCodec.decodeFingerprint(DocumentCodec.parseJsonValue(std.json.Json
        .print(DocumentCodec.encodeFingerprint(fingerprint))),
        CadKit.ShapeKind.Edge);
      check(saved.midpoint, 'edge $index keeps its anchor through a save');
      for (candidate in [saved]) {
        final resolution = materia.cad.parametric.TopologyResolver.resolve(box, candidate, CadKit.ShapeKind.Edge);
        check(resolution.index == index,
          'edge $index resolves (${candidate.midpoint ? "midpoint" : "first vertex"}): ${resolution.index}');
      }
    }
    box.close();
  }

  /** Each kind of face and edge offers the frame `GeometricConnectors.frameOf` promises. */
  static function checkFrames():Void {
    final pin = Shape.cylinder(5, 30);
    final side = pin.subshape(CadKit.ShapeKind.Face, face(pin, CadKit.SurfaceKind.Cylinder, 0));
    final sideFrame = GeometricConnectors.frameOf(side);
    expectFrame(sideFrame, 0, 0, 15, "a cylindrical face is framed on its axis, level with its middle");
    final x = AssemblyFrames.transformVector(sideFrame, 1, 0, 0);
    final reference = side.faceAxis().get_reference();
    near(x.x * reference.get_x() + x.y * reference.get_y() + x.z * reference.get_z(),
      1,
      "its x is the surface's own reference direction");
    side.close();
    final top = pin.subshape(CadKit.ShapeKind.Face, face(pin, CadKit.SurfaceKind.Plane, 1));
    final topFrame = GeometricConnectors.frameOf(top);
    expectFrame(topFrame, 0, 0, 30, "a planar face is framed at its centroid");
    near(AssemblyFrames.transformVector(topFrame, 0, 0, 1).z, 1, "along its outward normal");
    near(AssemblyFrames.transformVector(GeometricConnectors.frameOf(top, true), 0, 0, 1).z,
      -1,
      "or against it when flipped");
    top.close();
    var circles = 0;
    for (index in 0...pin.subshapeCount(CadKit.ShapeKind.Edge)) {
      final edge = pin.subshape(CadKit.ShapeKind.Edge, index);
      if (edge.curveKind() == CadKit.CurveKind.Circle) {
        final frame = GeometricConnectors.frameOf(edge);
        check(Math.abs(frame.z) < 1e-9 || Math.abs(frame.z - 30) < 1e-9,
          'a circular edge is framed at its center: ${frame.z}');
        expectFrame(frame, 0, 0, frame.z, "a circular edge is framed on the axis");
        circles++;
      } else {
        final frame = GeometricConnectors.frameOf(edge);
        near(frame.z, 15, "a straight edge is framed at its middle");
        near(Math.abs(AssemblyFrames.transformVector(frame, 0, 0, 1).z), 1, "along its direction");
      }
      edge.close();
    }
    check(circles == 2, 'the pin has two circular edges: $circles');
    pin.close();

    // After an edit moves the bore, it is found again as the one face of its kind, axis and radius, or refused if not one.
    final narrow = plate(60);
    final wide = plate(90);
    final bore = GeometricConnectors.capture("bore",
      narrow,
      CadKit.ShapeKind.Face,
      face(narrow, CadKit.SurfaceKind.Cylinder, 0));
    near(GeometricConnectors.frame(wide, bore).x, 45, "a moved bore is found by its axis and radius");
    final tool = Shape.cylinder(5, 12);
    final placed = tool.translate(Geometry.vec3(10, 20, -1));
    final twoBores = wide.cut(placed);
    var state = "";
    try GeometricConnectors.frame(twoBores,
      bore) catch (error:GeometricConnectorError) state = error.code;
    check(state == "ambiguous", 'two bores like it make it ambiguous: "$state"');
    for (shape in [narrow, wide, tool, placed, twoBores]) shape.close();
  }

  public static function plate(width:Float):Shape {
    final block = Shape.box(width, 40, 10);
    final tool = Shape.cylinder(5, 12);
    final placed = tool.translate(Geometry.vec3(width / 2, 20, -1));
    final result = block.cut(placed);
    block.close();
    tool.close();
    placed.close();
    return result;
  }

  /** The index of the face of `surface` kind, for planes the one whose normal's z has `normalZ`'s sign. */
  static function face(shape:Shape, surface:CadKit.SurfaceKind, normalZ:Int):Int {
    for (index in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final candidate = shape.subshape(CadKit.ShapeKind.Face, index);
      final matches = candidate.surfaceKind() == surface
        && (normalZ == 0 || candidate.faceNormal().get_z() * normalZ > 0.5);
      candidate.close();
      if (matches) return index;
    }
    throw 'No $surface face';
  }

  static function expectFrame(frame:AssemblyFrame, x:Float, y:Float, z:Float, label:String):Void {
    near(frame.x, x, label + " (x)");
    near(frame.y, y, label + " (y)");
    near(frame.z, z, label + " (z)");
  }

  /** The plate (grounded) and a pin placed far off, with the plate's top and bore and the pin's base and side as connectors. */
  static function pinOnPlate(plateShape:Shape, pinShape:Shape):AssemblyDefinition {
    final top = GeometricConnectors.capture("top",
      plateShape,
      CadKit.ShapeKind.Face,
      face(plateShape, CadKit.SurfaceKind.Plane, 1));
    final bore = GeometricConnectors.capture("bore",
      plateShape,
      CadKit.ShapeKind.Face,
      face(plateShape, CadKit.SurfaceKind.Cylinder, 0));
    final base = GeometricConnectors.capture("base",
      pinShape,
      CadKit.ShapeKind.Face,
      face(pinShape, CadKit.SurfaceKind.Plane, -1),
      true);
    final side = GeometricConnectors.capture("side",
      pinShape,
      CadKit.ShapeKind.Face,
      face(pinShape, CadKit.SurfaceKind.Cylinder, 0));
    return {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "pin-on-plate",
      lengthUnit: "mm",
      definitions: [
        {
          id: "plate",
          connectors: [GeometricConnectors.connector(top, plateShape), GeometricConnectors.connector(bore, plateShape)]
        },
        {
          id: "pin",
          connectors: [GeometricConnectors.connector(base, pinShape), GeometricConnectors.connector(side, pinShape)]
        }
      ],
      occurrences: [
        {id: "plate", definition: "plate", initialPose: AssemblyFrames.identity(), grounded: true},
        {id: "pin", definition: "pin", initialPose: AssemblyFrame(120, -40, 75, 0.2, 0, 0, Math.sqrt(0.96))}
      ],
      joints: [],
      mates: [
        {
          id: "seat",
          kind: AssemblyMateKind.Planar,
          first: "plate",
          firstConnector: "top",
          second: "pin",
          secondConnector: "base",
          axis: AssemblyVector(0, 0, 1)
        },
        {
          id: "shaft",
          kind: AssemblyMateKind.Coaxial,
          first: "plate",
          firstConnector: "bore",
          second: "pin",
          secondConnector: "side",
          axis: AssemblyVector(0, 0, 1)
        }
      ]
    };
  }

  /** Within the mate solver's default position tolerance, 1 µm. */
  static function near(actual:Float, expected:Float, label:String):Void {
    if (!(Math.abs(actual - expected) <= 1e-3)) throw '$label: expected $expected, got $actual';
  }

  static function check(value:Bool, label:String):Void {
    if (!value) throw label;
  }
}
