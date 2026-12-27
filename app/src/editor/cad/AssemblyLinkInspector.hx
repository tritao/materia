package app.editor.cad;

import app.blueprint.RecipeProject;
import app.blueprint.RecipeScene;
import app.blueprint.SubassemblyEdit;
import app.project.ProjectDocumentSession;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import machinekit.authoring.LinkedAssemblyEdit;
import machinekit.authoring.LinkedPartSuppression;
import projectkit.authoring.ProjectModel.ProjectLink;

/**
 * Insert, repoint and place linked assemblies, and insert, replace, suppress and remove top-level linked parts.
 * Controls act only on the revision that built them.
 */
class AssemblyLinkInspector {
  /** Suppressed parts have a hierarchy key but no scene object. */
  public static inline final SUPPRESSED = "recipe-suppressed:";
  static inline final GROUP_PREFIX = "recipe-assembly:";

  /** The `linkedAssembly` block of the selected hierarchy group or nested occurrence, or null. */
  public static function selectedOwner(session:ProjectDocumentSession, project:RecipeProject,
      groupKey:String):Null<String> {
    final view = project.current;
    if (groupKey.startsWith(GROUP_PREFIX)) return groupKey.removePrefix(GROUP_PREFIX);
    final path = view.memberOf(session.scene.selectedId);
    final assembly = view.assembly;
    if (path == null || assembly == null) return null;
    final block = assembly.occurrence(path).source;
    return block.kind == "linkedAssembly" ? block.id : null;
  }

  public static function placement(rows:Array<Keyed>, session:ProjectDocumentSession, draft:app.blueprint.PartInsertion,
      viewport:Null<app.ui.EditorPerspectiveViewport>, select:(String) -> Void, blocked:() -> Bool):Void {
    function available():Bool return !blocked() && draft.live(session);
    rows.push(new Keyed("placing", new Text("Placing " + draft.label)));
    rows.push(new Keyed("placing-help", new Text(draft.concentric == null ? "Drag the arrows or yaw ring"
      : "Set twist to rotate about the axis")));
    rows.push(new Keyed("placing-align", new Text("During an axis drag · G align · P mate")));
    final fixed = draft.pendingMate;
    final pick = viewport?.activeMatePick();
    if (fixed != null) {
      MateInspector.appendPending(rows, session, draft, fixed, () -> available() && viewport?.dragging() != true);
    } else if (viewport != null && pick != null) {
      rows.push(new Keyed("placing-pick", new Button("Cancel cylinder pick", null, () -> {
        if (available() && viewport.activeMatePick() == pick) viewport.cancelDrag();
      }, available())));
    } else if (viewport != null && draft.cylinders.length > 0) {
      final options = [new SelectOption("", "Mate cylinder…", "")].concat([for (entry in draft.cylinders)
        new SelectOption(entry.pick.name, entry.label, entry.pick.name)]);
      final style = new LayoutStyle();
      style.width = LayoutAxis.grow();
      rows.push(new Keyed("placing-cylinders", new Select<String>(options, "", value -> {
        final entry = draft.cylinders.find(item -> item.pick.name == value);
        if (available() && entry != null && draft.concentric == null && !viewport.dragging())
          viewport.beginMatePick(app.blueprint.MatePickTool.forInsertion(session, draft, entry.pick));
      }, style, available(), "Mate cylinder")));
    }
    for (i in 0...4) {
      final unit = i == 3 ? "°" : " mm";
      rows.push(new Keyed("placing-" + i,
        new Text(app.blueprint.PlacementGizmo.axes[i].toUpperCase() + "  " + draft.pose[i] + unit)));
      if (i == 3 && fixed == null
        && !draft.free(i)) {
        rows.push(new Keyed("placing-yaw-lock", new Text("Release X/Y mates to rotate")));
      }
      if (i == 3) continue;
      final mate = draft.mates[i];
      if (mate != null) {
        rows.push(new Keyed("release-insert-" + i,
          new Button("Release " + app.blueprint.PlacementGizmo.axes[i].toUpperCase()
          + ' mate · #${mate.parent} · ${mate.gap} mm',
          null, () -> {
            if (available()) draft.release(i);
          }, available())));
      }
    }
    if (draft.pitch != 0 || draft.roll != 0) {
      rows.push(new Keyed("placing-tilt", new Text("Pitch " + draft.pitch.roundTo(3)
        + "° · Roll " + draft.roll.roundTo(3) + "°")));
    }
    rows.push(new Keyed("place-part", new Button("Place part", null, () -> {
      if (!available() || viewport?.activeMatePick() != null) return;
      switch draft.commit(session) {
        case Ok(id): select(RecipeScene.objectId(id));
        case Err(reason): session.rejectEdit("Linked part · " + reason);
      }
    }, available() && pick == null)));
    rows.push(new Keyed("cancel-part", new Button("Cancel placement", null, () -> {
      if (!available()) return;
      if (viewport != null && viewport.activeMatePick() != null) viewport.cancelDrag();
      session.insertion = null;
      session.placementError = null;
    }, available())));
  }

