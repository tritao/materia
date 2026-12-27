package machinekit.extrusion;

import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.structural.ProfileMember;

/** Cut extrusion with end frames and one mounting station on each open slot.
 * station is the fraction of length at which accessories attach, in [0,1].
 */
class ExtrusionMember extends ProfileMember {
  public final section:ExtrusionProfile;
  public final station:Float;
  static final recipe = new machinekit.cache.Once<ComponentType>();

  public function new(profile:String = "I5-1x1", length:Float = 100, station:Float = 0.5) {
    if (!Math.isFinite(station) || station < 0 || station > 1) throw "Extrusion station must be in [0,1]";
    var section = new ExtrusionProfile(profile);
    super(section, length, "aluminium 6061");
    this.section = section;
    this.station = station;
    addConnector("cap-end", Mount, materia.assembly.AssemblyFrames.alongY(0, 0, length, 0, 0, -1));
    for (face in 0...4) {
      if (section.isOpen(face)) {
        for (slot in 0...section.slotCount(face))
          addConnector('slot-$face-$slot', Mount, section.slotFrame(face, slot, station * length));
      }
    }
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> new ComponentType("machinekit.extrusion.member", [
      ComponentRecipeSupport.catalog("profile", ExtrusionCatalog.catalog(), "I5-1x1"),
      ComponentRecipeSupport.length("length", 100),
      ComponentRecipeSupport.scalar("station", 0.5, 0, 1)
    ], v -> new ExtrusionMember(v.token("profile"), v.number("length"), v.number("station")), true, false,
      ["station"]));
  }

  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return new ComponentValues()
    .setToken("profile", section.spec.designation)
    .setNumber("length", length)
    .setNumber("station", station)
    .setToken("material", materialSpec());
}
