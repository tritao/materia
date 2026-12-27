package codes.pt;

import archkit.BoardSchedule;
import archkit.Plan;
import archkit.ServiceLayout;
import codes.pt.Rule.RuleResult;
import std.text.TextCursor;

/** One written piece. A line that starts with a tab is a table row, and the first row of a table is its heading. */
struct DraftDocument {
  public final specialty:Specialty;
  public final name:String;
  public final text:String;
}

/** First drafts of the reports and responsibility statements. Their authors correct, complete and sign them. */
class SubmissionTexts {
  static inline final blank = "____________";

  final plan:Plan;
  final details:SubmissionDetails;
  final rules:Array<RuleResult>;
  final words:Words;

  public function new(plan:Plan, details:SubmissionDetails, rules:Array<RuleResult>, words:Words) {
    this.plan = plan;
    this.details = details;
    this.rules = rules;
    this.words = words;
  }

  public function all():Result<Array<DraftDocument>, String> {
    final result:Array<DraftDocument> = [];
    for (s in Specialty.all) {
      if (s.key == "general") {
        result.push(new DraftDocument(s, "termo-coordenador", coordinator()));
        continue;
      }
      result.push(new DraftDocument(s, "termo-de-responsabilidade", statement(s)));
      final body = switch s.key {
        case "architecture": architecture();
        case "electrical": try electrical();
        case "water": try water();
        case "rainwater": rainwater();
        case "telecom": try telecom();
        default: continue;
      }
      result.push(new DraftDocument(s, "memoria-descritiva", report(s, body)));
    }
    return Ok(result);
  }

  static function row(cells:Array<String>):String return "\t" + cells.join("\t");

  function work():String return details.or("obra", "construção de uma moradia unifamiliar");
  function request():String return details.or("pedido", "licenciamento");

  function report(s:Specialty, body:Array<String>):String {
    final lines = [
      '# Memória descritiva do projeto de ${s.label}',
      "RASCUNHO. O autor do projeto corrige, completa e assina.",
      'Requerente: ${details.get("requerente")}',
      'Obra: ${work()}',
      'Local: ${details.get("local")}',
      'Autor: ${details.get("autor." + s.key)}'
    ].concat(body);
    final own = rules.filter(r -> owner(r) == s.key);
    if (own.length > 0) {
      lines.push("## Verificações feitas sobre o modelo");
      lines.push("Não substituem os cálculos nem a verificação de toda a legislação.");
      lines.push(row(["Regra", "Elemento", "Encontrado", "Exigido", "Resultado", "Base"]));
      for (r in own)
        lines.push(row([r.rule, subject(r), r.found, r.required, r.status, '${r.law.title}, ${r.article}']));
    }
    lines.push('Data: ${details.get("data")}');
    lines.push('Assinatura digital qualificada: $blank');
    return lines.join("\n") + "\n";
  }

  static function owner(r:RuleResult):String
    return r.law.title == Rule.LegalText.rtiebt.title ? "electrical" : r.law.title == Rule.LegalText.ited.title
      ? "telecom" : "architecture";

  /** Circuits carry their code before their name. */
  internal function subject(r:RuleResult):String {
    if (owner(r) != "electrical") return words.text(r.subject);
    final cursor = new TextCursor(r.subject);
    for (_ in 0...3) {
      if (cursor.advance() < 0) break;
    }
    final split = cursor.index();
    return r.subject.slice(r.subject.startIndex(), split) + words.text(r.subject.slice(split));
  }

