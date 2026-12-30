/** Engineering inspector: status badges plus Verify, Budget, PT Codes, Millwork, and Framing panels. */

import { el, escapeHtml, fmtEur, fmtNum, triggerDownload } from "./format.js";
import { currentDocument, state } from "./state.js";

export function switchInspectorTab(target) {
  for (const b of document.querySelectorAll(".tab-btn")) {
    b.classList.toggle("active", b.dataset.tab === target);
  }
  el("tab-verify").hidden = target !== "verify";
  el("tab-budget").hidden = target !== "budget";
  el("tab-codes").hidden = target !== "codes";
  el("tab-millwork").hidden = target !== "millwork";
  el("tab-engineering").hidden = target !== "engineering";
}

/** Render the header badges and every inspector panel for one evaluated building or site. */
export function renderInspector(res) {
  renderStatusBadges(res);
  renderVerifyPanel(res);
  renderBudgetPanel(res);
  renderCodesPanel(res);
  renderMillworkPanel(res);
  renderEngineeringPanel(res);
}

function renderStatusBadges(res) {
  const verify = res.engineering.verification;
  const verifyBadge = el("status-verify");
  if (verify) {
    const passChecks = (verify.checks || []).filter((c) => c.status !== "fail").length;
    const totalChecks = (verify.checks || []).length;
    verifyBadge.textContent = verify.passed
      ? `Verify: PASS ${passChecks}/${totalChecks}`
      : `Verify: FAIL ${passChecks}/${totalChecks}`;
    verifyBadge.className = `badge btn-badge ${verify.passed ? "ok" : "err"}`;
  } else {
    verifyBadge.textContent = "Verify: —";
    verifyBadge.className = "badge btn-badge neutral";
  }

  const clashCount = res.engineering.clashes.count;
  const clashBadge = el("status-clashes");
  clashBadge.textContent = res.kind === "site"
    ? (clashCount === 0 ? "Site OK" : `${clashCount} Site Issue${clashCount === 1 ? "" : "s"}`)
    : (clashCount === 0 ? "0 Clashes" : `${clashCount} Clash${clashCount === 1 ? "" : "es"}`);
  clashBadge.className = `badge ${clashCount === 0 ? "ok" : "err"}`;

  const codes = res.engineering.codesPt;
  const codesBadge = el("status-codes");
  codesBadge.textContent = res.kind === "site"
    ? `Site: ${codes.passCount}/${codes.totalCount} Rules`
    : !codes.applicable && codes.totalCount === 0
    ? "PT Codes: N/A (Industrial)"
    : codes.failCount === 0
    ? `PT Codes: ${codes.passCount}/${codes.totalCount} Pass`
    : `PT Codes: ${codes.failCount} Fail`;
  codesBadge.className = `badge ${codes.failCount === 0 ? "ok" : "err"}`;

  const budget = res.engineering.budget;
  el("status-budget").textContent = `${fmtEur(budget.grandTotalIncVat)} inc. VAT`;
}

