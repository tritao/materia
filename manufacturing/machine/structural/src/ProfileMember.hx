package materia.machine.structural;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValue;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.structural.FrameAssembly.StructuralProfile;
import std.collections.ReadonlyArray;
import std.thread.Once;

/** Cut structural stock along local +Z. Hollow sections retain their actual material and mass. */
class ProfileMember extends MachineComponent {
  /** Cut stock lies along its length (+Z), whatever the cut. */
  override public function presentationView():Null<materia.machine.component.ComponentView> return materia.machine
    .component.ComponentView
    .lengthAlongZ();

  static final tslotRecipe = Once<ComponentType>();
  static final drawingRecipe = Once<ComponentType>();

  public function new(public final profile:StructuralProfile, public final length:Float, material:String = "steel") {
    if (profile == null || !(length > 0)
      || !Math.isFinite(length)) {
      throw "Structural member needs a profile and a finite positive length";
    }
    super(materia.machine.component.PartNumbers.bounded('${profile.profileDesignation()}-L${Dimension.format(length)}'),
      profile.profileDescription(), material);
    if (!hasPortableRecipe(profile)) addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null)));
    addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("start", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("end", Mount, AssemblyFrames.axial(0, 0, length));
  }

  override public function hasGeometry():Bool return true;
  override public function geometry(detail:ComponentDetail = Preview):Part return profile.geometry(length);

  /** Shared modular T-slot members, optionally carrying a complete measured section variant. */
  public static function tslotRecipeType():ComponentType {
    return tslotRecipe.get(() -> sectionRecipe("machinekit.structural.tslot-member", [
      ComponentRecipeSupport.choice("system", ["TSLOT-30-SLOT8", "TSLOT-40-SLOT8"], "TSLOT-40-SLOT8"),
      ComponentRecipeSupport.length("width", 40),
      ComponentRecipeSupport.length("height", 40),
      ComponentRecipeSupport.length("length", 100),
      ComponentRecipeSupport.optionalText("section")
    ], v -> {
      final section = v.optionalToken("section");
      return ProfileMember(TSlotExtrusion.forSystem(v.token("system"),
        v.number("width"),
        v.number("height"),
        section == null ? null : DrawingExtrusionProfile.fromText(section)),
        v.number("length"));
    }).numbered(v -> {
      final section = v.optionalToken("section");
      final prefix = section == null
        ? '${v.token("system")}-${Dimension.format(v.number("width"))}x${Dimension.format(v.number("height"))}'
        : 'TS-${DrawingExtrusionProfile.fromText(section).sectionId}';
      return '$prefix-L${Dimension.format(v.number("length"))}' + materialSuffix(v);
    }).procured(_ -> Buy(null, null, null)));
  }

  /** Section-defined members such as slotted plates; exact lines/arcs/holes travel with the assembly. */
  public static function drawingRecipeType():ComponentType {
    return drawingRecipe.get(() -> sectionRecipe("machinekit.structural.drawing-profile-member",
      [
        ComponentRecipeSupport.text("section", DrawingExtrusionProfile.defaultSectionText()),
        ComponentRecipeSupport.length("length", 100)
      ],
      v -> ProfileMember(DrawingExtrusionProfile.fromText(v.token("section")), v.number("length"))).numbered(v -> {
        final section = DrawingExtrusionProfile.fromText(v.token("section"));
        return 'DRAWN-${section.sectionId}-L${Dimension.format(v.number("length"))}' + materialSuffix(v);
      }).procured(_ -> Buy(null, null, null)));
  }

  /**
   * A recipe whose saved values keep the section's geometry while its identity keys use a compact digest of that payload.
   */
  static function sectionRecipe(id:String, inputs:ReadonlyArray<ComponentParameter>,
      build:(ComponentValues) -> MachineComponent):ComponentType
    return ComponentType(id, inputs, build, true, {materialInDesignation: true,
      identityValues: values -> {
        if (values.get("section") is Token(text)) {
          final drawing = DrawingExtrusionProfile.fromText(text);
          values.setToken("section", drawing.sectionId + ":" + drawing.geometryIdentity());
        }
        return values;
      }
    });

  static function materialSuffix(v:ComponentValues):String return v.token("material") == "steel" ? ""
    : "-" + materia.material.MaterialLibrary.fromSpec(v.token("material")).toUpperCase();

  override public function componentType():Null<ComponentType> {
    if ((profile is DrawingExtrusionProfile)) return drawingRecipeType();
    return profile is TSlotExtrusion && portableSlot(profile) ? tslotRecipeType() : null;
  }

  static function hasPortableRecipe(profile:StructuralProfile):Bool {
    if ((profile is DrawingExtrusionProfile)) return true;
    return profile is TSlotExtrusion && portableSlot(profile);
  }

  override public function values():ComponentValues {
    final values = ComponentValues().setNumber("length", length).setToken("material", materialSpec());
    if (profile is DrawingExtrusionProfile) return values.setToken("section", profile.sectionText());
    final slot = profile as? TSlotExtrusion;
    if (slot != null && portableSlot(slot)) {
      final systemId = slot.systemId;
      if (systemId == null) throw "Structural profile has no portable recipe";
      values.setToken("system", systemId).setNumber("width", slot.size).setNumber("height", slot.height);
      final drawing = slot.drawingSection();
      return drawing == null ? values.setUnset("section") : values.setToken("section", drawing.sectionText());
    }
    throw "Structural profile has no portable recipe";
  }

  /** A hand-authored spec cannot claim a registered system while changing its recipe geometry. */
  static function portableSlot(slot:TSlotExtrusion):Bool {
    if (slot.systemId == null || (slot.sectionVariantId != null && slot.drawingSection() == null)) return false;
    var expected:TSlotExtrusion;
    try expected = TSlotExtrusion.forSystem(slot.systemId, slot.size, slot.height) catch (_:Exception) return false;
    final designation = expected.designation + (slot.sectionVariantId == null
      ? "" : "-SECTION-" + slot.sectionVariantId);
    if (slot.designation != designation || slot.family != expected.family) return false;
    if (slot.slotWidth != expected.slotWidth || slot.slotDepth != expected.slotDepth
      || slot.throatDepth != expected.throatDepth || slot.headDepth != expected.headDepth
      || slot.tWidth != expected.tWidth || slot.boreDiameter != expected.boreDiameter) {
      return false;
    }
    for (face in 0...4) {
      if (slot.sectionVariantId == null && slot.modeledSlotDepth(face) != expected.modeledSlotDepth(face)) return false;
      final a = slot.slotPositions(face);
      final b = expected.slotPositions(face);
      if (a.length != b.length) return false;
      for (i in 0...a.length) {
        if (a[i] != b[i]) return false;
      }
    }
    final a = slot.boreCentres();
    final b = expected.boreCentres();
    if (a.length != b.length) return false;
    for (i in 0...a.length) {
      if (a[i].x != b[i].x || a[i].y != b[i].y) return false;
    }
    return true;
  }
}
