/**
 * Lightweight click-to-zoom lightbox for manual screenshots (`.manual-shot`).
 * Uses the native `<dialog>` element so Escape, backdrop click, and focus return work cleanly.
 */
export function enableManualLightbox(): void {
	const shots = Array.from(document.querySelectorAll<HTMLImageElement>("img.manual-shot"));
	if (!shots.length) return;

	let dialog = document.querySelector<HTMLDialogElement>("dialog.manual-lightbox");
	if (!dialog) {
		dialog = document.createElement("dialog");
		dialog.className = "manual-lightbox";
		dialog.setAttribute("aria-label", "Enlarged screenshot");
		dialog.innerHTML = `
			<div class="manual-lightbox-frame">
				<button type="button" class="manual-lightbox-close" aria-label="Close enlarged image">&times;</button>
				<img class="manual-lightbox-img" alt="">
				<p class="manual-lightbox-caption"></p>
			</div>
		`;
		document.body.appendChild(dialog);
		const closeBtn = dialog.querySelector<HTMLButtonElement>(".manual-lightbox-close");
		closeBtn?.addEventListener("click", () => dialog?.close());
		dialog.addEventListener("click", (event) => {
			if (event.target === dialog) dialog?.close();
		});
	}

	const modalImg = dialog.querySelector<HTMLImageElement>(".manual-lightbox-img")!;
	const modalCaption = dialog.querySelector<HTMLParagraphElement>(".manual-lightbox-caption")!;

	for (const img of shots) {
		if (img.dataset.lightboxBound) continue;
		img.dataset.lightboxBound = "1";
		img.title = "Click to enlarge";
		img.addEventListener("click", () => {
			modalImg.src = img.currentSrc || img.src;
			modalImg.alt = img.alt;
			const figcap = img.closest("figure")?.querySelector("figcaption")?.textContent?.trim();
			modalCaption.textContent = figcap || img.alt || "";
			modalCaption.hidden = !modalCaption.textContent;
			dialog?.showModal();
		});
	}

	syncThemeVideos();
}

/** Keeps hidden-theme looping clips paused and plays the active theme's clips when Starlight switches themes. */
function syncThemeVideos(): void {
	const videos = Array.from(document.querySelectorAll<HTMLVideoElement>("video.manual-clip"));
	if (!videos.length) return;
	const apply = () => {
		for (const v of videos) {
			const hidden = window.getComputedStyle(v).display === "none";
			if (hidden) {
				v.pause();
			} else if (v.autoplay && v.paused) {
				v.play().catch(() => {});
			}
		}
	};
	apply();
	const observer = new MutationObserver(apply);
	observer.observe(document.documentElement, { attributes: true, attributeFilter: ["data-theme"] });
}
