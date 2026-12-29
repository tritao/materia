# Motedis real-product catalog

`import_catalog.py` reads the supplier's public CAD/technical-info database and
its linked canonical product pages. The snapshot includes profiles, hardware,
bearings, shafts, motors, motion parts, tube systems, and other products with
technical listings. It is a supplier product catalog, separate from Materia's
generic parametric component families.

The 2026-10-16 snapshot contains **904 real products** from 905 linked product
pages. One dead product page and two unlinked file listings are recorded in the
audit instead of being assigned product identities.

The importer retains official SKU, article number, MPN, name, brand, category
breadcrumbs, structured factual properties, and official CAD/drawing URLs. It
excludes prices, stock, reviews, customer data, and marketing descriptions.
The shop remains the authority for availability, current specifications and
purchasing. Products without a technical listing are outside this snapshot.

From the repository root:

```sh
python3 machinekit/tools/motedis/import_catalog.py
python3 machinekit/tools/motedis/import_catalog.py --check
```

Source pages are cached under `build/motedis-catalog/sources/`, so interrupted
imports resume without fetching completed pages. `--refresh` explicitly fetches
a new snapshot. The importer checks every declared index page and records the
difference between the site's declared count and observed file rows. Its JSON-LD
pagination currently advertises more rows than the server actually returns;
this discrepancy is retained in the audit fields rather than guessed away.
Supplier SKUs must be present and unique; identities are not invented for
orphaned file links. HTTP 404/410 pages and links that no longer resolve to an
actual product are retained in `unavailableProducts` rather than assigned fake
SKUs. Transient network failures stop publication and can be resumed. Each
snapshot file is published atomically after every linked product page has been
processed. Source-page SHA-256 and retrieval timestamps are retained per product.

`machinekit/catalogs/motedis.json` is the reviewable factual snapshot.
`MotedisCatalogData.hx` embeds the same data for packaged and offline use.
`--check` verifies both against the cached original sources. No original STEP,
PDF, price list or third-party image is shipped in this snapshot.

In Materia, open **Extrusion library → Motedis product catalog…**. Search names,
SKUs, article numbers, or structured attributes; filter by category. Product
details link to the official shop and technical downloads. Choose **Import STEP
for this product…** after downloading and unpacking a model. The editor embeds
the selected STEP and a snapshot of the real product identity in one undoable
import; both survive save/reopen. User-selected STEP correspondence and mounting
interfaces are explicitly unverified. Exact native profile recipe matches are
offered separately, with their existing nominal-CAD verification scope.
Four hardware entries (bracket 732, nut 4225 and caps 155/568) also offer
**Import verified mounting CAD…**. That path requires the exact pinned supplier
STEP, retains its original solid and installs source-specific slot/end mounting
references. See the [hardware workflow](../../examples/extrusion-frame/README.md#verified-supplier-hardware)
for source checks and nominal interference measurements.

The Inspector displays supplier SKU, article number, product page and CAD
correspondence. Project BOM CSV adds supplier, SKU, article number and product
URL columns; imported supplier parts are itemized without inferring material or
substituting generic hardware. Cut profiles keep design configuration identifiers
in the first column and expose the supplier purchasing SKU separately.
