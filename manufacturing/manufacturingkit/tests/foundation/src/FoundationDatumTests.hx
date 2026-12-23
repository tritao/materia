import manufacturingkit.testing.TestInsertHoles;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.CastingFeature;
import materia.casting.FoundationDatumScheme;
import materia.casting.FoundationDatumScheme.FoundationDatum;
import materia.casting.FoundationDatumScheme.FoundationDatumInsert;
import materia.casting.FoundationDatumScheme.FoundationDatumSources;
import materia.casting.FoundationDatumScheme.FoundationDatums;
import materia.casting.InterfaceRequirement;

class FoundationDatumTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function rejects(fn:Void->Void, expected:String):Void {
    var message = "";
    try fn() catch (error:Exception) message = '$error';
    check(message.indexOf(expected) >= 0, 'Expected "$expected", got "$message"');
  }
  static function withFrame(frame:AssemblyFrame, ?x:Float, ?z:Float, ?qw:Float):AssemblyFrame return new AssemblyFrame(x
    == null ? frame.x : x, frame.y, z == null ? frame.z : z, frame.qx, frame.qy, frame.qz, qw == null ? frame.qw : qw);
  static function withDatum(d:FoundationDatum, ?id:String, ?reference:DatumReference,
      ?frame:AssemblyFrame):FoundationDatum return {
        id: id == null ? d.id : id,
        reference: reference == null ? d.reference : reference,
        frame: frame == null ? d.frame : frame
      };
  static function withScheme(s:FoundationDatumScheme, ?primary:FoundationDatum, ?secondary:FoundationDatum,
      ?tertiary:FoundationDatum):FoundationDatumScheme return {
        id: s.id,
        foundationId: s.foundationId,
        primary: primary == null ? s.primary : primary,
        secondary: secondary == null ? s.secondary : secondary,
        tertiary: tertiary == null ? s.tertiary : tertiary
      };
  static function withRequirement(r:InterfaceRequirement, ?geometry:PrecisionGeometry, ?route:InterfaceRoute,
      ?permittedFinishes:Array<InterfaceFinish>, ?datumReference:String):InterfaceRequirement return {
        id: r.id,
        geometry: geometry == null ? r.geometry : geometry,
        route: route == null ? r.route : route,
        allowanceMm: r.allowanceMm,
        finishingProcessErrorMm: r.finishingProcessErrorMm,
        permittedFinishes: permittedFinishes == null ? r.permittedFinishes : permittedFinishes,
        positionToleranceMm: r.positionToleranceMm,
        datumReference: datumReference == null ? r.datumReference : datumReference,
        relationshipIds: r.relationshipIds
      };
  static function withInsertPose(insert:FoundationDatumInsert, pose:AssemblyFrame):FoundationDatumInsert return {
    id: insert.id,
    pose: pose,
    holes: insert.holes,
    interfaces: insert.interfaces
  };
  static function withFeatureSolid(feature:CastingFeature, solid:CastingGeometrySolid):CastingFeature return {
    id: feature.id,
    kind: feature.kind,
    geometry: {solid: solid, pose: feature.geometry.pose},
    openings: feature.openings,
    draft: feature.draft,
    cornerRadius: feature.cornerRadius,
    owner: feature.owner,
    adjustable: feature.adjustable
  };
  static function scheme():FoundationDatumScheme return {
    id: "base-datums",
    foundationId: "base",
    primary: {id: "z-primary", reference: BodyFace("body.z-min"), frame: F.identity()},
    secondary: {id: "x-secondary", reference: FeatureFace("register", "side-0"), frame: F.identity()},
    tertiary: {id: "a-tertiary", reference: DatumReference.InsertInterface("seat", "edge"), frame: F.identity()}
  };
  public static function run():Void {
    var s = scheme(), saved = materia.project.CanonicalJson.write(FoundationDatums.record(s));
    check(materia.project.CanonicalJson
      .write(FoundationDatums.record(FoundationDatums.snapshot(materia.casting.CastingRecordCodec
      .parseJsonValue(saved))))
      == saved,
      "datum scheme round trip");
    check(FoundationDatums.ordered(s)[0].id == "z-primary" && FoundationDatums.ordered(s)[2].id == "a-tertiary",
      "datum precedence remains semantic rather than alphabetical");
    var rawCopy = FoundationDatums.copy(s);
    var copy = withScheme(rawCopy, withDatum(rawCopy.primary, null, null, withFrame(rawCopy.primary.frame, 20)));
    check(s.primary.frame.x == 0 && copy.primary.frame.x == 20, "datum frame is a defensive copy");
    var sources:FoundationDatumSources = {
      bodyFaces: ["body.z-min"],
      featureFaces: ["register" => ["side-0"]],
      insertInterfaces: ["seat" => ["edge"]],
      insertHoles: ["seat" => ["pin"]],
      unsupportedFeatures: []
    };
    var requirement:InterfaceRequirement = {
      id: "seat-edge",
      geometry: Line(F.identity()),
      route: AdjustedAtAssembly,
      allowanceMm: 0,
      finishingProcessErrorMm: materia.casting.CastingInput.Unresolved("Finishing process error allocation"),
      permittedFinishes: [PushScrews],
      positionToleranceMm: 0.01,
      datumReference: "x-secondary",
      relationshipIds: []
    };
    FoundationDatums.validateReferences(s, sources, [requirement]);
    check(true, "all source and interface datum references resolve");
    s = withScheme(s, null, null, withDatum(s.tertiary, null, DatumReference.InsertHole("seat", "pin")));
    FoundationDatums.validateReferences(s, sources, [requirement]);
    check(FoundationDatums.snapshot(FoundationDatums.record(s)).foundationId == "base",
      "source bore datum remains explicitly typed");
    s = withScheme(s, null, null, withDatum(s.tertiary, null, DatumReference.InsertHole("seat", "invented")));
    rejects(() -> FoundationDatums.validateReferences(s, sources, [requirement]),
      "Unknown foundation datum reference: a-tertiary");
    s = scheme();
    requirement = withRequirement(requirement, null, null, null, "missing");
    rejects(() -> FoundationDatums.validateReferences(s, sources, [requirement]),
      "undeclared foundation datum: seat-edge");
    s = withScheme(s, null, withDatum(s.secondary, s.primary.id));
    rejects(() -> FoundationDatums.copy(s), "Duplicate foundation datum");
    s = scheme();
    s = withScheme(s, withDatum(s.primary, null, null, withFrame(s.primary.frame, null, null, 0)));
    rejects(() -> FoundationDatums.copy(s), "unit rotation");
    var bad = materia.casting.CastingRecordCodec.withField(materia.casting.CastingRecordCodec.parseJsonValue(saved),
      "oldDatum", true);
    rejects(() -> FoundationDatums.snapshot(bad), "Unexpected casting record fields");
    var envelope = materia.casting.CastingEnvelope.build(100, 80, 60);
    var feature = materia.casting.CastingPatterns.box("register",
      materia.casting.CastingFeature.CastingFeatureKind.Lightening,
      [materia.casting.CastingPatterns.face("body.z-min")],
      20,
      20,
      20,
      0,
      0,
      0);
    s = scheme();
    s = withScheme(s,
      withDatum(s.primary, null, null, F.fromRotationMatrix(30, 0, 0, [1, 0, 0, 0, -1, 0, 0, 0, -1])),
      withDatum(s.secondary, null, FeatureFace("register", "register-body.x-min"),
      F.fromRotationMatrix(-10, 0, 10, [0, 0, 1, 0, 1, 0, -1, 0, 0])));
    requirement = withRequirement(requirement, null, null, null, "x-secondary");
    var edge:InterfaceRequirement = {
      id: "edge",
      geometry: Line(F.identity()),
      route: AdjustedAtAssembly,
      allowanceMm: 0,
      finishingProcessErrorMm: materia.casting.CastingInput.Unresolved("Finishing process error allocation"),
      permittedFinishes: [PushScrews],
      positionToleranceMm: 0.01,
      datumReference: "z-primary",
      relationshipIds: []
    };
    var inserts:Array<FoundationDatumInsert> = [
      {id: "seat", pose: F.identity(), holes: TestInsertHoles.through(5, 20), interfaces: [edge]},
      {id: "other-seat", pose: F.identity(), holes: [], interfaces: [edge]}
    ];
    check(FoundationDatums.validateSource(s, envelope, [feature], inserts, [requirement]).length == 0,
      "source references use exact finished cavity faces and scoped insert interface IDs");
    s = withScheme(s, withDatum(s.primary, null, null, withFrame(s.primary.frame, null, 1)));
    rejects(() -> FoundationDatums.validateSource(s, envelope, [feature], inserts, [requirement]),
      "does not match referenced face: z-primary");
    s = withScheme(s, withDatum(s.primary, null, null, withFrame(s.primary.frame, 51, 0)));
    rejects(() -> FoundationDatums.validateSource(s, envelope, [feature], inserts, [requirement]),
      "does not match referenced face: z-primary");
    s = withScheme(s, withDatum(s.primary, null, null, F.translation(30, 0, 0)));
    rejects(() -> FoundationDatums.validateSource(s, envelope, [feature], inserts, [requirement]),
      "does not match referenced face: z-primary");
    var angle = 1e-5, c = Math.cos(angle), sn = Math.sin(angle);
    s = withScheme(s,
      withDatum(s.primary, null, null, F.fromRotationMatrix(30, 0, 0, [c, 0, sn, 0, -1, 0, sn, 0, -c])));
    rejects(() -> FoundationDatums.validateSource(s, envelope, [feature], inserts, [requirement]),
      "does not match referenced face: z-primary");
    s = withScheme(s,
      withDatum(s.primary, null, null, F.fromRotationMatrix(30, 0, 0, [1, 0, 0, 0, -1, 0, 0, 0, -1])),
      withDatum(s.secondary, null, null, withFrame(s.secondary.frame, -9)));
    rejects(() -> FoundationDatums.validateSource(s, envelope, [feature], inserts, [requirement]),
      "does not match referenced face: x-secondary");
    inserts[0] = withInsertPose(inserts[0], F.fromRotationMatrix(5, 6, 7, [0, -1, 0, 1, 0, 0, 0, 0, 1]));
    s = withScheme(s,
      null,
      withDatum(s.secondary, null, null, withFrame(s.secondary.frame, -10)),
      withDatum(s.tertiary, null, null, F.compose(inserts[0].pose, F.translation(4, 0, 0))));
    check(FoundationDatums.validateSource(s, envelope, [feature], inserts, [requirement]).length == 0,
      "line datum accepts translation along the source line after composing the insert pose");
    s = withScheme(s, null, null,
      withDatum(s.tertiary, null, null, withFrame(s.tertiary.frame, s.tertiary.frame.x + 1)));
    rejects(() -> FoundationDatums.validateSource(s, envelope, [feature], inserts, [requirement]),
      "does not match source interface line: a-tertiary");
    s = withScheme(s, null, null,
      withDatum(s.tertiary, null, DatumReference.InsertHole("seat", "fixing"),
      F.compose(inserts[0].pose, inserts[0].holes[0].frame)));
    check(FoundationDatums.validateSource(s, envelope, [feature], inserts, [requirement]).length == 0,
      "hole datum resolves the actual entry and directed axis in foundation coordinates");
    s = withScheme(s, null, null,
      withDatum(s.tertiary, null, null, withFrame(s.tertiary.frame, null, s.tertiary.frame.z + 1)));
    rejects(() -> FoundationDatums.validateSource(s, envelope, [feature], inserts, [requirement]),
      "does not match source hole entry: a-tertiary");
    edge = withRequirement(edge, Plane(F.translation(0, 0, 20)), InterfaceRoute.Ground, [InterfaceFinish.Ground]);
    inserts[0] = {
      id: inserts[0].id,
      pose: inserts[0].pose,
      holes: inserts[0].holes,
      interfaces: [edge]
    };
    s = withScheme(s, null, null,
      withDatum(s.tertiary, null, DatumReference.InsertInterface("seat", "edge"),
      F.compose(inserts[0].pose, F.translation(2, 3, 20))));
    check(FoundationDatums.validateSource(s, envelope, [feature], inserts, [requirement]).length == 0,
      "plane datum accepts an in-plane origin without inventing contact extents");
    s = withScheme(s, null, null,
      withDatum(s.tertiary, null, null, withFrame(s.tertiary.frame, null, s.tertiary.frame.z + 1)));
    rejects(() -> FoundationDatums.validateSource(s, envelope, [feature], inserts, [requirement]),
      "does not match source interface plane: a-tertiary");
    s = withScheme(s,
      null,
      withDatum(s.secondary, null, FeatureFace("register", "register-body.missing")),
      withDatum(s.tertiary, null, null, withFrame(s.tertiary.frame, null, s.tertiary.frame.z - 1)));
    rejects(() -> FoundationDatums.validateSource(s, envelope, [feature], inserts, [requirement]),
      "Unknown foundation datum reference: x-secondary");
    s = withScheme(s, null, withDatum(s.secondary, null, FeatureFace("register", "register-body.x-min")));
    feature = withFeatureSolid(feature,
      materia.casting.CastingFeature.CastingGeometrySolid.Cut(materia.casting.CastingSolid.Cylinder(20, 20)));
    var unresolved = FoundationDatums.validateSource(s, envelope, [feature], inserts, [requirement]);
    check(unresolved.length == 1 && unresolved[0].featureId == "register" && unresolved[0].datumId == "x-secondary",
      "round datum boundary stays explicitly unresolved without an invented box face");
    s = withScheme(s, null, withDatum(s.secondary, null, FeatureFace("absent-feature", "face")));
    rejects(() -> FoundationDatums.validateSource(s, envelope, [feature], inserts, [requirement]),
      "Unknown foundation datum reference: x-secondary");
    println('FoundationDatumTests: $assertions assertions passed');
  }
}
