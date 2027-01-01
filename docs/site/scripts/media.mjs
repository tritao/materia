// Optional build-time media base URL rewriting so heavy clips (and optionally screenshots)
// can move from git static assets to Cloudflare R2 / CDN with a single environment variable flip.
//
// Env vars (both optional; when unset, URLs stay root-relative `/clips/...` and `/screens/...`):
//   DOCS_MEDIA_BASE_URL  base URL for both `/screens/...` and `/clips/...` (and og:image)
//   DOCS_CLIPS_BASE_URL  base URL override for `/clips/...` only (takes precedence over DOCS_MEDIA_BASE_URL)

function normalizeBaseUrl(value) {
	if (!value) return "";
	return String(value).trim().replace(/\/+$/, "");
}

export function resolveMediaBases(env = process.env) {
	const mediaBase = normalizeBaseUrl(env.DOCS_MEDIA_BASE_URL);
	const clipsBase = normalizeBaseUrl(env.DOCS_CLIPS_BASE_URL) || mediaBase;
	return { mediaBase, clipsBase };
}

export function ogImageUrl(siteUrl, env = process.env) {
	const { mediaBase } = resolveMediaBases(env);
	const base = mediaBase || normalizeBaseUrl(siteUrl);
	return `${base}/screens/social.png`;
}

/**
 * Rewrites `/clips/...` and `/screens/...` references inside Markdown/HTML outside fenced code blocks.
 * Returns `body` unchanged when no media base URL environment variable is configured.
 */
export function rewriteMediaUrls(body, env = process.env) {
	const { mediaBase, clipsBase } = resolveMediaBases(env);
	if (!mediaBase && !clipsBase) return body;

	const prefixFor = (kind) => (kind === "clips" ? clipsBase : mediaBase);
	let fenced = false;
	return body
		.split("\n")
		.map((line) => {
			if (/^\s*```/.test(line)) {
				fenced = !fenced;
				return line;
			}
			if (fenced) return line;
			const withAttrs = line.replace(/\b(src|poster)=(["'])(\/(clips|screens)\/[^"']+)\2/g, (whole, attr, quote, url, kind) => {
				const base = prefixFor(kind);
				return base ? `${attr}=${quote}${base}${url}${quote}` : whole;
			});
			return withAttrs.replace(/\]\((\/(clips|screens)\/[^)\s]+)\)/g, (whole, url, kind) => {
				const base = prefixFor(kind);
				return base ? `](${base}${url})` : whole;
			});
		})
		.join("\n");
}
