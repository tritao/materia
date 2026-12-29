package materia.machine.milling;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.MachineComponent;
import materia.machine.standard.FlatWasher;
import materia.machine.standard.SocketHeadCapScrew;
import materia.machine.structural.SlideInSlotNut;
/** Supplier workholding on a manual zero-point plate. Pneumatic AR155-I is the mill default; CV15075 remains available. */
class ZppWorkholding extends MachineAssembly {
  public static inline final ADAPTER:Float = 20;
  public static inline final PLATE:Float = 30;
  public static inline final PNEUMATIC_SEAT:Float = 126;
  public static inline final RELEASE_CLEARANCE:Float =
    2; // per jaw, packaging preview assumption; not a rated pneumatic stroke
  public static inline final PARALLELS:Float = 12;
  public final seat:AssemblyFrame;
  final zero:Map<String, AssemblyFrame> = [];
  public function new(stockWidth:Float = 60, stockDepth:Float = 60, public final pneumatic:Bool = true) {
    super();
    if (!Math.isFinite(stockWidth + stockDepth)
      || stockWidth <= 0 || stockDepth <= 0) {
      throw "Workholding requires finite positive blank dimensions";
    }
    if (pneumatic) {
      if (stockWidth > 130 || stockDepth < 59.5 || stockDepth
        > 61.5) {
        throw "The reviewed AR155-I hard-jaw preset accepts 59.5–61.5 mm blanks; other sizes require a reviewed jaw setup";
      }
    } else if (stockWidth < 50 || stockWidth > 75 || stockDepth < 10 || stockDepth
      > 90) {
      throw "CV15075 forward jaws require a 10–90 mm opening; these parallels support 50–75 mm wide blanks";
    }
    final plateHeight = pneumatic ? PLATE : 25;
    final base = ADAPTER + plateHeight;
    seat = F.translation(0, 0, base + (pneumatic ? PNEUMATIC_SEAT : ZppComponent.BED + PARALLELS));
    fixed("body", MillFixtureAdapter(ADAPTER, pneumatic), F.identity(), null);
    fixed("plate", ZppComponent(pneumatic ? "plate96" : "plate"), F.translation(0, 0, ADAPTER), "body");
    final mountHalf = pneumatic ? 64 : 41;
    for (x in [-mountHalf, mountHalf]) {
      for (y in [-mountHalf, mountHalf]) {
        fixed('plateBolt$x-$y',
          SocketHeadCapScrew.metric("M10", pneumatic ? 30 : 25),
          F.translation(x, y, ADAPTER + (pneumatic ? 16 : 12)),
          "plate");
      }
    }
    fixed("vise", ZppComponent(pneumatic ? "ar-body" : "body"), F.translation(0, 0, base), "plate");
    if (!pneumatic) fixed("screw", ZppComponent("screw"), F.translation(0, 0, base), "vise");
    final rawGap = pneumatic ? 59.5 : ZppComponent.RAW_GAP;
    final delta = (stockDepth - rawGap) / 2;
    for (side in [-1, 1]) {
      final id = side < 0 ? "negative-jaw" : "positive-jaw";
      final pose = F.translation(side * delta, 0, base);
      addComponent(id,
        ZppComponent(if (pneumatic)(if (side < 0) "ar-negative-carrier" else "ar-positive-carrier") else id),
        pose);
      zero.set(id, pose);
      addMemberConnector("vise", id + "Guide", F.translation(-side * rawGap / 2, 0, 0));
      addMemberConnector(id, "guide", F.identity());
      addMateOnAxis(side < 0 ? "opposite-jaw" : "half-opening",
        "prismatic",
        "vise",
        id + "Guide",
        id,
        "guide",
        {
          axis: AssemblyVector(side, 0, 0),
          value: stockDepth / 2,
          limits: {
            lower: pneumatic ? stockDepth / 2 : 0,
            upper: pneumatic ? stockDepth / 2 + RELEASE_CLEARANCE : 45,
            velocity: null,
            effort: null
          }
        });
      if (pneumatic) {
        for (kind in ["soft-jaw", "hard-jaw"]) {
          fixed((side < 0 ? "negative-" : "positive-") + kind,
            ZppComponent("ar-" + (side < 0 ? "negative-" : "positive-") + kind),
            pose,
            id);
        }
      }
    }
    addCoupling("self-centering", "half-opening", "opposite-jaw", 1);
    final studHalf = pneumatic ? 48 : 26;
    var studIndex = 0;
    for (x in [-studHalf, studHalf]) {
      for (y in [-studHalf, studHalf]) {
        studIndex++;
        final z = base + 5.08;
        fixed("pullStud" + studIndex, ZppComponent(pneumatic ? "stud96" : "stud"), F.translation(x, y, z), "vise");
        fixed("studLink" + studIndex, ZppComponent(pneumatic ? "stud-link96" : "stud-link"), F.translation(x, y, z),
          "vise");
      }
    }
    if (!pneumatic) {
      for (side in [-1, 1]) {
        fixed("parallel" + side,
          MillPanel(stockDepth - 0.2, 5, PARALLELS),
          F.translation(0, side * (stockWidth / 2 - 2.5), base + ZppComponent.BED),
          "vise");
      }
    }
    if (pneumatic) {
      exposePort("airA", "vise", "airA");
      exposePort("airB", "vise", "airB");
      addSwitch("clamped-position",
        "half-opening",
        {lower: stockDepth / 2, upper: stockDepth / 2 + 0.05, velocity: null, effort: null},
        0.01);
      addSwitch("released-position",
        "half-opening",
        {
          lower: stockDepth / 2 + RELEASE_CLEARANCE - 0.05,
          upper: stockDepth / 2 + RELEASE_CLEARANCE,
          velocity: null,
          effort: null
        },
        0.01);
    }
    final washer = FlatWasher.metric("M6");
    for (x in pneumatic ? [-85, 85] : [-70, 70]) {
      for (y in [-80, 80]) {
        final tag = x + "-" + y;
        fixed("washer" + tag, washer, F.translation(x, y, ADAPTER), "body");
        fixed("tableBolt" + tag,
          SocketHeadCapScrew.metric("M6", 35),
          F.translation(x, y, ADAPTER + washer.thickness),
          "body");
        fixed("slotNut" + tag, SlideInSlotNut(17.4, 24, 5.8, 9.6, 2, "M6"), F.translation(x, y, -6.2), "body");
      }
    }
    addMemberConnector("body", "stockSeat", seat);
    exposeConnector("stockSeat", "body", "stockSeat");
    exposeConnector("mount", "body", "mount");
  }
  function fixed(id:String, c:MachineComponent, p:AssemblyFrame, parent:Null<String>):Void {
    addComponent(id, c, p);
    zero.set(id, p);
    if (parent == null) return;
    final parentPose = zero.get(parent);
    if (parentPose == null) throw 'Missing zero pose for "$parent"';
    addMemberConnector(parent, "to-" + id, F.compose(F.inverse(parentPose), p));
    addMemberConnector(id, "seat", F.identity());
    addMate("mount-" + id, "fixed", parent, "to-" + id, id, "seat");
  }
}
