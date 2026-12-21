# Casting shop declaration

`CastingShopRecipe` supplies fresh tooling, compaction, process, fabrication and
panel-CAM records to casting examples. Add this directory as a Haxeon source root;
it is example configuration, not a library default or a separate package.

Production compound, equipment and coupon evidence remain unresolved; mix design,
mixing and batch plans, post-cure cycle and coupon tests are in
[MIX_DESIGN.md](MIX_DESIGN.md) (regional purchasing options and retail price
snapshots live in `materia-internal/procurement/casting-shop-sourcing.md`). Consumers
keep their existing readiness checks. Machine setups own geometry, orientations,
feature allocation priorities and source interface requirements.

Current mill exceptions are geometric: the column wire direction follows its
front-on-bed orientation, and its side-open service passages withdraw along mold Y.
The mill resolves service and clearance recess ownership before lightening voids.
Those choices remain in the mill setup with their reasons. The shared recipe does
not acquire a mill feature-ID table.

`CastingShopExport` is the shared kit pipeline used by the mill and hobber entry
points. Each caller supplies its source foundation, mold setup and output root.
The hobber plinth pours with mounting faces toward the bed. Source lower compound
struts become upper supports in the mold frame; the wire direction follows their
vertical axes.