  function architecture():Array<String> {
    final lines = [
      "## Área objeto do pedido e contexto",
      'Terreno, confrontações, servidões e enquadramento urbano: $blank',
      "## Enquadramento nos planos territoriais",
      'Plano diretor municipal, classe de solo, condicionantes e índices: $blank',
      "## Programa"
    ];
    final bedrooms = [for (level in plan.levels) for (room in level.spaces) if (room.use == "bedroom") room].length;
    lines.push('Moradia unifamiliar T$bedrooms com ${plan.levels.length} ${plan.levels.length == 1 ? "piso" : "pisos"}.');
    lines.push(row(["Compartimento", "Uso", "Área útil (m²)"]));
    for (level in plan.levels) {
      for (room in level.spaces) {
        lines.push(row([
          words.text(room.label),
          words.text(room.use),
          RuleResult.number(plan.roomMeasure(level, room).areaM2, 2)
        ]));
      }
    }
    lines.push(row(["Total", "", RuleResult.number(plan.usableAreaM2(), 2)]));
    lines.push("## Solução construtiva");
    lines.push("Estrutura e fundações: conforme o projeto de estabilidade.");
    lines.push("Camadas de cada elemento:");
    lines.push(row(["Elemento", "Camadas e espessuras"]));
    final seen:Map<String, Bool> = [];
    function element(name:String, assembly:Null<bimkit.core.Assembly>):Void {
      if (assembly == null || seen.exists(name + assembly.id)) return;
      seen.set(name + assembly.id, true);
      final layers = [for (l in assembly.layers)
        '${words.text(l.definition?.name ?? l.material)} ${RuleResult.number(l.thickness, 1)} mm'];
      if (layers.length > 0) lines.push(row([name, layers.join(", ")]));
    }
    for (level in plan.levels) {
      for (w in level.walls) {
        if (!w.independent())
          element(w.neighbor == "" ? "Parede exterior" : "Parede interior", w.assembly);
      }
    }
    for (parts in plan.building.floorFinishes) {
      for (p in parts) element("Pavimento", p.assembly);
    }
    for (parts in plan.building.roomCeilings) {
      for (p in parts) element("Teto", p.assembly);
    }
    lines.push('Cobertura, cores e materiais das fachadas: ver alçados e cortes. $blank');
    lines.push("## Ligação às redes públicas");
    lines.push('Água, esgotos, eletricidade e telecomunicações: $blank');
    lines.push("## Acessibilidade");
    lines.push("A tabela seguinte compara as portas, o corredor e as zonas de rotação com o DL 163/2006.");
    return lines;
  }

  function electrical():Result<Array<String>, String> {
    final lines = [
      "## Alimentação",
      'Monofásica, 230 V. Potência a contratar, ramal, contador e terra de proteção: $blank',
      "## Circuitos"
    ];
    final board = try BoardSchedule.resolve(plan);
    if (board == null) return Ok(lines);
    lines.push(row([
      "Circuito",
      "Nome",
      "Pontos",
      "Disjuntor (A)",
      "Cabo (mm²)",
      "Mais longe (m)",
      "Queda de tensão (%)"
    ]));
    for (c in board.circuits) {
      lines.push(row([
        c.code,
        words.text(c.label),
        '${c.points}',
        '${c.type.breaker}',
        RuleResult.number(c.type.cable, 1),
        RuleResult.number(c.farthest, 1),
        RuleResult.number(c.drop(), 1)
      ]));
    }
    lines.push('Proteção diferencial, curtos-circuitos, seletividade e esquema unifilar: $blank');
    return Ok(lines);
  }

  function pipes(systems:Array<String>):Result<Array<String>, String> {
    final names:Map<String, String> = [
      "cold" => "Água fria",
      "hot" => "Água quente",
      "waste" => "Esgoto",
      "extract" => "Extração de ar",
      "telecom" => "Telecomunicações"
    ];
    final lines = ["## Redes", row(["Rede", "Diâmetro (mm)", "Comprimento (m)"])];
    final routes = try ServiceLayout.resolve(plan);
    for (system in systems) {
      final lengths:Map<Int, Float> = [];
      for (s in routes) {
        if (s.system == system) lengths.set(s.diameter, (lengths.get(s.diameter) ?? 0) + s.length());
      }
      final sizes = [for (d in lengths.keys()) d];
      sizes.sort((a, b) -> std.Comparison.compare(a, b));
      for (d in sizes)
        lines.push(row([names.get(system) ?? system, '$d', RuleResult.number((lengths.get(d) ?? 0) / 1000, 1)]));
    }
    return Ok(lines);
  }

