package materia.codes.pt;

import materia.arch.BuildingSheetInput.SheetInput;
import materia.arch.BuildingSheetInput.ViewportInput;
import materia.arch.Plan;
import materia.arch.Sheets;
import materia.codes.pt.Rule.RuleResult;
import materia.codes.pt.SubmissionTexts.DraftDocument;
import materia.drawing.Sheet.TitleBlock;
import materia.drawing.Sheet;
import materia.drawing.SheetPdf;
import std.fs.Files;
import std.fs.Path;
#if !wasm
import std.fs.TempDir;
import std.process.Command;
#end

/** One piece the application needs, and how far the model takes it. */
struct SubmissionPiece {
  public final specialty:Specialty;
  public final name:String;
  public final state:String;
  public final note:String;
  public final responsible:String;
  public final source:String;
}

/**
  The working folder of a licence application for a new single-family house, by Portaria 320/2026/1. It holds drawings in
  PDF/A, drafts for each author and a list of what is missing. Nothing in it is signed.
 **/
class Submission {
  /** For the project team only. */
  static inline final internalFolder = "verificacao-interna";

  final plan:Plan;
  final details:SubmissionDetails;
  final rules:Array<RuleResult>;
  final words = Words();
  final texts:SubmissionTexts;

  public static function create(plan:Plan, details:SubmissionDetails):Result<Submission, String>
    return Ok(Submission(plan, details, try RuleResult.all(plan)));

  function new(plan:Plan, details:SubmissionDetails, rules:Array<RuleResult>) {
    this.plan = plan;
    this.details = details;
    this.rules = rules;
    words.add(plan.label, details.or("titulo", "Moradia unifamiliar"));
    texts = SubmissionTexts(plan, details, rules, words);
  }

  function sheetsOf(s:Specialty):Result<Array<SheetInput>, String> {
    final result:Array<SheetInput> = [];
    // Workshop drawings are for the factory, not the municipality.
    for (def in plan.binding.value.sheet) {
      if (def.discipline != "workshop"
        && (try Specialty.of(def.discipline)).key == s.key) {
        result.push(def);
      }
    }
    return Ok(result);
  }

  public function drawings(s:Specialty):Result<Array<Sheet>, String> {
    final pages:Array<Sheet> = [];
    for (def in try sheetsOf(s)) {
      final scales:Array<Int> = [];
      for (v in def.viewport) {
        if (v.scale > 1 && !scales.contains(v.scale)) scales.push(v.scale);
      }
      scales.sort((a, b) -> std.Comparison.compare(a, b));
      final block = TitleBlock([
        "Requerente: " + details.get("requerente"),
        "Local: " + details.get("local"),
        "Autor: " + details.get("autor." + s.key)
      ], [
        scales.length == 0 ? "Sem escala" : "Escala " + [for (n in scales) '1:$n'].join(", "),
        "Data: " + details.get("data")
      ]);
      for (line in block.left.concat(block.right)) words.add(line, line);
      final page = try Sheets.compose(plan, def.header.id ?? "", block);
      words.translate(page);
      pages.push(page);
    }
    return Ok(pages);
  }

  /** Drawing texts still in the language of the model. Known once the drawings have been made. */
  public function untranslated():Array<String> return words.missing;

  public function drafts():Result<Array<DraftDocument>, String> return texts.all();

  public function pieces():Result<Array<SubmissionPiece>, String> {
    final result:Array<SubmissionPiece> = [];
    for (line in Embed.text("../data/pieces.tsv").split("\n")) {
      if (line != "") {
        final cells = line.split("\t");
        final specialty = try Specialty.of(cells[0]);
        final state = switch cells[4] {
          case "missing": "Em falta";
          case "absent": "Não se aplica";
          case "plan", "elevation", "section", "detail", "drawings": try drawn(specialty, cells[4], cells[5]);
          default: "Rascunho por completar e assinar";
        }
        result.push(SubmissionPiece(specialty, cells[1], state, cells[5], cells[2], cells[3]));
      }
    }
    return Ok(result);
  }

  function drawn(s:Specialty, kind:String, note:String):Result<String, String> {
    final views = [for (def in try sheetsOf(s)) for (v in def.viewport) if (kind == "drawings" || kindOf(v) == kind) v];
    if (views.length == 0) return Ok("Em falta");
    if ((switch kind {
      case "plan" | "elevation" | "section": true;
      default: false;
    })) {
      final wrong = views.find(v -> v.scale != 50 && v.scale != 100);
      if (wrong != null) return Ok('Corrigir a escala 1:${wrong.scale}');
    }
    if (note != "") return Ok("Desenho incompleto");
    return Ok(details.titled(s.key) ? "Falta assinar" : "Falta preencher a legenda e assinar");
  }

