import assert from "node:assert/strict";
import test from "node:test";
import worker from "../worker.mjs";

function makeR2Object(bytes, { contentType = "video/mp4", cacheControl = "public, max-age=86400", etag = '"abc"', range = null, body = true } = {}) {
	const data = bytes instanceof Uint8Array ? bytes : new TextEncoder().encode(bytes);
	const obj = {
		size: data.byteLength,
		httpEtag: etag,
		writeHttpMetadata(headers) {
			if (contentType) headers.set("content-type", contentType);
			if (cacheControl) headers.set("cache-control", cacheControl);
		},
	};
	if (range) obj.range = range;
	if (body) {
		const slice = range
			? (typeof range.suffix === "number"
				? data.slice(Math.max(0, data.byteLength - range.suffix))
				: data.slice(range.offset, range.offset + range.length))
			: data;
		obj.body = slice;
	}
	return obj;
}

function makeEnv(store, assetHandler = async () => new Response("asset-fallback", { status: 200 })) {
	return {
		ASSETS: { fetch: assetHandler },
		MEDIA: {
			async head(key) {
				const item = store.get(key);
				return item ? makeR2Object(item.data, { ...item.meta, body: false }) : null;
			},
			async get(key, opts = {}) {
				const item = store.get(key);
				if (!item) return null;
				if (opts.onlyIf?.get("if-none-match") === item.meta.etag) {
					return makeR2Object(item.data, { ...item.meta, body: false });
				}
				let range = null;
				const hdr = opts.range?.get?.("range");
				if (hdr) {
					const m = /^bytes=(\d*)-(\d*)$/.exec(hdr);
					if (m) {
						if (!m[1] && m[2]) {
							range = { suffix: Number(m[2]) };
						} else {
							const start = Number(m[1]);
							const end = m[2] ? Math.min(Number(m[2]), item.data.byteLength - 1) : item.data.byteLength - 1;
							range = { offset: start, length: Math.max(0, end - start + 1) };
						}
					}
				}
				return makeR2Object(item.data, { ...item.meta, range, body: true });
			},
		},
	};
}

test("/gallery and /gallery/ redirect to the visual gallery index", async () => {
	const env = makeEnv(new Map());
	for (const path of ["/gallery", "/gallery/"]) {
		const res = await worker.fetch(new Request(`https://materia-docs.joao-9f7.workers.dev${path}`), env);
		assert.equal(res.status, 302);
		assert.equal(res.headers.get("location"), "https://materia-docs.joao-9f7.workers.dev/gallery/usability-visual/index.html");
	}
});

test("serves R2 clips with 200, HEAD, 206 Range, and 304 Not Modified", async () => {
	const payload = new TextEncoder().encode("0123456789abcdef");
	const env = makeEnv(new Map([
		["clips/demo.mp4", { data: payload, meta: { contentType: "video/mp4", cacheControl: "public, max-age=86400", etag: '"v1"' } }],
	]));

	const full = await worker.fetch(new Request("https://materia-docs.joao-9f7.workers.dev/clips/demo.mp4"), env);
	assert.equal(full.status, 200);
	assert.equal(full.headers.get("accept-ranges"), "bytes");
	assert.equal(full.headers.get("content-type"), "video/mp4");
	assert.equal(await full.text(), "0123456789abcdef");

	const head = await worker.fetch(new Request("https://materia-docs.joao-9f7.workers.dev/clips/demo.mp4", { method: "HEAD" }), env);
	assert.equal(head.status, 200);
	assert.equal(head.headers.get("content-length"), "16");

	const partial = await worker.fetch(
		new Request("https://materia-docs.joao-9f7.workers.dev/clips/demo.mp4", { headers: { Range: "bytes=2-5" } }),
		env,
	);
	assert.equal(partial.status, 206);
	assert.equal(partial.headers.get("content-range"), "bytes 2-5/16");
	assert.equal(partial.headers.get("content-length"), "4");
	assert.equal(await partial.text(), "2345");

	const notMod = await worker.fetch(
		new Request("https://materia-docs.joao-9f7.workers.dev/clips/demo.mp4", { headers: { "If-None-Match": '"v1"' } }),
		env,
	);
	assert.equal(notMod.status, 304);
});

test("falls back to static ASSETS for non-media routes and missing R2 clips", async () => {
	const env = makeEnv(new Map());
	const res1 = await worker.fetch(new Request("https://materia-docs.joao-9f7.workers.dev/manual/"), env);
	assert.equal(res1.status, 200);
	assert.equal(await res1.text(), "asset-fallback");

	const res2 = await worker.fetch(new Request("https://materia-docs.joao-9f7.workers.dev/clips/missing.mp4"), env);
	assert.equal(res2.status, 200);
	assert.equal(await res2.text(), "asset-fallback");

	const methodNotAllowed = await worker.fetch(
		new Request("https://materia-docs.joao-9f7.workers.dev/clips/demo.mp4", { method: "POST" }),
		env,
	);
	assert.equal(methodNotAllowed.status, 405);
});