  public static function append(rows:Array<Keyed>, session:ProjectDocumentSession, project:RecipeProject,
      groupKey:String, select:(String) -> Void, blocked:() -> Bool):Void {
    if (!session.canSaveRecipeAssembly()) return;
    final view = project.current;
    final source = view.source;
    final owner = selectedOwner(session, project, groupKey);
    final candidates = SubassemblyEdit.candidates(session);
    final parts = SubassemblyEdit.parts(session);
    function available():Bool return !blocked() && session.activeInsertion() == null
      && session.patternDraft?.live(session) != true && session.canSaveRecipeAssembly()
      && session.mechanical == project && project.current == view;
    function reject(reason:String, noun:String):Void session.rejectEdit(noun + " · " + reason);
    function selectFirst(id:String):Void {
      final prefix = RecipeScene.objectId(id) + "/";
      final leaf = session.scene.items().find(item -> item.id.startsWith(prefix));
      if (leaf != null) session.scene.select(leaf.id);
    }
    function reference(prefix:String, id:String, noun:String, links:Array<ProjectLink>, changed:() -> Void):Void {
      final target = LinkedAssemblyEdit.target(source, id);
      if (target == null) {
        rows.push(new Keyed(prefix + "reference-fx", new Text("Reference is driven by HXON")));
        return;
      }
      final style = new LayoutStyle();
      style.width = LayoutAxis.grow();
      final options = [for (link in links)
        new SelectOption(link.id, 'Reference · ${link.label} #${link.id}', link.id)];
      rows.push(new Keyed(prefix + "reference-" + session.mateRejectionRevision,
        new Select<String>(options, target, value -> {
          if (!available()) return;
          switch SubassemblyEdit.retarget(session, project, source, id, value) {
            case Ok(edited): if (edited) changed();
            case Err(reason): reject(reason, noun);
          }
        }, style, available(), noun + " reference")));
    }
    function coordinates(prefix:String, label:String, read:(String) -> Null<Float>,
        write:(String, Float) -> Result<Bool, String>):Void {
      for (axis in LinkedAssemblyEdit.AXES) {
        final angle = (switch axis {
          case "roll" | "pitch" | "yaw": true;
          default: false;
        });
        final axisNext = axis == "" ? axis.startIndex() : axis.indexAfter(axis.startIndex());
        final title = (angle ? axis.slice(axis.startIndex(),
          axisNext).toUpperCase() + axis.slice(axisNext) : axis.toUpperCase())
          + (angle ? " (°)" : " (mm)");
        final value = read(axis);
        rows.push(new Keyed(prefix + axis + "-title",
          new Text(title + (value == null ? " · Driven by HXON" : " · Enter to apply"))));
        if (value == null) continue;
        final input = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.fixed(32)};
        rows.push(new Keyed(prefix + axis + "-" + session.scene.contentRevision + "-"
          + session.mateRejectionRevision,
          new TextField("" + value, null, input, label + " " + title, enabled: available(),
          onSubmit: text -> {
            if (!available()) return;
            final entered = Float.parse(text.trim().replace(",", ".")).unwrapOr(Math.NaN);
            switch write(axis, entered) {
              case Ok(_): session.placementError = null;
              case Err(reason): reject(reason, label);
            }
          })));
      }
    }
    // Pattern copies and nested parts have a path, but no block of their own.
    final restore = groupKey.startsWith(SUPPRESSED);
    final part = restore ? groupKey.removePrefix(SUPPRESSED) : view.memberOf(session.scene.selectedId);
    final placed = part == null ? null : source.document.byId(part);
    if (part != null && placed != null && placed.kind == "linkedPart"
      && LinkedPartSuppression.suppressed(source, part) == restore) {
      final prefix = "linked-part-" + part + "-";
      if (!restore && parts.length > 1) {
        rows.push(new Keyed(prefix + "heading", new Text('Linked part #$part · ${placed.labels[0]}')));
        reference(prefix, part, "Linked part", parts, () -> {});
      }
      if (!restore) {
        final parent = source.placementParent(part);
        function title(id:String):String {
          final block = source.document.byId(id);
          return block == null ? '#$id' : '${block.labels[0]} #$id';
        }
        if (source.canReparentPlacement(part)) {
          final style = new LayoutStyle();
          style.width = LayoutAxis.grow();
          final assembly = view.assembly;
          final downstream = assembly == null ? [] : assembly.relations.downstream(part);
          final options:Array<SelectOption<String>> = [new SelectOption("", "Parent · World", "")];
          for (block in source.document.roots[0].children) {
            final id = block.id;
            if (block.kind != "linkedPart" || id == null || id == part || downstream.contains(id)
              || LinkedPartSuppression.suppressed(source, id)) {
              continue;
            }
            options.push(new SelectOption(id, "Parent · " + title(id), id));
          }
          rows.push(new Keyed(prefix + "parent-" + session.mateRejectionRevision,
            new Select<String>(options, parent ?? "", value -> {
              final next = value == "" ? null : value;
              if (!available() || next == parent) return;
              switch project.reparentPlacement(source, part, next) {
                case Ok(changed): if (changed) session.placementError = null;
                case Err(reason): reject(reason, "Linked part");
              }
            }, style, available(), "Linked part parent")));
        } else if (parent != null) {
          rows.push(new Keyed(prefix + "parent-locked",
            new Text("Attached to " + title(parent) + " · parent is locked")));
        }
        if (parent != null) {
          rows.push(new Keyed(prefix + "offset", new Text('Offset in #$parent coordinates')));
          coordinates(prefix + "local-", "Local", axis -> source.editablePlacementValue(part, axis),
            (axis, entered) -> project.apply(source, source.setEditablePlacement(part, axis, entered)));
        }
      }
      final field = placed.field("suppressed");
      if (field != null && !field.expression.match(Boolean(_)))
        rows.push(new Keyed(prefix + "driven", new Text("Suppression is driven by HXON")));
      else rows.push(new Keyed(prefix + "suppression",
        new Button(restore ? "Restore part" : "Suppress part", null, () -> {
          if (!available()) return;
          switch project.apply(source, LinkedPartSuppression.set(source, part, !restore)) {
            case Ok(changed): if (changed) select(restore ? RecipeScene.objectId(part) : SUPPRESSED + part);
            case Err(reason): reject(reason, "Linked part");
          }
        }, available())));
      rows.push(new Keyed(prefix + "remove", new Button("Remove part", null, () -> {
        if (!available()) return;
        switch SubassemblyEdit.removePart(session, project, source, part) {
          // A suppressed part is selected by its hierarchy row, which the scene cannot clear.
          case Ok(changed): if (changed) select("scene");
          case Err(reason): reject(reason, "Linked part");
        }
      }, available())));
    }
    if (owner != null) {
      final block = source.document.byId(owner);
      if (block != null) {
        final prefix = "subassembly-" + owner + "-";
        rows.push(new Keyed(prefix + "heading", new Text('Linked assembly #$owner · ${block.labels[0]}')));
        final path = view.memberOf(session.scene.selectedId);
        if (path != null && path.startsWith(owner + "/"))
          rows.push(new Keyed(prefix + "path", new Text('Selected part $path · read-only, edits move #$owner')));
        reference(prefix, owner, "Linked assembly", candidates, () -> selectFirst(owner));
        coordinates(prefix, "Linked assembly", axis -> LinkedAssemblyEdit.placementValue(source, owner, axis),
          (axis, entered) -> SubassemblyEdit.place(session, project, source, owner, axis, entered));
      }
    }
    final families = SubassemblyEdit.families(session);
    if (families.length > 0 && session.allowsProjectFamilies()) {
      final style = new LayoutStyle();
      style.width = LayoutAxis.grow();
      final options = [new SelectOption("", "Insert family…", "")].concat([for (link in families)
        new SelectOption(link.id, 'Insert family · ${link.label} #${link.id}', link.id)]);
      rows.push(new Keyed("family-insert", new Select<String>(options, "", value -> {
        if (value == "" || !available()) return;
        switch SubassemblyEdit.insertFamily(session, project, source, value) {
          case Ok(id): select(RecipeScene.objectId(id));
          case Err(reason): reject(reason, "Project family");
        }
      }, style, available(), "Insert family")));
    }
    if (parts.length > 0) {
      final style = new LayoutStyle();
      style.width = LayoutAxis.grow();
      // One row however many parts the project has. The empty value stays selected, so a part can be picked again.
      final options = [new SelectOption("", "Insert part…", "")].concat([for (link in parts)
        new SelectOption(link.id, 'Insert part · ${link.label} #${link.id}', link.id)]);
      rows.push(new Keyed("linked-part-insert", new Select<String>(options, "", value -> {
        final link = parts.find(link -> link.id == value);
        if (link == null || !available()) return;
        switch app.blueprint.PartInsertion.begin(session, project, link) {
          case Ok(draft):
            session.placementError = null;
            session.insertion = draft;
          case Err(reason): reject(reason, "Linked part");
        }
      }, style, available(), "Insert linked part")));
    }
    for (link in candidates) {
      rows.push(new Keyed("subassembly-insert-" + link.id,
        new Button('Insert assembly · ${link.label} #${link.id}', null, () -> {
          if (!available()) return;
          switch SubassemblyEdit.insert(session, project, source, link) {
            case Ok(id): selectFirst(id);
            case Err(reason): reject(reason, "Linked assembly");
          }
        }, available())));
    }
  }
}