function renderVerifyPanel(res) {
  const v = res.engineering.verification;
  const wrap = el("tab-verify");
  if (!v) {
    wrap.innerHTML = `<div class="muted">No verification report available.</div>`;
    return;
  }
  const m = v.metrics || {};
  const checksHtml = (v.checks || [])
    .map((c) => {
      const badgeCls =
        c.status === "fail" ? "err" : c.status === "warn" ? "warn" : c.status === "skip" ? "skip" : "ok";
      const issuesHtml = (c.issues || []).length
        ? `<ul class="verify-issue-list">${c.issues
            .map((line) => `<li class="${line.startsWith("error:") ? "err" : "warn"}">${escapeHtml(line)}</li>`)
            .join("")}</ul>`
        : `<div style="margin-top:6px">No findings.</div>`;
      const openAttr = c.status === "fail" || c.status === "warn" ? " open" : "";
      return `<details class="verify-details"${openAttr}>
        <summary>
          <span>${escapeHtml(c.name)}</span>
          <span class="badge ${badgeCls}">${escapeHtml(String(c.status).toUpperCase())}</span>
        </summary>
        <div class="verify-details-body">
          <div style="margin-top:6px;color:var(--text)">${escapeHtml(c.summary)}</div>
          ${issuesHtml}
        </div>
      </details>`;
    })
    .join("");

  const siteHtml =
    res.kind === "site" && res.site
      ? `<div class="card">
          <div class="card-title">Site Masterplan Summary</div>
          <table class="data-table">
            <tbody>
              <tr><td>Placed buildings</td><td class="num">${res.site.buildingCount}</td></tr>
              <tr><td>Plot area</td><td class="num">${res.site.plotAreaM2 != null ? fmtNum(res.site.plotAreaM2, 0) + " m²" : "n/a"}</td></tr>
              <tr><td>Coverage / FAR</td><td class="num">${res.site.coveragePercent != null ? fmtNum(res.site.coveragePercent, 1) + "%" : "n/a"} / ${res.site.floorAreaRatio != null ? fmtNum(res.site.floorAreaRatio, 2) : "n/a"}</td></tr>
              <tr><td>Earthworks (cut / fill)</td><td class="num">${fmtNum(res.site.earthworks.excavationM3, 1)} / ${fmtNum(res.site.earthworks.fillM3, 1)} m³</td></tr>
              <tr><td>Truck access routes</td><td class="num">${(res.site.accessChecks || []).filter((a) => a.compliant).length}/${(res.site.accessChecks || []).length} clear</td></tr>
            </tbody>
          </table>
        </div>`
      : "";

  wrap.innerHTML = `
    <div class="kpi-grid">
      <div class="kpi-card">
        <div class="kpi-label">Engineering Gate</div>
        <div class="kpi-value" style="color:${v.passed ? "#86efac" : "#fca5a5"}">${v.passed ? "PASS" : "FAIL"}</div>
        <div class="kpi-sub">${escapeHtml(v.summary)}</div>
      </div>
      <div class="kpi-card">
        <div class="kpi-label">Measured Totals</div>
        <div class="kpi-value">${fmtNum(m.floorAreaM2, 1)} m²</div>
        <div class="kpi-sub">${fmtNum(m.steelKg, 0)} kg steel · ${m.millworkSheets || 0} MW sheets</div>
      </div>
    </div>
    ${siteHtml}
    ${checksHtml}
  `;
}

function renderBudgetPanel(res) {
  const b = res.engineering.budget;
  const q = b.quantities;
  const acc = b.account;
  const rateHtml = b.hasRateSheet
    ? `<div class="kpi-grid">
        <div class="kpi-card">
          <div class="kpi-label">Team Assembled (inc. VAT)</div>
          <div class="kpi-value">${fmtEur(b.teamTotalIncVat)}</div>
          <div class="kpi-sub">Residential LGS rate sheet</div>
        </div>
        <div class="kpi-card">
          <div class="kpi-label">Hired Crew (inc. VAT)</div>
          <div class="kpi-value">${fmtEur(b.hiredTotalIncVat)}</div>
          <div class="kpi-sub">Turnkey assembly option</div>
        </div>
      </div>`
    : "";

  const catRows = (b.categories || [])
    .map(
      (c) => `<tr>
        <td>${escapeHtml(c.title)}</td>
        <td class="num">${fmtEur(c.materialsExVat)}</td>
        <td class="num">${fmtEur(c.labourExVat)}</td>
        <td class="num"><strong>${fmtEur(c.totalIncVat)}</strong></td>
      </tr>`
    )
    .join("");

  el("tab-budget").innerHTML = `
    <div class="kpi-grid">
      <div class="kpi-card">
        <div class="kpi-label">BuildingBudget (inc. VAT)</div>
        <div class="kpi-value">${fmtEur(b.grandTotalIncVat)}</div>
        <div class="kpi-sub">${fmtEur(b.eurPerM2)}/m² · ${fmtNum(q.floorAreaM2, 1)} m²</div>
      </div>
      <div class="kpi-card">
        <div class="kpi-label">Quantity Account</div>
        <div class="kpi-value" style="color:${acc.verified && acc.unresolvedCount === 0 ? "#86efac" : "#fca5a5"}">
          ${acc.totalItems} items
        </div>
        <div class="kpi-sub">${acc.unresolvedCount} unresolved · ${acc.verified ? "verified" : "unverified"}</div>
      </div>
    </div>
    ${rateHtml}
    <div class="card">
      <div class="card-title">Chapter Breakdown</div>
      <table class="data-table">
        <thead><tr><th>Chapter</th><th class="num">Mat. ex</th><th class="num">Lab. ex</th><th class="num">Inc. VAT</th></tr></thead>
        <tbody>${catRows}</tbody>
      </table>
    </div>
    <div class="card">
      <div class="card-title">Reconciled Quantities</div>
      <table class="data-table">
        <tbody>
          <tr><td>Structural steel</td><td class="num">${fmtNum(q.totalSteelKg, 1)} kg</td></tr>
          <tr><td>Concrete (raft/slabs)</td><td class="num">${fmtNum(q.totalConcreteM3, 2)} m³</td></tr>
          <tr><td>Roof area</td><td class="num">${fmtNum(q.totalRoofAreaM2, 1)} m²</td></tr>
          <tr><td>Exterior cladding</td><td class="num">${fmtNum(q.totalWallCladdingM2, 1)} m²</td></tr>
          <tr><td>Floor finishes</td><td class="num">${fmtNum(q.totalFloorFinishM2, 1)} m²</td></tr>
          <tr><td>Doors &amp; windows</td><td class="num">${q.totalOpenings} units</td></tr>
        </tbody>
      </table>
    </div>
  `;
}