  function kindOf(v:ViewportInput):String {
    final input = plan.binding.value;
    if (plan.levels.exists(l -> l.id == v.view)) return "plan";
    if (input.elevation.exists(e -> e.header.id == v.view)) return "elevation";
    // Sections larger than 1:50 are details.
    if (input.section.exists(e -> e.header.id == v.view)) return v.scale < 50 ? "detail" : "section";
    return "";
  }

  static function row(cells:Array<String>):String return "\t" + cells.join("\t");

  public function checklist():Result<String, String> {
    final lines = [
      "# Lista de verificação do pedido",
      "Documento interno. Não entregar na câmara municipal.",
      'Segue a ${Rule.LegalText.licensing.title}, de ${Rule.LegalText.licensing.edition}, para licença de uma moradia nova. '
        + "O município pode pedir mais elementos, e o coordenador pode justificar por escrito a falta de algum.",
      "Antes de entregar: exportar cada peça escrita para PDF/A em A4, assinar com assinatura digital qualificada e paginar "
        + "o índice.",
      "## Peças",
      row(["Pasta", "Peça", "Estado", "O que falta", "Quem", "Base"])
    ];
    for (p in try pieces())
      lines.push(row([p.specialty.folder, p.name, p.state, p.note, p.responsible, p.source]));
    lines.push("## Regras por resolver");
    final open = rules.filter(r -> r.status != Pass);
    lines.push('${rules.length - open.length} de ${rules.length} verificações cumprem. As restantes:');
    if (open.length > 0) lines.push(row(["Resultado", "Regra", "Elemento", "Encontrado", "Exigido", "Base"]));
    for (r in open)
      lines.push(row([r.status, r.rule, texts.subject(r), r.found, r.required, '${r.law.title}, ${r.article}']));
    final missing = untranslated();
    if (missing.length > 0) {
      lines.push("## Textos dos desenhos por traduzir");
      lines.push(missing.join("; "));
    }
    return Ok(lines.join("\n") + "\n");
  }

  /** Writes to a new folder, so that a second export never replaces a draft somebody has completed. */
  public function write(directory:String):Result<String, String> {
    final out = Path.of(directory);
    if (Files.metadata(out).isOk()) return Err('$directory exists already. Choose a new folder');
    final documents = try drafts();
    final index = [
      "# Índice",
      'Requerente: ${details.get("requerente")}',
      'Local: ${details.get("local")}',
      row(["Pasta", "Documento", "Páginas"])
    ];
    var count = 0;
    for (s in Specialty.all) {
      final folder = out.join(s.folder);
      try Files.createDirectory(folder).mapErr(e -> 'Cannot create ${s.folder}: ${e.describe()}');
      for (d in documents) {
        if (d.specialty.key == s.key) index.push(row([s.folder, d.name, ""]));
      }
      final pages = try drawings(s);
      if (pages.length == 0) continue;
      final name = s.folder + "-desenhos.pdf";
      try SheetPdf.write(pages, folder.join(name).toString());
      index.push(row([s.folder, name, '${pages.length}']));
      count += pages.length;
    }
    final inside = out.join(internalFolder);
    try Files.createDirectory(inside).mapErr(e -> 'Cannot create $internalFolder: ${e.describe()}');
    try Files.writeAtomicText(inside.join("verificacoes.csv"), RuleResult.csv(rules)).mapErr(e -> e.describe());
    final files = [for (d in documents) {path: out.join(d.specialty.folder).join(d.name + ".docx"), text: d.text}];
    files.push({path: out.join("indice.docx"), text: index.join("\n") + "\n"});
    // Last, once the drawings have shown which words are missing.
    files.push({path: inside.join("lista-de-verificacao.docx"), text: try checklist()});
    try word(files);
    return Ok('$count sheets and ${files.length} drafts in $directory');
  }

  static function word(files:Array<{path:Path, text:String}>):Result<Void, String> {
    #if wasm
    return Err("Draft DOCX export needs uv on PATH and is not available on Wasm; use the desktop editor");
    #else
    final dir = switch TempDir.create("materia-submission-") {
      case Ok(value): value;
      case Err(e): return Err('Cannot create a working directory: $e');
    }
    defer dir.dispose();
    final script = dir.path.join("write_documents.py");
    try Files.writeText(script, Embed.text("../tools/write_documents.py")).mapErr(e -> e.describe());
    final args = ["run", "--no-project", "--script", script.toString()];
    for (i in 0...files.length) {
      final source = dir.path.join('draft-$i.txt');
      try Files.writeText(source, files[i].text).mapErr(e -> e.describe());
      args.push(source.toString());
      args.push(files[i].path.toString());
    }
    return switch Command("uv").args(args).directory(dir.path).output(60) {
      case Err(e): Err('The drafts need uv on PATH: $e');
      case Ok(process): process.succeeded() ? Ok() : Err("Cannot write the drafts: " + process.stderrText().trim());
    }
    #end
  }
}
