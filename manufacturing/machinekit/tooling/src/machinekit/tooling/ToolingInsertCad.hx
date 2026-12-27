package machinekit.tooling;

import machinekit.component.ComponentValues;
import machinekit.structural.CastInsert;
import machinekit.structural.InsertHoles;
import materia.casting.InsertOrigin.InsertOriginCodec;
import materia.casting.InsertSpec.InsertBodyCodec;
import materia.tooling.casting.CastingToolingInput.CastingToolingInsert;

/** A copy back into the common source component: no inferred holes, roles or dimensions. */
class ToolingInsertCad {
  public static function component(insert:CastingToolingInsert):CastInsert return staged(insert,
    materia.casting.InsertStages.InsertStage.BeforeCasting);

  public static function serviceComponent(insert:CastingToolingInsert):CastInsert return staged(insert,
    materia.casting.InsertStages.InsertStage.Service);

  static function staged(insert:CastingToolingInsert,
      stage:materia.casting.InsertStages.InsertStage):CastInsert return new CastInsert(new ComponentValues()
    .setToken("buildStage",
    stage).setToken("body",
    InsertBodyCodec.encode(insert.body)).setToken("interfaces",
    materia.project.CanonicalJson
    .write(materia.casting.InterfaceRequirement.InterfaceRequirements.records(insert.interfaces)))
    .setToken("origin",
    materia.project.CanonicalJson.write(InsertOriginCodec.record(insert.origin))).setToken("anchorage",
    materia.project.CanonicalJson.write(materia.casting.InsertAnchorage.InsertAnchorageCodec.record(insert.anchorage)))
    .setToken("holes",
    InsertHoles.fromNeutral(insert.holes)).setToken("stockMaterial",
    insert.material.grade).setToken("role",
    insert.role).setToken("label",
    insert.label).setToken("finish",
    insert.finish).setNumber("positionTolerance",
    insert.positionTolerance));
}