  function water():Result<Array<String>, String> {
    final lines = try pipes(["cold", "hot", "waste", "extract"]);
    lines.push('Caudais, pressões, perdas de carga, ventilação e ligação às redes públicas: $blank');
    return Ok(lines);
  }

  function telecom():Result<Array<String>, String> {
    final lines = try pipes(["telecom"]);
    lines.push('Coordenadas do local, materiais, medições, atenuações e níveis de sinal, terras: $blank');
    return Ok(lines);
  }

  function rainwater():Array<String> {
    final rain = Rainfall.regionA();
    return [
      "## Bases de cálculo",
      'Região pluviométrica A, período de retorno de 5 anos e 5 minutos: ${RuleResult.number(rain.intensity, 2)} mm/h, '
        + "pelo Decreto Regulamentar 23/95.",
      'Altura de água nas caleiras até ${RuleResult.number(rain.fill * 100, 0)} % da secção, pelo artigo 227.',
      'Cálculo de caleiras, tubos de queda e coletores, e destino final: $blank'
    ];
  }

  function policy(subject:String):String
    return 'Declara ainda, para efeitos do n.º 1 do artigo 24.º da Lei n.º 31/2009, de 3 de julho, na sua redação atual, '
      + 'que o seguro de responsabilidade civil extracontratual com a Apólice n.º $blank, cujo tomador é $blank, '
      + 'abrange $subject, de acordo com a estimativa de custo total da obra, cujo valor é de $blank.';

  function signer(key:String):String
    return '${details.get(key)}, com domicílio em $blank, contribuinte n.º $blank, inscrito na $blank sob o n.º $blank';

  function scope():String
    return 'relativo à obra de ${work()}, localizada em ${details.get("local")}, cujo ${request()} foi '
      + '${request() == "comunicação prévia" ? "apresentado" : "requerido"} por ${details.get("requerente")}, com morada em '
      + details.get("morada");

  static inline final law =
    "para efeitos do disposto no n.º 1 do artigo 10.º do Decreto-Lei n.º 555/99, de 16 de dezembro, na sua redação atual";

  function closing():Array<String>
    return [
      'Data: ${details.get("data")}',
      'Assinatura digital qualificada: $blank',
      'Código de verificação das competências profissionais: $blank',
      "Texto da Portaria n.º 320/2026/1, anexo VII. Confirmar a redação em vigor antes de assinar."
    ];

  function statement(s:Specialty):String {
    final lines = ['# Termo de responsabilidade do autor do projeto de ${s.label}', "RASCUNHO, por assinar."];
    final author = signer("autor." + s.key);
    if (s.key == "architecture") {
      lines.push('$author, declara, $law, que o projeto de ${s.label}, de que é autor, ${scope()}, observa as normas legais '
        + "e regulamentares aplicáveis à pretensão.");
      lines.push(policy("a elaboração e subscrição do presente projeto"));
      lines.push("Anexo: quadro de verificação da conformidade do enquadramento legal, regulamentar e urbanístico.");
    } else {
      lines.push('$author, declara, $law, que o projeto de ${s.label}, de que é autor, ${scope()}:');
      lines.push('Observa as normas legais e regulamentares aplicáveis, com exceção de $blank;');
      lines.push("Está conforme com os planos municipais ou intermunicipais de ordenamento do território aplicáveis à "
        + 'pretensão, nos termos do disposto no n.º 2 do artigo 10.º do RJUE, bem como com $blank.');
      lines.push(policy("a elaboração e subscrição do presente projeto"));
    }
    return lines.concat(closing()).join("\n") + "\n";
  }

  function coordinator():String
    return [
      "# Termo de responsabilidade do coordenador de projetos",
      "RASCUNHO, por assinar.",
      '${signer("coordenador")}, na qualidade de coordenador, ${scope()}, declara, $law, a compatibilidade entre os '
        + "diversos projetos e as condições necessárias para o cumprimento das disposições legais e regulamentares "
        + "aplicáveis a cada especialidade e a respeitar por cada autor de projeto.",
      policy("a coordenação dos presentes projetos")
    ].concat(closing()).join("\n") + "\n";
}