function renderCodesPanel(res) {
  const c = res.engineering.codesPt;
  el("codes-count").textContent = `(${c.passCount}/${c.totalCount})`;
  const itemsHtml = (c.items || [])
    .map((r) => {
      const cls = r.status === "NÃO CUMPRE" ? "fail" : r.status === "A VERIFICAR" ? "review" : "pass";
      const badgeCls = cls === "fail" ? "err" : cls === "review" ? "warn" : "ok";
      return `<div class="rule-item ${cls}">
        <div class="rule-head">
          <span>${escapeHtml(r.rule)} — ${escapeHtml(r.subject)}</span>
          <span class="badge ${badgeCls}">${escapeHtml(r.status)}</span>
        </div>
        <div class="rule-meta">Found: <strong>${escapeHtml(r.found)}</strong> · Required: ${escapeHtml(r.required)}</div>
        <div class="rule-meta">${escapeHtml(r.law)} · art. ${escapeHtml(r.article)}</div>
      </div>`;
    })
    .join("");

  el("tab-codes").innerHTML = `
    <div class="kpi-grid">
      <div class="kpi-card">
        <div class="kpi-label">Pass / Review / Fail</div>
        <div class="kpi-value">${c.passCount} / ${c.reviewCount} / ${c.failCount}</div>
        <div class="kpi-sub">Scope: ${escapeHtml(c.scope)}</div>
      </div>
      <div class="kpi-card">
        <div class="kpi-label">Total Checks</div>
        <div class="kpi-value">${c.totalCount}</div>
        <div class="kpi-sub">codes-pt (RGEU / RTIEBT / ITED)</div>
      </div>
    </div>
    ${itemsHtml}
  `;
}

