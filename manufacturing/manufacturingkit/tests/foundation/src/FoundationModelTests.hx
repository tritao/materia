import manufacturingkit.testing.TestInsertHoles;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.BoxAlgebra;
import materia.casting.CastingCavities;
import materia.casting.CastingEnvelope;
import materia.casting.CastingFeature;
import materia.casting.CastingFeature.CastingDimension;
import materia.casting.CastingFeatureCodec;
import materia.casting.CastingPatterns as P;
import materia.casting.CastingSolid;
import materia.casting.CastingSolid.CastingSolidCodec;
import materia.casting.InsertOrigin;
import materia.casting.InsertOrigin.InsertOriginCodec;
import materia.casting.InsertSpec.InsertBody;
import materia.casting.InsertSpec.InsertBodyCodec;

class FoundationModelTests {
  static var assertions = 0;

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }

  static function rejects(fn:Void->Void, text:String):Void {
    var message = "";
    try fn() catch (e:Exception) message = '$e';
    check(message.indexOf(text) >= 0, "Expected " + text + ", got " + message);
  }

  static function volume(p:materia.casting.CastingPrism):Float return materia.casting.CastingPolygons.area(p.profile)
    * p.height;

  static function withFrame(f:materia.assembly.AssemblyRecord.AssemblyFrame, ?x:Float, ?y:Float,
      ?z:Float):materia.assembly.AssemblyRecord.AssemblyFrame return new AssemblyFrame(x != null ? x : f.x,
    y != null ? y : f.y, z != null ? z : f.z, f.qx, f.qy, f.qz, f.qw);

  static function withGeometry(g:materia.casting.CastingFeature.CastingGeometry,
      ?solid:materia.casting.CastingFeature.CastingGeometrySolid,
      ?pose:materia.assembly.AssemblyRecord.AssemblyFrame):materia.casting.CastingFeature.CastingGeometry return {
        solid: solid != null ? solid : g.solid,
        pose: pose != null ? pose : g.pose
      };

  static function withFeature(f:CastingFeature, ?kind:materia.casting.CastingFeature.CastingFeatureKind,
      ?geometry:materia.casting.CastingFeature.CastingGeometry,
      ?openings:Array<materia.casting.CastingFeature.CastingOpening>,
      ?draft:materia.casting.CastingFeature.CastingDraft, ?owner:Null<String>,
      ?setOwner:Bool):CastingFeature return {
        id: f.id,
        kind: kind != null ? kind : f.kind,
        geometry: geometry != null ? geometry : f.geometry,
        openings: openings != null ? openings : f.openings,
        draft: draft != null ? draft : f.draft,
        cornerRadius: f.cornerRadius,
        owner: setOwner == true ? owner : f.owner,
        adjustable: f.adjustable
      };

  static function withHole(h:materia.casting.InsertHole, ?diameter:Float,
      ?extent:materia.casting.InsertHole.HoleExtent,
      ?thread:Null<materia.casting.InsertHole.InsertThread>, ?setThread:Bool,
      ?tapDrill:Null<Float>, ?setTapDrill:Bool,
      ?threadDepth:Null<Float>, ?setThreadDepth:Bool,
      ?clearanceDiameter:Float,
      ?relief:Null<materia.casting.InsertHole.InsertBoreRelief>, ?setRelief:Bool,
      ?limits:materia.casting.InsertHole.InsertHoleLimits):materia.casting.InsertHole return {
        id: h.id,
        frame: h.frame,
        diameter: diameter != null ? diameter : h.diameter,
        depth: h.depth,
        extent: extent != null ? extent : h.extent,
        thread: setThread == true ? thread : h.thread,
        tapDrill: setTapDrill == true ? tapDrill : h.tapDrill,
        threadDepth: setThreadDepth == true ? threadDepth : h.threadDepth,
        clearanceDiameter: clearanceDiameter != null ? clearanceDiameter : h.clearanceDiameter,
        counterbore: h.counterbore,
        relief: setRelief == true ? relief : h.relief,
        limits: limits != null ? limits : h.limits
      };

  static function withLimits(l:materia.casting.InsertHole.InsertHoleLimits,
      ?threaded:Null<{minEngagement:Float, minTipGap:Float}>, ?setThreaded:Bool,
      ?minWall:Float):materia.casting.InsertHole.InsertHoleLimits return {
        policyId: l.policyId,
        threaded: setThreaded == true ? threaded : l.threaded,
        minBack: l.minBack,
        minWall: minWall != null ? minWall : l.minWall,
        minClearance: l.minClearance,
        overrides: l.overrides
      };

  static function withCatalogue(p:materia.casting.InsertOrigin.CatalogueInsert, ?revision:String,
      ?geometryBasis:materia.casting.InsertOrigin.InsertGeometryBasis,
      ?geometryFingerprint:Null<String>, ?setFingerprint:Bool,
      ?evidence:Array<{reference:String, sha256:String}>):materia.casting.InsertOrigin.CatalogueInsert return {
        manufacturer: p.manufacturer,
        reference: p.reference,
        revision: revision != null ? revision : p.revision,
        holePolicyId: p.holePolicyId,
        document: p.document,
        geometryBasis: geometryBasis != null ? geometryBasis : p.geometryBasis,
        geometryFingerprint: setFingerprint == true ? geometryFingerprint : p.geometryFingerprint,
        evidence: evidence != null ? evidence : p.evidence
      };

  public static function main():Void {
    CastingInputTests.run();
    CastingProfileTests.run();
    CastingDraftSectionTests.run();
    CastingRegionTests.run();
    FoundationRequirementTests.main();
    PourPlanningTests.run();
    InterfaceStockTests.run();
    InsertManufacturingTests.run();
    HoleClearanceBudgetTests.run();
    ReplicationJigTests.run();
    ReplicationRelationshipTests.run();
    FoundationJointTests.run();
    insertBodies();
    threadRelief();
    solidFeatures();
    insertOrigin();
    var body = CastingEnvelope.build(100, 80, 100);
    var cut = P.box("pocket",
      Lightening,
      [P.face("body.z-min")],
      40,
      30,
      25,
      0,
      0,
      0,
      null,
      [CastingDimension.Width, CastingDimension.Depth, CastingDimension.Height]);
    var encoded = CastingFeatureCodec.encode([cut]);
    check(CastingFeatureCodec.encode(CastingFeatureCodec.decode(encoded)) == encoded, "typed feature codec roundtrip");
    var derived = CastingCavities.derive(body, [cut])[0];
    check(BoxAlgebra.volume(CastingCavities.boxes(derived)) == 30000, "exact box cavity");
    cut = withFeature(cut, null, withGeometry(cut.geometry,
      materia.casting.CastingFeature.CastingGeometrySolid.Cut(materia.casting.CastingSolid.Box(40, 30, 26)),
      withFrame(cut.geometry.pose, null, null, -1)));
    check(volume(CastingCavities.prisms(CastingCavities.derive(body, [cut])[0])[0]) == 30000,
      "cut margin does not change finished cavity");
    cut = withFeature(cut, null, null, []);
    rejects(() -> CastingCavities.derive(body, [cut]), "Undeclared casting breakout: pocket");
    cut = withFeature(cut, null, null, [P.face("body.x-min")]);
    rejects(() -> CastingCavities.derive(body, [cut]), "Unreached declared opening: pocket");
    var cells = [{x: 0.0, y: 0.0, z: 0.0, width: 100.0, depth: 60.0, height: 20.0}];
    check(Math.abs(BoxAlgebra.minimumIy(cells, 0, 100) - 60 * 20 * 20 * 20 / 12) < 1e-8, "solid beam section inertia");
    var removed = BoxAlgebra.remove(cells, {x: 40, y: 0, z: 0, width: 20, depth: 30, height: 20});
    check(BoxAlgebra.volume(removed) == 108000, "exact retained material volume");
    check(Math.abs(BoxAlgebra.minimumIy(removed, 0, 100) - 30 * 20 * 20 * 20 / 12) < 1e-8,
      "minimum section through cutout");
    check(BoxAlgebra.volume(BoxAlgebra.compact(removed)) == BoxAlgebra.volume(removed),
      "compaction preserves exact material");
    var whole = {x: 0.0, y: 0.0, z: 0.0, width: 20.0, depth: 30.0, height: 40.0};
    var almostWhole = {x: 0.0, y: 0.0, z: 0.0, width: 20.0 - 5e-14, depth: 30.0, height: 40.0};
    check(BoxAlgebra.difference(whole, almostWhole).length == 0,
      "coincident-plane roundoff does not become a degenerate collision sliver");
    var clearance = BoxAlgebra.difference(whole,
      {x: 0.0, y: 0.0, z: 0.0, width: 20.0 - 1e-5, depth: 30.0, height: 40.0});
    check(clearance.length == 1 && Math.abs(clearance[0].width - 1e-5) < 1e-12,
      "small intentional material thickness survives plane tolerance");
    var nearPlanes = BoxAlgebra.compact([
      {x: 0.0, y: 0.0, z: 0.0, width: 20.0, depth: 10.0, height: 10.0},
      {x: 20.0 - 5e-14, y: 10.0, z: 0.0, width: 20.0, depth: 10.0, height: 10.0},
      {x: 0.0, y: 20.0, z: 0.0, width: 40.0, depth: 10.0, height: 10.0}
    ]);
    for (piece in nearPlanes) check(piece.width > 1e-9 && piece.depth > 1e-9 && piece.height > 1e-9,
      "compaction does not reintroduce coincident-plane slivers");
    check(Math.abs(BoxAlgebra.volume(nearPlanes) - 8000) < 1e-8,
      "near-coincident partition planes preserve union volume");
    var touchParent = P.box("touch-parent", Lightening, [], 10, 10, 10, 0, 0, 10);
    var touchAccess = P.box("touch-access", ServiceOpening, [P.feature(touchParent.id)], 10, 10, 10, 10, 10, 10);
    rejects(() -> CastingCavities.derive(body, [touchParent, touchAccess]),
      "Unreached feature opening: touch-access touch-parent");
    touchAccess = withFeature(touchAccess, null, withGeometry(touchAccess.geometry, null,
      withFrame(touchAccess.geometry.pose, null, 0)));
    check(CastingCavities.derive(body, [touchParent, touchAccess]).length == 2,
      "feature openings require positive area instead of edge-only contact");
    var tilted = P.box("almost-axis", Lightening, [], 10, 10, 10, 0, 0, 10);
    var angle = 1e-5, cosine = Math.cos(angle), sine = Math.sin(angle);
    tilted = withFeature(tilted, null, withGeometry(tilted.geometry, null,
      materia.assembly.AssemblyFrames.fromRotationMatrix(0,
      0,
      10,
      [cosine, -sine, 0, sine, cosine, 0, 0, 0, 1])));
    rejects(() -> CastingCavities.derive(body, [tilted]), "Unsupported casting feature: almost-axis");
    var drafted = P.box("drafted-intent", Lightening, [], 10, 10, 10, 0, 0, 10);
    drafted = withFeature(drafted, null, null, null, {degrees: 2, axis: drafted.draft.axis});
    var draftIntent = CastingCavities.derive(body, [drafted])[0];
    check(!CastingCavities.supportsBoxes(draftIntent),
      "draft intent decodes without approximating its finished geometry");
    rejects(() -> CastingCavities.boxes(draftIntent), "Unsupported non-box finished cavity: drafted-intent");
    var legacy = JsonEdit.set(materia.casting.CastingRecordCodec
      .parseJsonValue(CastingFeatureCodec.encode([touchParent])), "version", 1);
    rejects(() -> CastingFeatureCodec.decode(materia.project.CanonicalJson.write(legacy)),
      "Unsupported casting feature schema");
    var holes = TestInsertHoles.through(6, 20);
    holes[0] = withHole(holes[0], null, null,
      {
        designation: "M7",
        majorDiameter: 7,
        pitch: 1,
        starts: 1,
        hand: Right,
        internal: true,
        toleranceClass: "6H",
        profile: Metric
      }, true,
      6, true,
      holes[0].depth, true,
      7.5,
      null, false,
      withLimits(holes[0].limits, {minEngagement: 7, minTipGap: 1}, true));
    var copied = materia.casting.InsertHole.InsertHoleCodec
      .snapshot(materia.project.CanonicalJson.toJsonValue(holes));
    check(copied[0].thread != null && copied[0].thread.designation == "M7", "thread data has portable typed tokens");
    copied[0] = withHole(copied[0], 5);
    check(holes[0].diameter == 6, "hole snapshots are detached");
    holes[0] = withHole(holes[0], null, null, null, false, null, false, null, false, null, null, false,
      withLimits(holes[0].limits, null, false, 0));
    rejects(() -> materia.casting.InsertHole.InsertHoleCodec
      .snapshot(materia.project.CanonicalJson.toJsonValue(holes)), "Invalid insert hole limit: minWall");
    var near = 20.000000000000057;
    var sections:Array<materia.casting.Box3> = [
      {x: 0, y: 0, z: 0, width: 40, depth: 10, height: 10},
      {x: 0, y: 0, z: 10, width: 20, depth: 10, height: 10},
      {x: near, y: 0, z: 10, width: 40 - near, depth: 10, height: 10}
    ];
    check(Math.abs(BoxAlgebra.minimumIy(sections, 0, 40) - 10 * 20 * 20 * 20 / 12) < 1e-6,
      "coincident clipping planes do not invent a weak section one ULP wide");
    sections[2] = {
      x: 20.000001,
      y: sections[2].y,
      z: sections[2].z,
      width: 40 - 20.000001,
      depth: sections[2].depth,
      height: sections[2].height
    };
    check(Math.abs(BoxAlgebra.minimumIy(sections, 0, 40) - 10 * 10 * 10 * 10 / 12) < 1e-6,
      "a resolved narrow gap still controls the minimum section stiffness");
    println("FoundationModelTests: " + assertions + " assertions passed");
  }

  static function insertBodies():Void {
    var box = CastingSolidCodec.snapshot(materia.project.CanonicalJson.toJsonValue({
      kind: "box", width: 20, depth: 30, height: 40
    }));
    var cylinder = CastingSolidCodec.snapshot(materia.project.CanonicalJson.toJsonValue({
      kind: "cylinder", diameter: 8, height: 40
    }));
    check(switch box {
      case Box(w, d, h):
        w == 20 && d == 30 && h == 40;
      default:
        false;
    }, "primitive box dimensions");
    check(switch cylinder {
      case Cylinder(d, h):
        d == 8 && h == 40;
      default:
        false;
    }, "primitive cylinder dimensions");
    var cut = materia.casting.CastingPatterns.box("shape-domain",
      materia.casting.CastingFeature.CastingFeatureKind.Lightening,
      [],
      8,
      8,
      40,
      0,
      0,
      0);
    cut = withFeature(cut, null, withGeometry(cut.geometry,
      materia.casting.CastingFeature.CastingGeometrySolid.Insert(Primitive(cylinder))));
    rejects(() -> CastingFeatureCodec.copy([cut]), "Design cut cannot use insert retention geometry");
    cut = withFeature(cut,
      materia.casting.CastingFeature.CastingFeatureKind.InsertRecess,
      withGeometry(cut.geometry, materia.casting.CastingFeature.CastingGeometrySolid.Cut(cylinder)),
      null, null, "source-insert", true);
    rejects(() -> CastingFeatureCodec.copy([cut]), "Insert recess requires source insert geometry");
    var formed = CrimpedSocket(Cylinder(8, 25), {length: 15, width: 11, thickness: 2.2, wave: 1.4, blend: 0.5});
    for (body in [Primitive(box), Primitive(cylinder), formed]) {
      var encoded = InsertBodyCodec.encode(body);
      check(InsertBodyCodec.encode(InsertBodyCodec.decode(encoded)) == encoded, "strict insert exterior round trip");
      check(InsertBodyCodec.encode(InsertBodyCodec.copy(body)) == encoded, "typed insert exterior snapshot");
      var spec:materia.casting.InsertSpec = {
        body: body,
        holes: [],
        anchorage: materia.casting.InsertAnchorage.Undeclared,
        origin: Fabricated(materia.casting.InsertManufacturing.InsertManufacturingCodec
          .draft(materia.casting.InsertMaterial.InsertMaterials
          .specification(materia.casting.InsertMaterial.C45Bright))),
        interfaces: []
      };
      var copied =
        materia.casting.InsertSpec.InsertSpecCodec.snapshot(materia.casting.InsertSpec.InsertSpecCodec.record(spec));
      check(copied.holes.length == 0 && InsertBodyCodec.encode(copied.body) == encoded,
        "one insert contract without invented holes");
    }
    var copied = InsertBodyCodec.copy(formed);
    formed = switch formed {
      case CrimpedSocket(mouth, tail):
        CrimpedSocket(mouth, {
          length: tail.length,
          width: 12,
          thickness: tail.thickness,
          wave: tail.wave,
          blend: tail.blend
        });
      default:
        formed;
    };
    check(switch copied {
      case CrimpedSocket(_, tail):
        tail.width == 11;
      default:
        false;
    }, "snapshot detaches retention dimensions");
    rejects(() -> CastingSolidCodec.snapshot(materia.project.CanonicalJson.toJsonValue({
      kind: "sphere", diameter: 8
    })), "Unsupported casting solid kind");
    rejects(() -> CastingSolidCodec.snapshot(materia.project.CanonicalJson.toJsonValue({
      kind: "cylinder", diameter: 0, height: 40
    })), "finite and positive");
    rejects(() -> CastingSolidCodec.record(Cylinder(Math.NaN, 40)), "finite and positive");
    rejects(() -> CastingSolidCodec.record(Box(20, -30, 40)), "finite and positive");
    rejects(() -> CastingSolidCodec.snapshot(materia.project.CanonicalJson.toJsonValue({
      kind: "cylinder", diameter: 8, height: 40, tail: null
    })),
      "Unexpected casting record fields");
    rejects(() -> InsertBodyCodec.record(CrimpedSocket(Box(8, 8, 25),
      {length: 15, width: 11, thickness: 2.2, wave: 1.4, blend: 0.5})),
      "mouth must be cylindrical");
    rejects(() -> InsertBodyCodec.record(CrimpedSocket(Cylinder(8, 25),
      {length: 15, width: 7, thickness: 2.2, wave: 1.4, blend: 0.5})),
      "Inconsistent insert crimped tail");
    rejects(() -> CastingSolidCodec.snapshot(materia.project.CanonicalJson.toJsonValue({
      kind: "box", width: 20, depth: 30
    })), "Unexpected casting record fields");
    rejects(() -> CastingSolidCodec.snapshot(materia.project.CanonicalJson.toJsonValue({
      kind: "cylinder", diameter: "8", height: 40
    })), "Invalid casting number");
    rejects(() -> materia.casting.InsertSpec.InsertSpecCodec.snapshot(materia.project.CanonicalJson.toJsonValue({
      body: InsertBodyCodec.record(Primitive(box)),
      holes: null,
      anchorage: {kind: "undeclared"},
      origin: {kind: "fabricated"},
      interfaces: new Array<materia.casting.InterfaceRequirement>()
    })),
      "Invalid insert hole list");
  }

  static function threadRelief():Void {
    var base = TestInsertHoles.through(5, 25)[0];
    var hole = withHole(base, null, Blind,
      {
        designation: "M6",
        majorDiameter: 6,
        pitch: 1,
        starts: 1,
        hand: Right,
        internal: true,
        toleranceClass: "6H",
        profile: Metric
      }, true,
      5, true,
      6, true,
      6.6,
      {diameter: 6.2, start: 6.0}, true,
      withLimits(base.limits, {minEngagement: 6, minTipGap: 1}, true));
    var copy = materia.casting.InsertHole.InsertHoleCodec
      .snapshot(materia.project.CanonicalJson.toJsonValue([hole]))[0];
    check(copy.threadDepth == 6
      && copy.depth == 25 && copy.relief != null && copy.relief.start == 6 && copy.relief.diameter == 6.2,
      "short thread and deeper clearance bore remain distinct");
    hole = withHole(hole, null, null, null, false, null, false, null, false, null,
      {diameter: 6.2, start: 5.0}, true);
    rejects(() -> materia.casting.InsertHole.InsertHoleCodec
      .snapshot(materia.project.CanonicalJson.toJsonValue([hole])), "Invalid insert thread relief");
    hole = withHole(hole, null, null, null, false, null, false, null, false, null,
      {diameter: 6.0, start: 6.0}, true);
    rejects(() -> materia.casting.InsertHole.InsertHoleCodec
      .snapshot(materia.project.CanonicalJson.toJsonValue([hole])), "Invalid insert thread relief");
    hole = withHole(hole, null, Through, null, false, null, false, null, false, null,
      {diameter: 6.2, start: 6.0}, true);
    rejects(() -> materia.casting.InsertHole.InsertHoleCodec
      .snapshot(materia.project.CanonicalJson.toJsonValue([hole])), "Invalid insert thread relief");
  }

  static function solidFeatures():Void {
    var feature = P.box("round-port", ServiceOpening, [P.face("body.z-max")], 1, 1, 1, 0, 0, 80);
    feature = withFeature(feature, null, withGeometry(feature.geometry,
      materia.casting.CastingFeature.CastingGeometrySolid.Cut(materia.casting.CastingSolid.Cylinder(8, 40))));
    var encoded = CastingFeatureCodec.encode([feature]);
    check(CastingFeatureCodec.encode(CastingFeatureCodec.decode(encoded)) == encoded, "solid feature schema roundtrip");
    var cavity = CastingCavities.derive(CastingEnvelope.build(100, 80, 100), [feature])[0];
    check(switch cavity.geometry {
      case SolidIntersection(body, cut, _):
        body.length == 1 && body[0].height == 100
          && materia.casting.CastingFeature.CastingGeometrySolids.height(cut.geometry.solid) == 40
          && cut.geometry.pose.z == 80;
      default:
        false;
    }, "non-box derivation retains the exact cut/body expression without clipping the design cut");
    rejects(() -> CastingCavities.boxes(cavity), "Unsupported non-box finished cavity: round-port");
    var previous = JsonEdit.set(materia.casting.CastingRecordCodec.parseJsonValue(encoded), "version", 2);
    rejects(() -> CastingFeatureCodec.decode(materia.project.CanonicalJson.write(previous)),
      "Unsupported casting feature schema");
  }

  static function insertOrigin():Void {
    var body = Primitive(Box(20, 30, 40));
    var holes:Array<materia.casting.InsertHole> = [];
    var product:materia.casting.InsertOrigin.CatalogueInsert = {
      manufacturer: "test supplier",
      reference: "fixture-product",
      revision: "drawing-1",
      holePolicyId: "fixture-policy",
      document: "fixture-drawing",
      geometryBasis: NominalStudy,
      geometryFingerprint: null,
      evidence: []
    };
    var origin = Catalogue(product);
    var nominal = InsertOriginCodec.copy(origin, body, holes);
    check(switch nominal {
      case Catalogue(p):
        p.geometryBasis == NominalStudy;
      default:
        false;
    }, "catalogue origin is explicitly nominal");
    check(switch InsertOriginCodec.copy(Fabricated(materia.casting.InsertManufacturing.InsertManufacturingCodec
      .draft(materia.casting.InsertMaterial.InsertMaterials.specification(materia.casting.InsertMaterial.C45Bright))),
      body,
      holes) {
        case Fabricated(_):
          true;
        default:
          false;
      }, "fabricated origin is explicit");
    rejects(() -> InsertOriginCodec.snapshot(null, body, holes), "Missing insert origin");
    product = withCatalogue(product, null, null, null, false, [{
      reference: "fixture-measurements",
      sha256: std.crypto.Sha256.digest(std.bytes.Bytes.ofString("synthetic test evidence")).toHex()
    }]);
    origin = Catalogue(product);
    rejects(() -> InsertOriginCodec.copy(origin, body, holes),
      "Nominal insert geometry cannot claim verified geometry evidence");
    product = withCatalogue(product, null, Measured);
    product = withCatalogue(product, null, null, InsertOriginCodec.geometryFingerprint(product, body, holes), true);
    origin = Catalogue(product);
    var measured = InsertOriginCodec.copy(origin, body, holes);
    check(switch measured {
      case Catalogue(p):
        p.evidence.length == 1;
      default:
        false;
    }, "evidence binds the complete insert");
    product = withCatalogue(product, "drawing-2");
    origin = Catalogue(product);
    rejects(() -> InsertOriginCodec.copy(origin, body, holes), "bound to different geometry");
    product = withCatalogue(product, "drawing-1");
    origin = Catalogue(product);
    rejects(() -> InsertOriginCodec.copy(origin, Primitive(Box(22, 30, 40)), holes), "bound to different geometry");
    holes = TestInsertHoles.through(5, 40);
    rejects(() -> InsertOriginCodec.copy(origin, body, holes), "bound to different geometry");
  }
}
