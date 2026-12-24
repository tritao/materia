package codes.pt;

/** One project of a licence application, with its own author and folder. */
struct Specialty {
  /** The `discipline` of its sheets. */
  public final key:String;
  public final folder:String;
  /** Completes "projeto de". */
  public final label:String;

  public static final all = [
    new Specialty("general", "00-geral", "coordenação"),
    new Specialty("architecture", "01-arquitetura", "arquitetura"),
    new Specialty("structure", "02-estabilidade", "estabilidade"),
    new Specialty("electrical", "03-instalacoes-eletricas", "instalações elétricas"),
    new Specialty("water", "04-aguas-e-esgotos", "redes prediais de água e esgotos"),
    new Specialty("rainwater", "05-aguas-pluviais", "águas pluviais"),
    new Specialty("landscape", "06-arranjos-exteriores", "arranjos exteriores"),
    new Specialty("telecom", "07-telecomunicacoes", "infraestruturas de telecomunicações"),
    new Specialty("thermal", "08-comportamento-termico", "comportamento térmico"),
    new Specialty("fire", "09-seguranca-contra-incendios", "segurança contra incêndios"),
    new Specialty("acoustic", "10-condicionamento-acustico", "condicionamento acústico"),
    new Specialty("hvac", "11-avac", "aquecimento, ventilação e ar condicionado")
  ];

  public static function find(key:String):Null<Specialty> return all.find(s -> s.key == key);

  /** The project a sheet belongs to. A sheet that names none is architecture. */
  public static function of(discipline:String):Result<Specialty, String> {
    final key = discipline == "" ? "architecture" : discipline;
    final found = find(key);
    return found == null ? Err('Unknown sheet discipline "$key"') : Ok(found);
  }
}
