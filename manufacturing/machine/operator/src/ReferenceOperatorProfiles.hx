package materia.machine.operator;

/** Operator profiles for the planned machines. The arm uses its own teach pendant, so it has none here. */
class ReferenceOperatorProfiles {
  static function axes(pairs:Array<Array<String>>):Array<OperatorAxis> return [for (p in pairs) OperatorAxis(p[0],
    p[1])];

  public static function drillTap():OperatorProfile return OperatorProfile("drill-tap", {
    axes: axes([["x", "X"], ["y", "Y"], ["z", "Z"], ["a", "A"], ["spindle", "Spindle"]]),
    pendantAxes: ["x", "y", "z", "a", "spindle", null, null, null, null, null, null],
    keys: [OperatorKey(DoorToggle, "Door"), OperatorKey(SpindleJog, "Spin"), OperatorKey(Mist, "MQL")],
    modes: [Auto, Mdi, Jog],
    hasSpindle: true,
    hasDoor: true,
    jogRules: []
  });

  public static function hobber():OperatorProfile return OperatorProfile("hobber", {
    axes: axes([["c", "C table"], ["b", "B hob"], ["x", "X"], ["y", "Y"], ["z", "Z"], ["a", "A"]]),
    pendantAxes: ["x", "y", "z", "a", "b", "c", null, null, null, null, null],
    keys: [OperatorKey(DoorToggle, "Door"), OperatorKey(SpindleJog, "Hob"), OperatorKey(WorkLight, "Light")],
    modes: [Auto, Mdi, Jog],
    hasSpindle: true,
    hasDoor: true,
    jogRules: [JogRule("b", GearboxEngaged, "Gearbox engaged"), JogRule("c", GearboxEngaged, "Gearbox engaged")]
  });
}
