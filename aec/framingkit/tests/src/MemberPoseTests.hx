import framingkit.MemberPose;
import framingkit.MemberPose.Vec3;
import framingkit.PurlinRoof;
import framingkit.ResolvedFraming;
import projectkit.authoring.DocumentVariant;
import std.test.Expect;
import framingkit.authoring.FramingPipeline;

function nearVec(a:Vec3, b:Vec3, tol:Float = 1e-6):Void {
  Expect.that(Math.abs(a.x - b.x) < tol);
  Expect.that(Math.abs(a.y - b.y) < tol);
  Expect.that(Math.abs(a.z - b.z) < tol);
}

function assertOrthonormalRightHanded(pose:MemberPose):Void {
  Expect.that(Math.abs(pose.xDirection.length() - 1.0) < 1e-9);
  Expect.that(Math.abs(pose.yDirection.length() - 1.0) < 1e-9);
  Expect.that(Math.abs(pose.normal.length() - 1.0) < 1e-9);
  Expect.that(Math.abs(pose.xDirection.dot(pose.yDirection)) < 1e-9);
  Expect.that(Math.abs(pose.xDirection.dot(pose.normal)) < 1e-9);
  Expect.that(Math.abs(pose.yDirection.dot(pose.normal)) < 1e-9);
  nearVec(pose.xDirection.cross(pose.yDirection), pose.normal, 1e-9);
  final sample = new Vec3(12.5, -34.25, 7.75);
  nearVec(pose.toLocal(pose.toWorld(sample)), sample, 1e-9);
}

@:test function headlessPosesCoverEveryM3MemberIncludingRakingTracks():Void {
  final plan = FramingPipeline.load(Embed.text("../../examples/housing-t2-m3.hxon")).unwrap();
  final frame = new ResolvedFraming(plan.building);
  var rakingTracks = 0;
  var wallMembers = 0;
  for (run in frame.walls) {
    for (entry in run.schedule) {
      final m = entry.member, c = m.component;
      final local = MemberPose.forMember(m, false);
      final world = MemberPose.forWallMember(run.wall, run.storey, m);
      assertOrthonormalRightHanded(local);
      assertOrthonormalRightHanded(world);
      wallMembers++;
      if (m.trackSlope != 0) {
        rakingTracks++;
        // Station axis runs along the sloped web datum; normal points down the flange.
        final cosine = 1 / m.trackFactor();
        final sine = m.trackSlope * cosine;
        final along = run.wall.vertical ? Vec3.Y : Vec3.X;
        final expectedStation = along.scale(cosine).add(Vec3.Z.scale(sine));
        final expectedNormal = along.scale(sine).add(Vec3.Z.scale(-cosine));
        nearVec(world.yDirection, expectedStation, 1e-9);
        nearVec(world.normal, expectedNormal, 1e-9);
        // Local (web/2, length/2, 0) maps to the centre of the web datum in world coordinates.
        final expectedCenter = MemberPose.wallPoint(run.wall, run.storey, m.centerX(), c.offset, m.centerZ());
        nearVec(world.toWorld(new Vec3(c.depth / 2, m.length / 2, 0)), expectedCenter, 1e-6);
      } else if (m.role == "stud" || m.role == "bottom-track" || m.role == "top-track" || m.role == "header"
        || m.role == "sill") {
        final flange = (c.section?.horizontal ?? false) ? c.height : c.width;
        final expectedCenter = MemberPose.wallPoint(run.wall, run.storey, m.centerX(), c.offset, m.centerZ());
        nearVec(world.toWorld(new Vec3(c.depth / 2, m.length / 2, flange / 2)), expectedCenter, 1e-6);
      }
    }
    for (pin in run.rivets) {
      assertOrthonormalRightHanded(MemberPose.forRivet(pin));
      assertOrthonormalRightHanded(MemberPose.forWallRivet(run.wall, run.storey, pin));
    }
  }
  Expect.equal(rakingTracks, 4);
  Expect.that(wallMembers > 200);

  // Panelized M3 splits the gable walls and produces 8 raking top tracks.
  final panelFiles = [
    "housing-t2-m3.hxon" => Embed.text("../../examples/housing-t2-m3.hxon"),
    "housing-panels.hxon" => Embed.text("../../examples/housing-panels.hxon"),
    "housing-t2-m3-panels.hxon" => Embed.text("../../examples/housing-t2-m3-panels.hxon")
  ];
  final panelVariant = DocumentVariant.load("housing-t2-m3-panels.hxon", path -> {
    final text = panelFiles.get(path);
    return text == null ? Err('Missing $path') : Ok(text);
  }).unwrap() ?? throw new Exception("Expected panelized variant");
  final panelFrame = new ResolvedFraming(FramingPipeline.load(panelVariant.source).unwrap().building);
  var panelRaking = 0;
  for (run in panelFrame.walls) for (entry in run.schedule) {
    final world = MemberPose.forWallMember(run.wall, run.storey, entry.member);
    assertOrthonormalRightHanded(world);
    if (entry.member.trackSlope != 0) panelRaking++;
  }
  Expect.equal(panelRaking, 8);

  // Every roof cassette member and rivet also resolves cleanly headlessly.
  var cassetteMembers = 0;
  for (unit in frame.cassettes) {
    for (entry in unit.schedule) {
      assertOrthonormalRightHanded(MemberPose.forMember(entry.member, false));
      assertOrthonormalRightHanded(MemberPose.forCassetteMember(unit, entry.member));
      cassetteMembers++;
    }
    for (pin in unit.rivets) assertOrthonormalRightHanded(MemberPose.forCassetteRivet(unit, pin));
  }
  Expect.that(cassetteMembers > 500);
}