function renderMillworkPanel(res) {
  const mw = res.engineering.millwork;
  const chip = el("millwork-count");
  const wrap = el("tab-millwork");
  if (!mw || !mw.hasMillwork) {
    chip.textContent = "(0)";
    wrap.innerHTML = `<div class="card"><div class="muted">${escapeHtml((mw && mw.summary) || "No millwork units in this model.")}</div></div>`;
    return;
  }
  chip.textContent = `(${mw.sheetCount})`;
  const hwRows = (mw.hardware || [])
    .map(
      (item) => `<tr>
        <td>${escapeHtml(item.label)}</td>
        <td class="num">${item.quantity} ${escapeHtml(item.unit)}</td>
      </tr>`
    )
    .join("");
  const issueHtml = (mw.mepIssues || []).length
    ? (mw.mepIssues || [])
        .map(
          (i) => `<div class="rule-item ${i.severity === "error" ? "fail" : "review"}">
            <div class="rule-head"><span>${escapeHtml(i.code)}</span><span class="badge ${i.severity === "error" ? "err" : "warn"}">${escapeHtml(i.severity)}</span></div>
            <div class="rule-meta">${escapeHtml(i.message)}</div>
          </div>`
        )
        .join("")
    : `<div class="badge ok">0 millwork MEP clearance issues</div>`;

  const actionsHtml =
    res.kind === "site"
      ? `<div class="muted" style="margin-top:8px">Open an individual building preset to download CNC cut lists and DXFs.</div>`
      : `<div class="mw-file-grid">
          <select id="mw-cnc-dialect" class="mw-select" title="Optional CNC router G-code post-processor (also included in Handover ZIP)">
            <option value=""${state.cncDialect === "" ? " selected" : ""}>DXF + CSV only</option>
            <option value="grbl"${state.cncDialect === "grbl" ? " selected" : ""}>+ GRBL G-code (.nc)</option>
            <option value="linuxcnc"${state.cncDialect === "linuxcnc" ? " selected" : ""}>+ LinuxCNC G-code (.nc)</option>
            <option value="fanuc"${state.cncDialect === "fanuc" ? " selected" : ""}>+ Fanuc G-code (.nc)</option>
          </select>
          <select id="mw-cnc-holddown" class="mw-select" title="CNC panel hold-down strategy"${state.cncDialect === "" ? " disabled" : ""}>
            <option value="tabs"${state.cncHoldDown === "tabs" ? " selected" : ""}>Tabs</option>
            <option value="onion-skin"${state.cncHoldDown === "onion-skin" ? " selected" : ""}>Vacuum onion-skin</option>
            <option value="none"${state.cncHoldDown === "none" ? " selected" : ""}>None</option>
          </select>
          <label class="mw-check" title="Include T2 5 mm System-32 shelf-pin drills and T3 35 mm hinge-cup bores">
            <input id="mw-cnc-bores" type="checkbox"${state.cncBores ? " checked" : ""}${state.cncDialect === "" ? " disabled" : ""} />
            32mm/35mm bores
          </label>
          <button id="mw-export-all-btn" class="btn primary sm">Load &amp; Download Cut List + DXFs</button>
        </div>
        <div id="mw-files-list" class="mw-file-grid"></div>`;

  wrap.innerHTML = `
    <div class="kpi-grid">
      <div class="kpi-card">
        <div class="kpi-label">Units / Panels</div>
        <div class="kpi-value">${mw.unitCount} / ${mw.panelCount}</div>
        <div class="kpi-sub">${fmtNum(mw.totalEdgeBandingM, 1)} m edge banding</div>
      </div>
      <div class="kpi-card">
        <div class="kpi-label">Nested CNC Sheets</div>
        <div class="kpi-value">${mw.sheetCount}</div>
        <div class="kpi-sub">${fmtNum(mw.utilizationPercent, 1)}% utilization</div>
      </div>
    </div>
    <div class="card">
      <div class="card-title">MEP Clearance Audit</div>
      ${issueHtml}
      ${actionsHtml}
    </div>
    ${
      hwRows
        ? `<div class="card">
            <div class="card-title">Hardware BOM</div>
            <table class="data-table"><tbody>${hwRows}</tbody></table>
          </div>`
        : ""
    }
  `;

  const dialectSelect = el("mw-cnc-dialect");
  const holdDownSelect = el("mw-cnc-holddown");
  const boresCheck = el("mw-cnc-bores");
  if (dialectSelect) {
    dialectSelect.addEventListener("change", () => {
      state.cncDialect = dialectSelect.value || "";
      if (holdDownSelect) holdDownSelect.disabled = state.cncDialect === "";
      if (boresCheck) boresCheck.disabled = state.cncDialect === "";
      const list = el("mw-files-list");
      if (list && list.children.length > 0) loadAndRenderMillworkFiles();
    });
  }
  if (holdDownSelect) {
    holdDownSelect.addEventListener("change", () => {
      state.cncHoldDown = holdDownSelect.value || "tabs";
      const list = el("mw-files-list");
      if (list && list.children.length > 0) loadAndRenderMillworkFiles();
    });
  }
  if (boresCheck) {
    boresCheck.addEventListener("change", () => {
      state.cncBores = Boolean(boresCheck.checked);
      const list = el("mw-files-list");
      if (list && list.children.length > 0) loadAndRenderMillworkFiles();
    });
  }
  const btn = el("mw-export-all-btn");
  if (btn) {
    btn.addEventListener("click", () => loadAndRenderMillworkFiles());
  }
}

