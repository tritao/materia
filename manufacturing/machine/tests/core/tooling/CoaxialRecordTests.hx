import materia.machine.design.DesignRequirement;
import materia.machine.design.DesignRequirements;

class CoaxialRecordTests {
  public static function main():Void {
    final original = Coaxial("rail-seat", {member: "screw", feature: "head"}, {member: "steel", feature: "mount1"},
      1e-6);
    final nested = DesignRequirements.copy(original, value -> "machine/" + value);
    switch nested {
      case Coaxial(id, first, second, tolerance):
        if (id != "machine/rail-seat" || first.member != "machine/screw"
          || second.member != "machine/steel" || first.feature != "head" || second.feature != "mount1"
          || tolerance != 1e-6) {
          throw "Portable coaxial references were not qualified exactly";
        }
      default:
        throw "Coaxial requirement changed kind";
    }
    if (DesignRequirements.id(original) != "rail-seat"
      || DesignRequirements.id(nested) != "machine/rail-seat") {
      throw "Coaxial requirement identity changed";
    }
    println("CoaxialRecordTests: 2 assertions passed");
  }
}
