package materia.codes.pt;

import std.collections.ReadonlyArray;

/** One project of a licence application, with its own author and folder. */
struct Specialty {
  /** The `discipline` of its sheets. */
  public final key:String;
  public final folder:String;
  /** Completes "projeto de". */
  public final label:String;

  public static final all:ReadonlyArray<Specialty> = [
    Specialty("general", "00-geral", "coordenação"),
    Specialty("architecture", "01-arquitetura", "arquitetura"),
    Specialty("structure", "02-estabilidade", "estabilidade"),
    Specialty("electrical", "03-instalacoes-eletricas", "instalações elétricas"),
    Specialty("water", "04-aguas-e-esgotos", "redes prediais de água e esgotos"),
    Specialty("rainwater", "05-aguas-pluviais", "águas pluviais"),
    Specialty("landscape", "06-arranjos-exteriores", "arranjos exteriores"),
    Specialty("telecom", "07-telecomunicacoes", "infraestruturas de telecomunicações"),
    Specialty("thermal", "08-comportamento-termico", "comportamento térmico"),
    Specialty("fire", "09-seguranca-contra-incendios", "segurança contra incêndios"),
    Specialty("acoustic", "10-condicionamento-acustico", "condicionamento acústico"),
    Specialty("hvac", "11-avac", "aquecimento, ventilação e ar condicionado")
  ];

  public static function find(key:String):Null<Specialty> return all.find(s -> s.key == key);

  /** The project a sheet belongs to. A sheet that names none is architecture. */
  public static function of(discipline:String):Result<Specialty, String> {
    final key = discipline == "" ? "architecture" : discipline;
    final found = find(key);
    return found == null ? Err('Unknown sheet discipline "$key"') : Ok(found);
  }
}
