import materia.bim.IfcExporter;
import materia.bim.geometry.LiveModel;
import materia.bim.ifc.BuildingIfc;
import materia.bim.ifc.SolidClashCli;
import materia.framing.GeneralRoofFraming.RoofMemberRole;
import materia.framing.ResolvedFraming;
import materia.framing.authoring.FramingPipeline;
import materia.framing.geometry.GeneralRoofGeometry;
import materia.mep.MepAuthoring;
import std.test.Expect;

final twoStoreyHipPath = "../../../framing/examples/housing-two-storey-hip.hxon";

function countEntities(data:String, kind:String):Int return data.split("=" + kind + "(").length - 1;

@:test function twoStoreyHipGeneralRoofSolidsAndSolidClashes():Void {
  final plan = FramingPipeline.loadFile(twoStoreyHipPath, extensions: MepAuthoring.extensions()).unwrap();
  final frame = ResolvedFraming(plan.building);

  Expect.equal(plan.levels.length, 2);
  Expect.equal(plan.building.stairs.length, 1);
  Expect.that(frame.floors.length > 0);
  Expect.equal(frame.generalRoofs.length, 1);

  final rf = frame.generalRoofs[0];
  Expect.that(rf.membersByRole(HipRafter).length >= 4);
  Expect.that(rf.membersByRole(ValleyRafter).length >= 1);
  Expect.that(rf.membersByRole(JackRafter).length >= 8);
  Expect.equal(rf.dormers.length, 1);
  Expect.equal(rf.penetrations.length, 1);

  // Build and validate closed OCCT 3D solids for every L-shaped hip + dormer + flue roof member.
  final built = GeneralRoofGeometry.buildAll(rf).unwrap();
  defer GeneralRoofGeometry.closeAll(built);
  Expect.equal(built.length, rf.members.length);
  for (item in built) {
    Expect.equal(item.solid.solidCount(), 1);
    Expect.that(item.solid.volume() > 0.0);
  }

  // Exact two-phase OCCT solid clash review across walls, floors, general roof members, and MEP pipes/boxes.
  final clashReport = SolidClashCli.checkPlan(plan).unwrap();
  Expect.that(clashReport.clashes.length == 0, SolidClashCli.format(clashReport, false));
  Expect.that(clashReport.memberCount > 200);
  Expect.that(clashReport.serviceCount >= 40);
}

@:test function twoStoreyHipIfc4ExportWithFraming():Void {
  final plan = FramingPipeline.loadFile(twoStoreyHipPath, extensions: MepAuthoring.extensions()).unwrap();
  final frame = ResolvedFraming(plan.building);
  final rf = frame.generalRoofs[0];

  final live = LiveModel(plan.building);
  defer live.close();
  final plainIfc = BuildingIfc.encode(live, frame, withFraming: false);
  final ifc = BuildingIfc.encode(live, frame, withFraming: true);
  Expect.that(plainIfc.byteLength() > 0);
  Expect.that(ifc.byteLength() > plainIfc.byteLength());
  Expect.equal(countEntities(plainIfc, "IFCMEMBER"), 0);

  // Single linear scan over the IFC4 text so checks do not repeatedly scan ~50 MB of mesh coordinates.
  final counts = Map<String, Int>();
  final memberLines:Array<String> = [];
  final roleMatches = Map<String, Bool>();
  for (line in ifc.lines()) {
    final eq = line.splitOnce("=");
    if (eq == null) continue;
    final paren = eq.after.splitOnce("(");
    if (paren == null) continue;
    final kind = paren.before;
    counts.set(kind, (counts.get(kind) ?? 0) + 1);
    if (kind == "IFCMEMBER") {
      memberLines.push(line);
    } else if (kind == "IFCPROPERTYSINGLEVALUE" && line.contains("'Role',$,IFCTEXT('")) {
      final afterRole = line.splitOnce("'Role',$,IFCTEXT('");
      if (afterRole != null) {
        final roleVal = afterRole.after.splitOnce("')");
        if (roleVal != null) roleMatches.set(roleVal.before, true);
      }
    }
  }
  final membersJoined = memberLines.join("\n");

  Expect.equal(counts.get("IFCBUILDINGSTOREY") ?? 0, 2);
  Expect.that((counts.get("IFCWALL") ?? 0) >= 16);
  Expect.that((counts.get("IFCSLAB") ?? 0) >= 2);
  Expect.that((counts.get("IFCSTAIR") ?? 0) >= 1);
  Expect.that((counts.get("IFCROOF") ?? 0) >= 1);
  Expect.that((counts.get("IFCMEMBER") ?? 0) >= rf.members.length);
  Expect.that((counts.get("IFCWINDOW") ?? 0) >= 10);
  Expect.that((counts.get("IFCDOOR") ?? 0) >= 8);
  Expect.that((counts.get("IFCOPENINGELEMENT") ?? 0) >= 18);

  // Verify general roof member GUIDs and roles are exported in IFC4.
  for (member in rf.members) {
    final guid = IfcExporter.guidFor('archkit:${plan.building.id}:general-roof:${rf.roof.spec.id}:${member.id}');
    final pieceId = member.pieceId(rf.roof.spec.level, rf.id);
    Expect.that(membersJoined.contains("'" + guid + "'"));
    Expect.that(membersJoined.contains("'" + pieceId + "'"));
  }
  for (role in ["hip-rafter", "valley-rafter", "jack-rafter", "dormer-rafter", "dormer-cheek-stud"]) {
    Expect.that(roleMatches.exists(role), 'Missing expected roof member role "$role"');
  }

  // Deterministic export check (structural framing verified above; plain IFC re-export is byte-identical).
  Expect.equal(BuildingIfc.encode(live, frame, withFraming: false), plainIfc);
}
