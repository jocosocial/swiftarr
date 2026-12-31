// Renders docs/Swiftarr/User Guide.md to 1920x1080 PNG slides for the stateroom TVs: a title slide, then one per section.
// Fails if a section has too much text to read from across a room.
// Usage: node slides.mjs [output directory]   (default docs/Output/Slides)
import { mkdir, readdir, rm } from "node:fs/promises";
import { resolve } from "node:path";
import { chromium } from "playwright";
import { loadHTML, outputDir, pageBreak, readGuide, renderMarkdown } from "./guide.mjs";

const maxFontSize = 58;
const minFontSize = 34;
const slidesDir = resolve(process.argv[2] ?? resolve(outputDir, "Slides"));

const [intro, ...sections] = (await readGuide()).replaceAll(pageBreak, "").split(/^(?=## )/m);
const names = ["Welcome"];
const slides = [`<section class="slide title"><div class="text">${renderMarkdown(intro)}</div></section>`];
for (const section of sections) {
	const [heading, ...rest] = section.split("\n");
	const name = heading.replace("## ", "").trim();
	let screenshot = "";
	const text = rest.join("\n").replace(/^<img [^>]*>$/m, (tag) => {
		screenshot = tag.replace(/ (width|align)="[^"]*"/g, "");
		return "";
	});
	names.push(name);
	slides.push(`<section class="slide"><h2>${name}</h2>
		<div class="content"><div class="text">${renderMarkdown(text)}</div>${screenshot}</div>
		<footer><b>twitarr.com</b><span>${names.length} / ${sections.length + 1}</span></footer></section>`);
}

const browser = await chromium.launch();
try {
	const page = await browser.newPage({ viewport: { width: 1920, height: 1080 } });
	await loadHTML(page, resolve(outputDir, "Slides.html"), "slides.css", slides.join("\n"));
	await mkdir(slidesDir, { recursive: true });
	// Clear the last run's slides, so a renamed or removed section doesn't leave one behind.
	for (const file of await readdir(slidesDir)) {
		if (/^\d\d .+\.png$/.test(file)) {
			await rm(resolve(slidesDir, file));
		}
	}
	for (const [index, slide] of (await page.locator(".slide").all()).entries()) {
		// Use the largest text that fits.
		const fontSize = await slide.evaluate((element, [max, min]) => {
			const text = element.querySelector(".text");
			for (let size = max; size >= min; size--) {
				text.style.fontSize = `${size}px`;
				if (text.scrollHeight <= text.clientHeight) {
					return size;
				}
			}
			return undefined;
		}, [maxFontSize, minFontSize]);
		const file = `${String(index + 1).padStart(2, "0")} ${names[index]}.png`;
		if (fontSize === undefined) {
			console.error(`${file}: too much text for one slide.`);
			process.exitCode = 1;
			continue;
		}
		await slide.screenshot({ path: resolve(slidesDir, file) });
		console.log(`${file} (${fontSize}px text)`);
	}
}
finally {
	await browser.close();
}
