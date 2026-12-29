import materia.arch.Plan;
import materia.bim.IfcExporter;
import materia.bim.geometry.LiveModel;
import materia.bim.ifc.BuildingIfc;
import materia.framing.GeneralRoofFraming.RoofMemberRole;
import materia.framing.ResolvedFraming;
import std.test.Expect;

function countEntities(data:String, kind:String):Int return data.split("=" + kind + "(").length - 1;

@:test function hipAndDormerGeneralRoofExportsAllMembersWithGuidsPieceIdsAndMeshes():Void {
  // 1. Shed dormer roof on a pitched gable: exercises main rafters, trimmers, headers, cheek/front/roof dormer framing.
  final dormerPlan =
    Plan.load('Building "Dormer IFC" #1 {
    level "Ground" #10 {
      elevation = 0mm height = 3000mm
      space "Hall" #a1 { use = "living" x = 0mm y = 0mm width = 10000mm depth = 8000mm }
    }
    roof "Gable" #r1 {
      level = "10" form = "gable" ridge = "x" pitch = 45 thickness = 250mm overhang = 300mm
      dormer "North dormer" #d1 { x = 5000mm y = 6200mm width = 1600mm depth = 1800mm height = 1100mm form = "shed" pitch = 15 }
    }
  }')
    .unwrap();
  Expect.equal(BuildingIfc.hasFraming(dormerPlan.building), true);

  final dormerFrame = ResolvedFraming(dormerPlan.building);
  Expect.equal(dormerFrame.generalRoofs.length, 1);
  final dormerRf = dormerFrame.generalRoofs[0];
  Expect.equal(dormerRf.dormers.length, 1);

  final dormerLive = LiveModel(dormerPlan.building);
  defer dormerLive.close();
  final dormerIfc = BuildingIfc.encode(dormerLive, dormerFrame);

  Expect.equal(countEntities(dormerIfc, "IFCMEMBER"), dormerRf.members.length);
  Expect.equal(countEntities(dormerIfc, "IFCELEMENTQUANTITY"), dormerRf.members.length);
  Expect.equal(dormerIfc.contains("IFCMATERIAL('Steel'"), true);
  // Closed triangulated B-rep meshes with deduplication across symmetric members.
  final dormerMeshes = countEntities(dormerIfc, "IFCTRIANGULATEDFACESET");
  Expect.that(dormerMeshes > 0 && dormerMeshes < dormerRf.members.length);
  Expect.equal(dormerIfc.contains(",$,.T.,("), true);

  for (member in dormerRf.members) {
    final guid =
      IfcExporter.guidFor('archkit:${dormerPlan.building.id}:general-roof:${dormerRf.roof.spec.id}:${member.id}');
    final pieceId = member.pieceId(dormerRf.roof.spec.level, dormerRf.id);
    Expect.equal(dormerIfc.contains("'" + guid + "'"), true);
    Expect.equal(dormerIfc.contains("'" + pieceId + "'"), true);
  }
  Expect.equal(dormerIfc.contains("'Role',$,IFCTEXT('dormer-rafter')"), true);
  Expect.equal(dormerIfc.contains("'Role',$,IFCTEXT('dormer-cheek-stud')"), true);
  Expect.equal(dormerIfc.contains("'Profile',$,IFCTEXT('" + dormerRf.preset.profile + "')"), true);

  // Re-exporting from the same LiveModel is byte-for-byte deterministic, and reopening preserves all member GUIDs/IDs.
  Expect.equal(BuildingIfc.encode(dormerLive), dormerIfc);
  final dormerReopened = LiveModel(dormerPlan.building);
  defer dormerReopened.close();
  final reopenedIfc = BuildingIfc.encode(dormerReopened);
  Expect.equal(countEntities(reopenedIfc, "IFCMEMBER"), dormerRf.members.length);
  for (member in dormerRf.members) {
    final guid =
      IfcExporter.guidFor('archkit:${dormerPlan.building.id}:general-roof:${dormerRf.roof.spec.id}:${member.id}');
    Expect.equal(reopenedIfc.contains("'" + guid + "'"), true);
  }
  final plainIfc = BuildingIfc.encode(dormerLive, withFraming: false);
  Expect.equal(countEntities(plainIfc, "IFCMEMBER"), 0);

  // 2. L-shaped hip/valley roof with ridge beams, hip rafters, valley rafter, eave tracks and clipped jack rafters.
  final valleyPlan =
    Plan.load('Building "L Valley IFC" #2 {
    level "Ground" #10 {
      elevation = 0mm height = 3000mm
      space "Main" #a1 { use = "living" x = 0mm y = 0mm width = 8000mm depth = 5000mm }
      space "Wing" #a2 { use = "work" x = 0mm y = 5000mm width = 4000mm depth = 4000mm }
    }
    roof "L Hip" #r1 { level = "10" form = "hip" ridge = "x" pitch = 30 thickness = 250mm overhang = 300mm }
  }')
    .unwrap();
  Expect.equal(BuildingIfc.hasFraming(valleyPlan.building), true);

  final valleyFrame = ResolvedFraming(valleyPlan.building);
  Expect.equal(valleyFrame.generalRoofs.length, 1);
  final valleyRf = valleyFrame.generalRoofs[0];
  Expect.that(valleyRf.membersByRole(ValleyRafter).length >= 1);
  Expect.that(valleyRf.membersByRole(HipRafter).length >= 4);

  final valleyLive = LiveModel(valleyPlan.building);
  defer valleyLive.close();
  final valleyIfc = BuildingIfc.encode(valleyLive, valleyFrame);

  Expect.equal(countEntities(valleyIfc, "IFCMEMBER"), valleyRf.members.length);
  for (member in valleyRf.members) {
    final guid =
      IfcExporter.guidFor('archkit:${valleyPlan.building.id}:general-roof:${valleyRf.roof.spec.id}:${member.id}');
    final pieceId = member.pieceId(valleyRf.roof.spec.level, valleyRf.id);
    Expect.equal(valleyIfc.contains("'" + guid + "'"), true);
    Expect.equal(valleyIfc.contains("'" + pieceId + "'"), true);
  }
  Expect.equal(valleyIfc.contains("'Role',$,IFCTEXT('hip-rafter')"), true);
  Expect.equal(valleyIfc.contains("'Role',$,IFCTEXT('valley-rafter')"), true);
  Expect.equal(valleyIfc.contains("'Role',$,IFCTEXT('jack-rafter')"), true);
  Expect.equal(valleyIfc.contains("'Role',$,IFCTEXT('ridge-beam')"), true);
}
