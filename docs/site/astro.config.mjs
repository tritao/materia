import { readFileSync } from "node:fs";
import { defineConfig } from "astro/config";
import starlight from "@astrojs/starlight";
import mermaid from "astro-mermaid";
import starlightLinksValidator from "starlight-links-validator";
import { ogImageUrl } from "./scripts/media.mjs";
import { slugOf } from "./scripts/routes.mjs";

/**
 * Sidebar groups for the concept pages, read from docs/concepts/README.md so the index stays the one
 * place that orders them: each `## Heading` is a group, each `- [Label](page.md)` an entry, up to the
 * first `---` rule (the writing guide below it is not navigation). Groups after the first start collapsed;
 * Starlight opens the one holding the current page.
 */
function conceptGroups() {
	const index = readFileSync(new URL("../concepts/README.md", import.meta.url), "utf8");
	const groups = [];
	for (const line of index.split("---\n")[0].split("\n")) {
		const heading = /^## (.+)/.exec(line);
		if (heading) groups.push({ label: heading[1].replace(/:.*/, ""), collapsed: groups.length > 0, items: [] });
		const entry = /^- \[([^\]]+)\]\(([^)]+\.md)\)/.exec(line);
		if (entry && groups.length) groups.at(-1).items.push({ label: entry[1], slug: slugOf(`concepts/${entry[2]}`) });
	}
	return groups;
}

/**
 * Sidebar items for the Editor manual, read from docs/manual/README.md so the index stays the one
 * place that orders them (instead of Starlight's alphabetical autogenerate).
 */
function manualItems() {
	const index = readFileSync(new URL("../manual/README.md", import.meta.url), "utf8");
	const items = [{ label: "Overview", slug: "manual" }];
	for (const line of index.split("\n")) {
		const entry = /^- \[([^\]]+)\]\(([^)]+\.md)\)/.exec(line);
		if (entry) items.push({ label: entry[1], slug: slugOf(`manual/${entry[2]}`) });
	}
	return items;
}

const SITE_URL = "https://materia-docs.joao-9f7.workers.dev";

export default defineConfig({
	// The deployed site (Cloudflare Workers Builds, see README.md); Starlight builds the sitemap from it.
	site: SITE_URL,
	integrations: [
		// Renders ```mermaid blocks in the browser, following the light/dark theme. Must precede Starlight.
		mermaid({ theme: "neutral", autoTheme: true }),
		starlight({
			title: "Materia",
			logo: { src: "./src/assets/materia-mark.svg" },
			favicon: "/favicon.svg",
			head: [
				{ tag: "meta", attrs: { property: "og:image", content: ogImageUrl(SITE_URL) } },
				{ tag: "meta", attrs: { name: "twitter:card", content: "summary_large_image" } },
			],
			customCss: ["./src/styles/brand.css", "./src/styles/landing.css", "./src/styles/components.css"],
			description: "Design, simulate, plan and run machines, from CAD to the controller.",
			social: [{ icon: "github", label: "GitHub", href: "https://github.com/tritao/materia" }],
			plugins: [starlightLinksValidator()],
			components: { Header: "./src/components/Header.astro", MarkdownContent: "./src/components/MarkdownContent.astro" },
			// Each page shows only its half of this sidebar: the Product group or the rest (src/routeData.ts).
			routeMiddleware: "./src/routeData.ts",
			sidebar: [
				{
					// The label is PRODUCT_GROUP in src/sections.ts.
					label: "Product",
					items: [
						{ label: "Overview", slug: "product" },
						{ label: "Features", slug: "product/features" },
						{ label: "Gallery", slug: "product/gallery" },
						{ label: "Components", link: "/components/" },
						{ label: "Roadmap", slug: "product/roadmap" },
						{ label: "Licensing", slug: "product/licensing" },
						{ label: "Open core", slug: "open-core" },
					],
				},
				{ label: "Where to start", slug: "documentation" },
				{
					label: "Tutorials",
					items: [{ label: "Your first machine: a gantry picker", slug: "tutorials/gantry-picker" }],
				},
				{ label: "Concepts", items: [{ label: "Overview", slug: "concepts" }, ...conceptGroups()] },
				{ label: "Editor manual", collapsed: true, items: manualItems() },
				{ label: "API reference", link: "/reference/" },
				{
					label: "Project",
					items: [
						{ label: "Documentation plan", slug: "docs-plan" },
						{ label: "Documentation inventory", slug: "inventory" },
					],
				},
			],
		}),
	],
});
