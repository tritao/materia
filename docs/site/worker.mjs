// Cloudflare Worker entry for materia-docs.
// Static docs pages bypass this Worker via `assets.run_worker_first`; only `/clips/*` and `/gallery/*`
// execute here, streaming objects directly from the private `materia-media` R2 bucket with full HTTP Range
// seeking (`206 Partial Content`), `ETag` / `304 Not Modified`, and Static Assets fallback.

const MEDIA_PREFIXES = ["clips/", "gallery/"];

function isMediaKey(key) {
	return MEDIA_PREFIXES.some((prefix) => key.startsWith(prefix));
}

function decodeKey(pathname) {
	let decoded;
	try {
		decoded = decodeURIComponent(pathname.replace(/^\/+/, ""));
	} catch {
		return null;
	}
	if (!decoded || decoded.split("/").some((part) => part === "..")) {
		return null;
	}
	return decoded;
}

function resolveRange(range, size) {
	if (!range || size <= 0) return null;
	if (typeof range.suffix === "number") {
		const length = Math.min(range.suffix, size);
		if (length <= 0) return null;
		const offset = size - length;
		return { offset, end: size - 1, length };
	}
	const offset = typeof range.offset === "number" ? range.offset : 0;
	if (offset < 0 || offset >= size) return null;
	const length = typeof range.length === "number" ? Math.min(range.length, size - offset) : size - offset;
	if (length <= 0) return null;
	return { offset, end: offset + length - 1, length };
}

function buildHeaders(object, key) {
	const headers = new Headers();
	if (typeof object.writeHttpMetadata === "function") {
		object.writeHttpMetadata(headers);
	}
	if (!headers.has("cache-control")) {
		const isMutable = key.endsWith(".html") || key.endsWith("-manifest.json") || key.endsWith("/manifest.json");
		headers.set("cache-control", isMutable ? "no-cache" : "public, max-age=86400");
	}
	if (object.httpEtag) {
		headers.set("etag", object.httpEtag);
	}
	headers.set("accept-ranges", "bytes");
	return headers;
}

async function fallbackAssets(request, env) {
	if (env?.ASSETS && typeof env.ASSETS.fetch === "function") {
		return env.ASSETS.fetch(request);
	}
	return new Response("Not Found", { status: 404 });
}

export default {
	async fetch(request, env) {
		const url = new URL(request.url);
		const pathname = url.pathname;

		if (pathname === "/gallery" || pathname === "/gallery/") {
			return Response.redirect(new URL("/gallery/usability-visual/index.html", url), 302);
		}

		const key = decodeKey(pathname);
		if (!key || !isMediaKey(key)) {
			return fallbackAssets(request, env);
		}

		if (request.method !== "GET" && request.method !== "HEAD") {
			return new Response("Method Not Allowed", {
				status: 405,
				headers: { Allow: "GET, HEAD" },
			});
		}

		if (!env?.MEDIA) {
			return fallbackAssets(request, env);
		}

		if (request.method === "HEAD") {
			const head = await env.MEDIA.head(key);
			if (!head) {
				return fallbackAssets(request, env);
			}
			const headers = buildHeaders(head, key);
			headers.set("content-length", String(head.size));
			return new Response(null, { status: 200, headers });
		}

		const hasRange = request.headers.has("range");
		const options = { onlyIf: request.headers };
		if (hasRange) {
			options.range = request.headers;
		}

		const object = await env.MEDIA.get(key, options);
		if (!object) {
			return fallbackAssets(request, env);
		}

		const headers = buildHeaders(object, key);

		// Conditional request matched (e.g. If-None-Match) — R2 returns metadata without a body stream.
		if (!("body" in object) || object.body === null) {
			return new Response(null, { status: 304, headers });
		}

		if (hasRange) {
			const resolved = resolveRange(object.range, object.size);
			if (!resolved) {
				headers.set("content-range", `bytes */${object.size}`);
				return new Response("Range Not Satisfiable", { status: 416, headers });
			}
			headers.set("content-range", `bytes ${resolved.offset}-${resolved.end}/${object.size}`);
			headers.set("content-length", String(resolved.length));
			return new Response(object.body, { status: 206, headers });
		}

		headers.set("content-length", String(object.size));
		return new Response(object.body, { status: 200, headers });
	},
};
