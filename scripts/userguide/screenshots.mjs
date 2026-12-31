// Retakes the User Guide screenshots against a local dev server, creating the sample content they show.
// Usage: node screenshots.mjs [server URL]   (default http://127.0.0.1:3050)
import { chromium } from "playwright";
import { fileURLToPath } from "node:url";

const server = process.argv[2] ?? "http://127.0.0.1:3050";
if (!["127.0.0.1", "localhost"].includes(new URL(server).hostname)) {
	throw new Error("This script posts sample content. Only run it against a local dev server.");
}
const outputDir = fileURLToPath(new URL("../../docs/Swiftarr/UserGuide/", import.meta.url));
const password = "password";
const threadTitle = "Best dessert on the ship?";

async function api(token, path, body) {
	const response = await fetch(`${server}/api/v3${path}`, {
		method: body === undefined ? "GET" : "POST",
		headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
		body: body === undefined ? undefined : JSON.stringify(body),
	});
	const text = await response.text();
	if (!response.ok) {
		throw new Error(`${path}: ${response.status} ${text}`);
	}
	return text ? JSON.parse(text) : undefined;
}

async function login(username) {
	const response = await fetch(`${server}/api/v3/auth/login`, {
		method: "POST",
		headers: { Authorization: `Basic ${btoa(`${username}:${password}`)}` },
	});
	if (!response.ok) {
		throw new Error(`Could not log in as ${username}: ${response.status}`);
	}
	return (await response.json()).token;
}

/** Draws a square sample photo, since the photostream has no seed images. */
async function drawPhoto(browser, sky, emoji) {
	const page = await browser.newPage({ viewport: { width: 600, height: 600 } });
	await page.setContent(`<body style="margin:0;height:600px;display:grid;place-items:center;font-size:280px;
		background:linear-gradient(${sky} 62%, #17617f 62%, #0b3b55)">${emoji}</body>`);
	const image = await page.screenshot({ type: "jpeg", quality: 90 });
	await page.close();
	return image.toString("base64");
}

