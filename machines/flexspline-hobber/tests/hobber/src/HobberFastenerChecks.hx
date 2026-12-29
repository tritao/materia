/** The joint-derived fasteners of the hobber (BOM_PLAN F1): what the derivation finds and the screws by size. */
class HobberFastenerChecks {
  /** The derivation's findings, one line each, and then every joint. */
  public static function report(machine:FlexsplineHobber):Array<String> {
    final derivation = machine.derivedFasteners();
    if (derivation == null) throw "The hobber derived no fasteners";
    final lines:Array<String> = [];
    for (item in derivation.diagnostics.items) lines.push(item.code + " " + item.message);
    final sizes = Map<String, Int>();
    for (line in derivation.lines()) {
      sizes.set(line.item.description + " [" + line.item.partNumber + "]",
        line.quantity);
    }
    for (name => count in sizes) lines.push('line $count x $name');
    for (joint in derivation.joints)
      lines.push('joint ${joint.id}: ${joint.count} x ${joint.size}x${joint.length}${joint.nutted ? " bolt" : ""}, grip ${joint.grip}, engagement ${joint.engagement}, at ${[for (p in joint.worldHoles) "(" + p.x.roundTo(1) + ", " + p.y.roundTo(1) + ", " + p.z.roundTo(1) + ")"].join(" ")}');
    for (joint in derivation.dowels)
      lines.push('dowel ${joint.id}: ${joint.count} x ISO 8734 ${joint.size}x${joint.length} ${joint.fit}, engagement ${joint.engagementA}/${joint.engagementB}');
    for (slip in derivation.slips) lines.push("slip " + materia.machine.assembly.JointSlip.describe(slip));
    lines.push('totals: ${derivation.joints.length} joints, ${derivation.count()} screws, ${derivation.dowels.length} dowelled joints, ${derivation.dowelCount()} dowels');
    return lines;
  }
}
