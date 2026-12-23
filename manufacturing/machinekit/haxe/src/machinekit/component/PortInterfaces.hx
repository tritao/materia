package machinekit.component;


/** Service-port mating rules. Thread designations with -M/-F include sex;
 * designations without a suffix match exactly. */
class PortInterfaces {
  public static function compatible(first:PortInterface, second:PortInterface):Bool {
    if ((switch (first) {
      case Unspecified: true;
      default: false;
    }) || (switch (second) {
      case Unspecified: true;
      default: false;
    })) return true;
    return switch [first, second] {
      case [PushIn(_), PushIn(_)]:
        (first == second);
      case [Thread(a), Thread(b)]:
        var aMale = a.endsWith("-M"), aFemale = a.endsWith("-F");
        var bMale = b.endsWith("-M"), bFemale = b.endsWith("-F");
        if ((aMale || aFemale) && (bMale || bFemale)) a.substr(0,
          a.length - 2) == b.substr(0, b.length - 2) && ((aMale && bFemale) || (aFemale && bMale));
        else (first == second);
      case [Plug(_, _), Plug(_, _)]:
        (first == second);
      case [Coupling(_, _), Coupling(_, _)]:
        (first == second);
      case _:
        false;
    };
  }
}