@:test function headlessPosesCoverStrapsBlockingBracesOpeningsFloorsAndPurlins():Void {
  // Straps
  final strapFrame =
    new ResolvedFraming(FramingPipeline.load(Embed.text("../../examples/wall-bracing.hxon")).unwrap().building);
  var straps = 0;
  for (run in strapFrame.walls) for (entry in run.schedule) {
    assertOrthonormalRightHanded(MemberPose.forWallMember(run.wall, run.storey, entry.member));
    if (entry.member.strap != null) straps++;
  }
  Expect.that(straps > 0);

  // Blocking and angle clips
  final blockFrame =
    new ResolvedFraming(FramingPipeline.load(Embed.text("../../examples/wall-blocking.hxon")).unwrap().building);
  var clips = 0;
  for (run in blockFrame.walls) for (entry in run.schedule) {
    assertOrthonormalRightHanded(MemberPose.forWallMember(run.wall, run.storey, entry.member));
    if (entry.member.role == "block-clip") clips++;
  }
  Expect.that(clips > 0);

  // Roof opening headers & lattice diagonal braces
  final skylightFrame =
    new ResolvedFraming(FramingPipeline.load(Embed.text("../../examples/roof-light.hxon")).unwrap().building);
  var headers = 0, braces = 0;
  for (unit in skylightFrame.cassettes) for (entry in unit.schedule) {
    assertOrthonormalRightHanded(MemberPose.forCassetteMember(unit, entry.member));
    if (entry.member.role == "opening-header") headers++;
    if (entry.member.braceRise != 0) braces++;
  }
  Expect.that(headers > 0);
  Expect.that(braces > 0);

  // Turned and unturned floor framing
  final floorFrame =
    new ResolvedFraming(FramingPipeline.load(Embed.text("../../examples/automatic-storeys.hxon")).unwrap().building);
  Expect.that(floorFrame.floors.length > 0);
  for (floor in floorFrame.floors) for (entry in floor.schedule) {
    final pose = MemberPose.forFloorMember(floor, entry.member);
    assertOrthonormalRightHanded(pose);
    final placed = MemberPose.horizontalPlace(floor.panel, MemberPose.forMember(entry.member, false));
    assertOrthonormalRightHanded(placed);
  }

  // Z-purlin roof steel
  final files = [
    "housing-t2-m3.hxon" => Embed.text("../../examples/housing-t2-m3.hxon"),
    "housing-z-roof.hxon" => Embed.text("../../examples/housing-z-roof.hxon"),
    "z-roof.hxon" => Embed.text("../../examples/housing-t2-m3-z-roof.hxon")
  ];
  final variant = DocumentVariant.load("z-roof.hxon", path -> {
    final text = files.get(path);
    return text == null ? Err('Missing $path') : Ok(text);
  }).unwrap() ?? throw new Exception("Expected variant");
  final zPlan = FramingPipeline.load(variant.source).unwrap();
  final purlins = PurlinRoof.resolve(zPlan.building);
  Expect.equal(purlins.length, 1);
  Expect.equal(purlins[0].parts.length, 28);
  for (part in purlins[0].parts) {
    final pose = MemberPose.forPurlin(part);
    assertOrthonormalRightHanded(pose);
    nearVec(pose.origin, Vec3.fromVertex(part.origin), 1e-9);
    nearVec(pose.xDirection, Vec3.fromVertex(part.across), 1e-9);
    nearVec(pose.normal, Vec3.fromVertex(part.along), 1e-9);
  }
}