function loadAndRenderMillworkFiles() {
  if (!state.snapshot || !state.engine) return;
  const dialectEl = el("mw-cnc-dialect");
  if (dialectEl) state.cncDialect = dialectEl.value || "";
  const holdDownEl = el("mw-cnc-holddown");
  if (holdDownEl) state.cncHoldDown = holdDownEl.value || "tabs";
  const boresEl = el("mw-cnc-bores");
  if (boresEl) state.cncBores = Boolean(boresEl.checked);
  const t0 = performance.now();
  const res = state.engine.exportMillwork({
    ...currentDocument(),
    cncDialect: state.cncDialect || null,
    cncBores: Boolean(state.cncDialect && state.cncBores),
    cncHoldDown: state.cncHoldDown || "tabs",
  });
  const dt = performance.now() - t0;
  const list = el("mw-files-list");
  if (!list) return;
  if (!res || !res.ok) {
    list.innerHTML = `<span class="muted">Millwork export failed: ${escapeHtml((res && res.error) || "unknown error")}</span>`;
    return;
  }
  list.innerHTML = "";
  for (const f of res.files || []) {
    const b = document.createElement("button");
    b.className = "btn sm";
    b.textContent = f.name;
    b.addEventListener("click", () => {
      triggerDownload(f.content, f.mimeType, f.name, f.encoding || "utf-8");
    });
    list.appendChild(b);
  }
  el("eval-timing").textContent = `Prepared ${(res.files || []).length} millwork files (${dt.toFixed(0)} ms)`;
}

function renderEngineeringPanel(res) {
  const f = res.engineering.framing;
  const cl = res.engineering.clashes;
  const s = res.summary;
  const clashHtml =
    cl.count === 0
      ? `<div class="badge ok">0 MEP / Framing clashes detected</div>`
      : cl.items
          .map(
            (x) =>
              `<div class="rule-item fail"><div class="rule-head"><span>${escapeHtml(x.run)} #${x.segment}</span>` +
              `<span class="mono">${fmtNum(x.overlapMm, 1)} mm</span></div><div class="rule-meta">Clashes with ${escapeHtml(x.other)}</div></div>`
          )
          .join("");

  el("tab-engineering").innerHTML = `
    <div class="kpi-grid">
      <div class="kpi-card">
        <div class="kpi-label">Steel Members</div>
        <div class="kpi-value">${f.totalMembers}</div>
        <div class="kpi-sub">${f.shopMembers} shop · ${f.roofMembers} roof</div>
      </div>
      <div class="kpi-card">
        <div class="kpi-label">Total Steel Mass</div>
        <div class="kpi-value">${fmtNum(f.totalKg, 1)} kg</div>
        <div class="kpi-sub">${fmtNum(f.shopKg, 1)} shop · ${fmtNum(f.roofKg, 1)} roof</div>
      </div>
    </div>
    <div class="card">
      <div class="card-title">Resolved Framing Hosts</div>
      <table class="data-table">
        <tbody>
          <tr><td>Framed wall hosts</td><td class="num">${f.wallHosts}</td></tr>
          <tr><td>Framed floor / ceiling hosts</td><td class="num">${f.floorHosts}</td></tr>
          <tr><td>Framed roof hosts (cassettes / general)</td><td class="num">${f.cassetteHosts} / ${f.generalRoofHosts}</td></tr>
          <tr><td>Connection audit errors / warnings</td><td class="num">${f.connectionErrors} / ${f.connectionWarnings}</td></tr>
          <tr><td>MEP routed segments</td><td class="num">${s.serviceSegmentCount}</td></tr>
          <tr><td>Gross / usable floor area</td><td class="num">${fmtNum(s.grossAreaM2, 1)} / ${fmtNum(s.usableAreaM2, 1)} m²</td></tr>
        </tbody>
      </table>
    </div>
    <div class="card">
      <div class="card-title">ServiceReview Clash Check</div>
      ${clashHtml}
    </div>
  `;
}
