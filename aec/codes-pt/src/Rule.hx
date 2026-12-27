package codes.pt;

enum abstract RuleStatus(String) to String {
  final Pass = "CUMPRE";
  final Fail = "NÃO CUMPRE";
  /** The model cannot settle it. The designer decides. */
  final Review = "A VERIFICAR";
}

/** A law or technical manual, in the edition the checks were written from. */
struct LegalText {
  public final title:String;
  public final edition:String;

  public static final rtiebt = new LegalText("RTIEBT, Portaria 949-A/2006", "11/09/2006");
  public static final ited = new LegalText("Manual ITED", "4.ª edição");
  public static final water = new LegalText("Decreto Regulamentar 23/95", "23/08/1995");
  public static final access = new LegalText("Normas técnicas de acessibilidade, DL 163/2006",
    "08/08/2006, alterado pelo DL 10/2024");
  /** The limits come from a secondary source, so whoever signs must compare them with the official text. */
  public static final rgeu = new LegalText("RGEU, DL 38382/1951",
    "DL 650/75 e DL 10/2024, valores por confirmar no texto oficial");
  public static final licensing = new LegalText("Portaria 320/2026/1", "31/07/2026");
}

/** One comparison of the model with a limit. The texts are Portuguese because Portuguese designers read them. */
struct RuleResult {
  public final rule:String;
  public final subject:String;
  public final found:String;
  public final required:String;
  public final status:RuleStatus;
  public final law:LegalText;
  public final article:String;

  /** Everything the model can check. The designer who signs still answers for the whole of each law. */
  public static function all(plan:archkit.Plan):Result<Array<RuleResult>, String>
    return Ok(RoomRules.check(plan).concat(try ServiceRules.check(plan)));

  public static function csv(results:Array<RuleResult>):String {
    final rows = ["regra,elemento,encontrado,exigido,resultado,diploma,edicao,artigo"];
    for (r in results) {
      rows.push([for (v in [r.rule, r.subject, r.found, r.required, r.status, r.law.title, r.law.edition, r.article])
        archkit.QuantityExport.field(v)].join(","));
    }
    return rows.join("\r\n") + "\r\n";
  }

  /** Decimal comma, with no more digits than asked. */
  internal static function number(value:Float, digits:Int):String {
    final unit = Math.pow(10, digits);
    return '${Math.fround(value * unit) / unit}'.replace(".", ",");
  }
}
