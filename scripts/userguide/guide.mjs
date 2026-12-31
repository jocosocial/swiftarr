// Shared by pdf.mjs and slides.mjs: reads the User Guide and renders its Markdown in a browser page.
import { mkdir, readFile, writeFile } from "node:fs/promises";
import { dirname, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { marked } from "marked";

const root = fileURLToPath(new URL("../../", import.meta.url));
const docsDir = resolve(root, "docs/Swiftarr");
const emojiDir = pathToFileURL(resolve(root, "Sources/swiftarr/Resources/Assets/img/emoji/small")).href;

export const outputDir = resolve(root, "docs/Output");
export const pageBreak = "<!-- page break -->";

export function readGuide() {
	return readFile(resolve(docsDir, "User Guide.md"), "utf8");
}

/** Converts Markdown to HTML, showing custom emoji such as `:pirate:` as images. */
export function renderMarkdown(markdown) {
	return marked.parse(markdown).replace(/:([a-z-]+):/g, `<img class="emoji" src="${emojiDir}/$1.png" alt=":$1:">`);
}

/** Loads `body` styled by `stylesheet` into `page`. `htmlPath` is where to keep the HTML. */
export async function loadHTML(page, htmlPath, stylesheet, body) {
	const css = await readFile(new URL(stylesheet, import.meta.url), "utf8");
	await mkdir(dirname(htmlPath), { recursive: true });
	// Chromium only loads file:// images from a page that is itself a file.
	await writeFile(htmlPath, `<!doctype html><html lang="en"><head><meta charset="utf-8"><title>Twit-arr User Guide</title>
<base href="${pathToFileURL(docsDir).href}/"><style>${css}</style></head><body>${body}</body></html>`);
	await page.goto(pathToFileURL(htmlPath).href, { waitUntil: "load" });
	const broken = await page.evaluate(() => [...document.images].filter((image) => !image.naturalWidth).map((image) => image.src));
	if (broken.length) {
		throw new Error(`Missing images: ${broken.join(", ")}`);
	}
}
