package materia.machine.component;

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
    })) {
      return true;
    }
    return switch [first, second] {
      case [PushIn(_), PushIn(_)]:
        (first == second);
      case [Thread(a), Thread(b)]:
        final aMale = a.endsWith("-M");
        final aFemale = a.endsWith("-F");
        final bMale = b.endsWith("-M");
        final bFemale = b.endsWith("-F");
        if ((aMale || aFemale) && (bMale || bFemale)) {
          final aBase = a.removeSuffix(aMale ? "-M" : "-F");
          final bBase = b.removeSuffix(bMale ? "-M" : "-F");
          aBase == bBase && ((aMale && bFemale) || (aFemale && bMale));
        } else {
          (first == second);
        }
      case [Plug(_, _), Plug(_, _)]:
        (first == second);
      case [Coupling(_, _), Coupling(_, _)]:
        (first == second);
      case _:
        false;
    };
  }
}
