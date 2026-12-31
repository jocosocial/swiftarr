// Renders docs/Swiftarr/User Guide.md to a printable PDF, and fails if it runs past two pages.
// Usage: node pdf.mjs [output.pdf]   (default docs/Output/User Guide.pdf)
import { resolve } from "node:path";
import { chromium } from "playwright";
import { loadHTML, outputDir, pageBreak, readGuide, renderMarkdown } from "./guide.mjs";

const maxPages = 2;
const output = resolve(process.argv[2] ?? resolve(outputDir, "User Guide.pdf"));
const body = renderMarkdown(await readGuide()).replaceAll(pageBreak, `<div class="page-break"></div>`);

const browser = await chromium.launch();
try {
	const page = await browser.newPage();
	await loadHTML(page, output.replace(/(\.pdf)?$/, ".html"), "print.css", body);
	const pdf = await page.pdf({ path: output, preferCSSPageSize: true, printBackground: true, tagged: true });
	const pages = pdf.toString("latin1").match(/\/Type\s*\/Page\b/g).length;
	console.log(`${output}: ${pages} pages`);
	if (pages > maxPages) {
		console.error(`The guide must fit on ${maxPages} pages.`);
		process.exitCode = 1;
	}
}
finally {
	await browser.close();
}
