import materia.arch.ServiceReview;
import materia.codes.pt.Rule.RuleResult;
import materia.codes.pt.Rule.RuleStatus;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

@:test function oneBedroomHouseIsComplete():Void {
  HouseFiles.ensureVirtualFs();
  final plan = FramingPipeline.loadFile("../examples/housing-t1.hxon", extensions: MepAuthoring.extensions()).unwrap();
  Expect.equal(plan.label, "Casa Pátio T1");
  Expect.equal([for (s in plan.levels[0].spaces) s.id].join(" "), "a1 a2 a3 a4 a5");
  Expect.equal(ServiceReview.clashes(plan).unwrap().length, 0);
  final frame = materia.framing.ResolvedFraming(plan.building);
  Expect.that(!materia.framing.ConnectionAudit(frame).findings.exists(f -> f.severity == "error"));
  Expect.that(!RuleResult.all(plan).unwrap().exists(r -> r.status == RuleStatus.Fail));
}

@:test function theTwoHousesShareTheirParts():Void {
  HouseFiles.ensureVirtualFs();
  // Resizing living room depth moves the rooms behind it via #a1.depth without clashes.
  final deeper = FramingPipeline.loadFile("../examples/housing-t1.hxon",
    extensions: MepAuthoring.extensions()).unwrap().setLength("a1", "depth",
    4500).unwrap();
  final bath = deeper.levels[0].spaces.find(s -> s.id == "a4") ?? throw Exception("Missing bathroom");
  Expect.equal(bath.y, 6000);
  Expect.equal(ServiceReview.clashes(deeper).unwrap().length, 0);

  // Updating the shared casa-patio-lgs.hxon kit propagates to both T1 and T2.
  final thickerKit = Embed.text("../../../arch/examples/kits/casa-patio-lgs.hxon")
    .replace('layer "Continuous insulation" #cb3 { face = "exterior" thickness = 80mm',
    'layer "Continuous insulation" #cb3 { face = "exterior" thickness = 100mm');
  final t1Thicker = FramingPipeline.loadWithImports(Embed.text("../../examples/housing-t1.hxon"), path -> switch path {
    case "../../arch/examples/kits/casa-patio-lgs.hxon": Ok(thickerKit);
    default: Err('Missing $path');
  }, extensions: MepAuthoring.extensions()).unwrap();
  final extWall = t1Thicker.building.storeys[0].walls.find(w -> w.assembly.id == "c2")
    ?? throw Exception("Missing exterior wall");
  Expect.that(extWall.assembly.layers.exists(l -> l.id == "cb3" && l.thickness == 100));
}
