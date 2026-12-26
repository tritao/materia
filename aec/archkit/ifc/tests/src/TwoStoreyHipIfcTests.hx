import bimkit.IfcExporter;
import bimkit.geometry.LiveModel;
import framingkit.GeneralRoofFraming.RoofMemberRole;
import framingkit.ResolvedFraming;
import framingkit.authoring.FramingPipeline;
import framingkit.geometry.GeneralRoofGeometry;
import std.test.Expect;

final twoStoreyHipPath = "../../../framingkit/examples/housing-two-storey-hip.hxon";

function countEntities(data:String, kind:String):Int return data.split("=" + kind + "(").length - 1;

@:test function twoStoreyHipGeneralRoofSolidsAndSolidClashes():Void {
  final plan = FramingPipeline.loadFile(twoStoreyHipPath).unwrap();
  final frame = new ResolvedFraming(plan.building);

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
  final plan = FramingPipeline.loadFile(twoStoreyHipPath).unwrap();
  final frame = new ResolvedFraming(plan.building);
  final rf = frame.generalRoofs[0];

  final live = new LiveModel(plan.building);
  defer live.close();
  final plainIfc = BuildingIfc.encode(live, frame, withFraming: false);
  final ifc = BuildingIfc.encode(live, frame, withFraming: true);
  Expect.that(plainIfc.byteLength() > 0);
  Expect.that(ifc.byteLength() > plainIfc.byteLength());
  Expect.equal(countEntities(plainIfc, "IFCMEMBER"), 0);

  Expect.equal(countEntities(ifc, "IFCBUILDINGSTOREY"), 2);
  Expect.that(countEntities(ifc, "IFCWALL") >= 16);
  Expect.that(countEntities(ifc, "IFCSLAB") >= 2);
  Expect.that(countEntities(ifc, "IFCSTAIR") >= 1);
  Expect.that(countEntities(ifc, "IFCROOF") >= 1);
  Expect.that(countEntities(ifc, "IFCMEMBER") >= rf.members.length);
  Expect.that(countEntities(ifc, "IFCWINDOW") >= 10);
  Expect.that(countEntities(ifc, "IFCDOOR") >= 8);
  Expect.that(countEntities(ifc, "IFCOPENINGELEMENT") >= 18);

  // Verify general roof member GUIDs and roles are exported in IFC4.
  for (member in rf.members) {
    final guid = IfcExporter.guidFor('archkit:${plan.building.id}:general-roof:${rf.roof.spec.id}:${member.id}');
    final pieceId = member.pieceId(rf.roof.spec.level, rf.id);
    Expect.that(ifc.contains("'" + guid + "'"));
    Expect.that(ifc.contains("'" + pieceId + "'"));
  }
  Expect.that(ifc.contains("'Role',$,IFCTEXT('hip-rafter')"));
  Expect.that(ifc.contains("'Role',$,IFCTEXT('valley-rafter')"));
  Expect.that(ifc.contains("'Role',$,IFCTEXT('jack-rafter')"));
  Expect.that(ifc.contains("'Role',$,IFCTEXT('dormer-rafter')"));
  Expect.that(ifc.contains("'Role',$,IFCTEXT('dormer-cheek-stud')"));

  // Deterministic export check (structural framing verified above; plain IFC re-export is byte-identical).
  Expect.equal(BuildingIfc.encode(live, frame, withFraming: false), plainIfc);
}