/** Ship wall clock time, `days` from now. The server reads times without an offset as ship time. */
function shipTime(days, time) {
	const date = new Date(Date.now() + days * 86_400_000);
	return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, "0")}-${String(date.getDate()).padStart(2, "0")}T${time}`;
}

/** Without a theme for today, the Today page only counts the days to or from the cruise. */
async function createTheme(admin) {
	const { cruiseStartDate, portTimeZoneID } = await api(admin, "/client/settings");
	const day = (date) => Date.parse(new Intl.DateTimeFormat("en-CA", { timeZone: portTimeZoneID }).format(date));
	const cruiseDay = Math.round((day(new Date()) - day(new Date(cruiseStartDate))) / 86_400_000);
	const themes = await api(admin, "/notification/dailythemes");
	if (!themes.some((theme) => theme.cruiseDay === cruiseDay)) {
		await api(admin, "/admin/dailytheme/create", { title: "Pirate Day", info: "Wear your finest hat. Parrots welcome.", cruiseDay });
	}
}

async function createThread({ admin, james, heidi, sam }) {
	const categories = await api(james, "/forum/categories");
	const { categoryID } = categories.find((category) => category.title === "Food & Drink");
	const { forumThreads } = await api(admin, `/forum/categories/${categoryID}`);
	for (const thread of forumThreads.filter((thread) => thread.title === threadTitle)) {
		await api(admin, `/forum/${thread.forumID}/delete`, {});
	}

	const post = (text) => ({ text, images: [], postAsModerator: false, postAsTwitarrTeam: false, postAsCommunitySupport: false });
	const forum = await api(heidi, `/forum/categories/${categoryID}/create`, {
		title: threadTitle, firstPost: post("Bread pudding at the Lido Market. No further questions."),
	});
	const reply = await api(sam, `/forum/${forum.forumID}/create`, post("@james said the same thing! Who's in for seconds?"));
	for (const [token, postID, reaction] of [
		[james, forum.posts[0].postID, "❤️"],
		[sam, forum.posts[0].postID, "❤️"],
		[admin, forum.posts[0].postID, ":pirate:"],
		[heidi, reply.postID, "🍮"],
		[admin, reply.postID, "🍮"],
	]) {
		await api(token, `/forum/post/${postID}/react`, { reaction });
	}
	return forum.forumID;
}

async function createLFGs({ admin, james, heidi, sam }) {
	// The screenshots are taken as james, and Find leaves out LFGs the viewer has joined.
	const lfgs = [
		[heidi, "gaming", "Learn to play Wingspan", 1, "14:00", "16:00", "Gaming Room, Deck 3", 5, [sam]],
		[sam, "dining", "Table for eight at Canaletto", 1, "18:00", "19:30", "Canaletto, Deck 9, Aft", 8, [heidi, admin]],
		[heidi, "music", "Ukulele jam, all levels", 2, "10:00", "11:00", "Sea View Pool, Deck 9, Aft", 0, [sam]],
	];
	const titles = lfgs.map((lfg) => lfg[2]);
	const { fezzes } = await api(james, "/fez/open?hidePast=false");
	for (const fez of fezzes.filter((fez) => titles.includes(fez.title))) {
		await api(admin, `/fez/${fez.fezID}/delete`, {});
	}
	for (const [owner, fezType, title, days, start, end, location, maxCapacity, members] of lfgs) {
		const lfg = await api(owner, "/fez/create", {
			fezType, title, info: title, startTime: shipTime(days, start), endTime: shipTime(days, end),
			location, minCapacity: 2, maxCapacity, initialUsers: [],
		});
		for (const member of members) {
			await api(member, `/fez/${lfg.fezID}/join`, {});
		}
	}
}

async function createPhotos(browser, { admin, james, heidi, sam }) {
	if ((await api(james, "/photostream")).photos.length > 0) {
		return;
	}
	// One photo each, because uploads are rate limited per user.
	for (const [token, sky, emoji, locationName] of [
		[heidi, "#ff9a5a, #ffd9a0", "🌅", "On Boat"],
		[sam, "#7cc8f0, #d8f1ff", "🍹", "Pool Area"],
		[admin, "#5aa9dd, #c4e7fa", "🏝️", "Ashore"],
		[james, "#2b2d5c, #8a5a8c", "🎸", "Main Stage"],
	]) {
		await api(token, "/photostream/upload", {
			image: await drawPhoto(browser, sky, emoji), createdAt: new Date().toISOString(), locationName,
		});
	}
}

const browser = await chromium.launch();
try {
	const tokens = {};
	for (const username of ["admin", "james", "heidi", "sam"]) {
		tokens[username] = await login(username);
	}
	await createTheme(tokens.admin);
	await createLFGs(tokens);
	await createPhotos(browser, tokens);
	const forumID = await createThread(tokens);

	const context = await browser.newContext({
		viewport: { width: 440, height: 900 }, deviceScaleFactor: 2, colorScheme: "light", timezoneId: "America/Los_Angeles",
	});
	const page = await context.newPage();
	await page.goto(`${server}/login`);
	await page.fill("#username", "james");
	await page.fill("#password", password);
	await Promise.all([page.waitForURL((url) => url.pathname !== "/login"), page.click("button[type=submit]")]);

	/** Saves the top `height` CSS pixels of a page. */
	async function capture(name, path, height, prepare) {
		await page.goto(server + path, { waitUntil: "networkidle" });
		await prepare?.();
		await page.screenshot({ path: `${outputDir}${name}.png`, clip: { x: 0, y: 0, width: 440, height } });
		console.log(`${name}.png`);
	}

	await capture("today", "/", 760);
	await capture("lfg", "/lfg", 420);
	await capture("quartermastarr", "/quartermaster", 350);
	// Last, because viewing the thread clears the @mention alert the other screenshots show.
	await capture("forum", `/forum/${forumID}`, 420);
}
finally {
	await browser.close();
}
