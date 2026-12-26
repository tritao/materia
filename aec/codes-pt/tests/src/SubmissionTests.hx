import archkit.Plan;
import codes.pt.Specialty;
import codes.pt.Submission;
import codes.pt.SubmissionDetails;
import projectkit.authoring.DocumentVariant;
import std.test.Expect;

final submitted = Embed.text("../../../framingkit/examples/housing-t2-m3.hxon");

function submission(text:String, details:String):Submission
  return Submission.create(Plan.load(text).unwrap(), SubmissionDetails.parse(details).unwrap()).unwrap();

function state(pack:Submission, folder:String, name:String):String {
  final piece = pack.pieces().unwrap().find(p -> p.specialty.folder == folder && p.name.startsWith(name));
  return piece == null ? "" : piece.state;
}

@:test function detailsRejectMistakes():Void {
  final details = SubmissionDetails.parse("# plot\nlocal = Pataias\nautor.water = A. Autor\nmorada =\n").unwrap();
  Expect.equal(details.get("local"), "Pataias");
  Expect.equal(details.get("autor.water"), "A. Autor");
  Expect.that(details.get("morada").startsWith("___"));
  for (wrong in ["local Pataias", "locale = Pataias", "autor.roof = A", "local = A\nlocal = B"])
    Expect.that(!SubmissionDetails.parse(wrong).isOk());
}

@:test function drawingsAreInPortuguese():Void {
  final pack = submission(submitted, "");
  var sheets = 0;
  for (s in Specialty.all) sheets += pack.drawings(s).unwrap().length;
  Expect.equal(sheets, Plan.load(submitted).unwrap().binding.value.sheet.length);
  pack.checklist().unwrap();
  Expect.equal(pack.untranslated().join("; "), "");
  final change = Embed.text("../../../framingkit/examples/housing-t3.hxon");
  final larger = submission(DocumentVariant.compose(change, submitted).unwrap(), "");
  for (s in Specialty.all) larger.drawings(s).unwrap();
  larger.checklist().unwrap();
  Expect.equal(larger.untranslated().join("; "), "");
}

@:test function draftsKeepBlanksAndNames():Void {
  final empty = submission(submitted, "").drafts().unwrap();
  Expect.that(!empty.exists(d -> !d.text.contains("____") || !d.text.contains("RASCUNHO")));
  final drafts = submission(submitted, "requerente = R. Exemplo\nautor.telecom = T. Exemplo").drafts().unwrap();
  final telecom = drafts.filter(d -> d.specialty.key == "telecom");
  Expect.equal(telecom.length, 2);
  Expect.that(!telecom.exists(d -> !d.text.contains("T. Exemplo") || !d.text.contains("R. Exemplo")));
}

@:test function checklistFollowsTheModel():Void {
  final pack = submission(submitted, "");
  Expect.equal(state(pack, "01-arquitetura", "Plantas"), "Falta preencher a legenda e assinar");
  Expect.equal(state(pack, "02-estabilidade", "Projeto"), "Em falta");
  final titled = "requerente = R\nlocal = L\ndata = D\nautor.architecture = A";
  Expect.equal(state(submission(submitted, titled), "01-arquitetura", "Plantas"), "Falta assinar");
  // The law takes 1:50 or 1:100.
  final scaled = submitted.replace('view = "f5"\n      scale = 100', 'view = "f5"\n      scale = 90');
  Expect.that(scaled != submitted);
  Expect.equal(state(submission(scaled, ""), "01-arquitetura", "Alçados"), "Corrigir a escala 1:90");
  final factory = submitted.replace('discipline = "rainwater"', 'discipline = "workshop"');
  Expect.equal(state(submission(factory, ""), "05-aguas-pluviais", "Peças desenhadas"), "Em falta");
  final wrong = submitted.replace('discipline = "telecom"', 'discipline = "phones"');
  Expect.that(!submission(wrong, "").pieces().isOk());
}
