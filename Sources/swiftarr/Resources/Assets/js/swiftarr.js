// Milliseconds to add to the browser's clock to get the server's. People whose phone shows the wrong hour often change the time
// instead of the time zone, which leaves the browser's clock an hour off. The server stamps its time on each page (data-servernow);
// the difference from the browser's clock when the page arrived is the skew. Small differences are ignored: the stamp is in
// whole seconds and the page takes time to arrive. A page shown from the browser's cache carries an old stamp, so it can't be measured
// from; it uses the skew the last freshly loaded page in this tab measured instead.
const serverClockSkewMillis = (function () {
	const storageKey = 'serverClockSkewMillis';
	const tolerance = 2 * 60 * 1000;
	let serverNow = Number(document.body?.getAttribute('data-servernow'));
	if (!serverNow) {
		return 0;
	}
	let browserNow = Date.now();
	let navigation = window.performance?.getEntriesByType?.('navigation')[0];
	if (navigation) {
		if (navigation.type == 'back_forward' || navigation.transferSize === 0) {
			// The old stamp still says the real time is no earlier than it. A remembered skew that puts 'now' before the stamp
			// is from before the clock was changed again, so drop it.
			let remembered = 0;
			try {
				remembered = Number(sessionStorage.getItem(storageKey)) || 0;
			}
			catch (error) {
			}
			return browserNow + remembered < serverNow * 1000 - tolerance ? 0 : remembered;
		}
		if (navigation.responseStart > 0) {
			browserNow = performance.timeOrigin + navigation.responseStart;
		}
	}
	let skew = serverNow * 1000 - browserNow;
	skew = Math.abs(skew) < tolerance ? 0 : skew;
	try {
		sessionStorage.setItem(storageKey, String(skew));
	}
	catch (error) {
	}
	return skew;
})();

// The real current time in milliseconds since 1970, by the server's clock. Use this, not Date.now(), for anything about ship 'now'.
function serverNowMillis() {
	return Date.now() + serverClockSkewMillis;
}

const bootstrapReady = import("/js/bootstrap.bundle.js");

// Make buttons with data-action properties post their actions when tapped.
for (let btn of document.querySelectorAll('[data-action]')) {
	let action = btn.dataset.action;
	switch (action) {
		case "laugh":
		case "like":
		case "love":
		case "favorite":
		case "follow":
		case "needsphotographer":
		case "imphotographer":
		case "reload":
		case "block":
		case "mute":
		case "muteForum": // Different than mute[User] due to code in spinnerButtonAction.
		case "pinForum":
		case "muteSeamail":
		case "muteFez":
		case "unblock":
		case "unfavorite":
		case "unmute":
		case "alertWordDelete":
		case "muteWordDelete":
		case "redirect":
		case "locationHidden":
		case "showSuccess":
			btn.addEventListener("click", spinnerButtonAction);
			break;
		case "delete": btn.addEventListener("click", deleteAction); break;
		case "eventFiltersChanged": btn.addEventListener("click", filterEvents); break;
		case "filterEventType": btn.addEventListener("click", eventFilterDropdownTappedAction); break;
		case "filterEventVenue": btn.addEventListener("click", eventVenueTappedAction); break;
		case "eventScrollToNow": btn.addEventListener("click", soonButtonTappedAction); break;
		case "filterFezDay":
		case "filterFezType":
		case "filterFezHidePast":
			dropdownButtonSetup(btn);
			btn.addEventListener("click", fezFilterDropdownTappedAction);
			break;
		case "filterPhotographerReportDay":
			dropdownButtonSetup(btn);
			btn.addEventListener("click", photographerReportDayFilterTappedAction);
			break;
		case "sortForumDirection":
			dropdownButtonSetup(btn);
			btn.addEventListener("click", forumSortDirectionDropdownTappedAction);
			break;
		case "copyText":
			if (window.isSecureContext) {
				btn.addEventListener("click", copyToClipboard);
				btn.classList.remove("d-none");
			}
			break;
		case "copyLink":
			if (window.isSecureContext) {
				btn.addEventListener("click", copyLinkToClipboard);
				btn.classList.remove("d-none");
			}
			break;
		case "addQuartermasterRow":
			btn.addEventListener("click", addQuartermasterRowAction);
			break;
	}
}

// Delegate chip clicks so live chat reaction updates work without registering new listeners.
document.addEventListener("click", async event => {
	const chip = event.target.closest("[data-reaction-chip]");
	if (!chip) return;
	event.stopPropagation();
	if (chip.disabled) return;
	const post = chip.closest("[data-postid]");
	if (post.dataset.reactionPending === "true") return;
	post.dataset.reactionPending = "true";
	const buttons = [...post.querySelectorAll("[data-reaction-chip], .reaction-picker-toggle")];
	const previousStates = buttons.map(button => button.disabled);
	for (let button of buttons) button.disabled = true;
	const path = chip.getAttribute("aria-pressed") === "true" ? chip.dataset.unreactpath : chip.dataset.reactpath;
	try {
		const response = await fetch(path, {
			method: "POST",
			headers: {"Content-Type": "application/json"},
			body: JSON.stringify({reaction: chip.dataset.reaction}),
		});
		if (!response.ok) {
			const error = await response.json();
			throw new Error(error.reason);
		}
		location.reload();
	}
	catch (error) {
		alert(error.message ?? "Could not update reaction");
	}
	finally {
		delete post.dataset.reactionPending;
		buttons.forEach((button, index) => button.disabled = previousStates[index]);
	}
});

let reactionCatalogPromise;
let reactionLabelDatabase;

/** Builds popover content with text nodes so contributor names cannot become HTML. */
function reactionPopoverContent(wrapper) {
	const content = document.createElement("div");
	const users = document.createElement("ul");
	users.className = "list-unstyled mb-0 reaction-popover-users";
	for (const user of wrapper.querySelectorAll("[data-reaction-user]")) {
		const item = document.createElement("li");
		item.textContent = user.textContent;
		users.append(item);
	}
	content.append(users);
	if (wrapper.classList.contains("reaction-chip-disabled")) {
		const explanation = document.createElement("p");
		explanation.className = "mt-2 mb-0";
		explanation.textContent = "You can't react to your own post";
		content.append(explanation);
	}
	return content;
}

/** Gives initial and live reaction chips the same hover/focus contributor popover. */
function initializeReactionPopover(chip) {
	const wrapper = chip.closest("[data-reaction-popover]");
	if (!wrapper || !chip.isConnected) return;
	chip.removeAttribute("title");
	chip.dataset.reactionLabel ??= chip.dataset.reaction;
	bootstrap.Popover.getOrCreateInstance(wrapper, {
		trigger: "hover focus", placement: "top", container: "body", html: true,
		title: () => {
			const title = document.createElement("span");
			title.textContent = chip.dataset.reactionLabel;
			return title;
		},
		content: () => reactionPopoverContent(wrapper),
	});
}

/** Resolve chip labels using the same standard dataset and server custom catalog as the picker. */
async function labelReactionChips(root) {
	const chips = [...root.querySelectorAll("[data-reaction-chip]")];
	if (root.matches?.("[data-reaction-chip]")) chips.push(root);
	if (!chips.length) return;
	try {
		// Bootstrap is loaded as a module and may not be ready when this script first runs.
		await bootstrapReady;
		for (const chip of chips) initializeReactionPopover(chip);
		const [custom, {default: Database}] = await Promise.all([
			loadReactionCatalog(), import("/js/emoji-picker-element/database.js"),
		]);
		reactionLabelDatabase ??= new Database({dataSource: "/public/emoji/data.json"});
		await Promise.all(chips.map(async chip => {
			const value = chip.dataset.reaction;
			const customEmoji = custom.find(emoji => emoji.reaction === value);
			const emoji = customEmoji ? null : await reactionLabelDatabase.getEmojiByUnicodeOrName(value);
			const label = customEmoji?.name ?? emoji?.annotation ?? value;
			if (!chip.isConnected) return;
			chip.dataset.reactionLabel = label;
			const wrapper = chip.closest("[data-reaction-popover]");
			const users = [...wrapper.querySelectorAll("[data-reaction-user]")].map(user => user.textContent);
			chip.setAttribute("aria-label", "Reaction: " + label + ". " + users.join(", "));
			const title = document.createElement("span");
			title.textContent = label;
			bootstrap.Popover.getInstance(wrapper)?.setContent({
				".popover-header": title, ".popover-body": () => reactionPopoverContent(wrapper),
			});
		}));
	} catch { /* Keep reactions usable when label data is temporarily unavailable. */ }
}

labelReactionChips(document);
// Chat replaces reaction fragments without a page reload.
new MutationObserver(records => {
	for (const record of records) {
		// A live fragment can replace a chip while its popover is open; dispose the detached anchor's overlay.
		for (const node of record.removedNodes) {
			if (node.nodeType !== Node.ELEMENT_NODE || node.isConnected) continue;
			if (node.matches("[data-reaction-popover]")) globalThis.bootstrap?.Popover.getInstance(node)?.dispose();
			for (const wrapper of node.querySelectorAll("[data-reaction-popover]")) globalThis.bootstrap?.Popover.getInstance(wrapper)?.dispose();
		}
		for (const node of record.addedNodes) {
			if (node.nodeType !== Node.ELEMENT_NODE) continue;
			labelReactionChips(node);
			if (node.matches("[data-reaction-controls]")) initializeReactionControls(node);
			for (const controls of node.querySelectorAll("[data-reaction-controls]")) initializeReactionControls(controls);
		}
	}
}).observe(document.body, {childList: true, subtree: true});

/** Load the server catalog and local picker module once, retrying after a failed load. */
function loadReactionCatalog() {
	if (!reactionCatalogPromise) {
		reactionCatalogPromise = Promise.all([import("/js/emoji-picker-element/picker.js"),
			fetch("/api/v3/client/emoji").then(response => {
				if (!response.ok) throw new Error("Could not load custom emoji");
				return response.json();
			})]).then(([, emojis]) => emojis).catch(error => {
			reactionCatalogPromise = undefined;
			throw error;
		});
	}
	return reactionCatalogPromise;
}

// Build a searchable picker on initial load or when a live chat fragment first needs one.
function initializeReactionControls(controls) {
	if (controls.dataset.reactionReady === "true") return;
	controls.dataset.reactionReady = "true";
	const disabled = controls.querySelector("[data-open-reaction-picker]")?.disabled ?? false;
	const picker = document.createElement("div");
	picker.className = "reaction-control dropdown";

	const menu = document.createElement("div");
	menu.className = "reaction-picker-menu";
	menu.setAttribute("role", "dialog");
	menu.setAttribute("aria-label", "Choose a reaction");

	let emojiPicker;
	let activeButton;
	let isSubmitting = false;

	// Submit a choice immediately for the action that opened the picker.
	async function submitReaction(reaction) {
		const post = controls.closest("[data-postid]");
		if (isSubmitting || !activeButton || post.dataset.reactionPending === "true") {
			return;
		}
		const path = activeButton.dataset.reactionpath;
		isSubmitting = true;
		post.dataset.reactionPending = "true";
		closeReactionPicker(picker);
		const buttons = [...post.querySelectorAll("[data-reaction-chip], .reaction-picker-toggle")];
		const previousStates = buttons.map(button => button.disabled);
		for (let button of buttons) {
			button.disabled = true;
		}
		try {
			const response = await fetch(path, {
				method: "POST",
				headers: {"Content-Type": "application/json"},
				body: JSON.stringify({reaction}),
			});
			if (!response.ok) {
				const error = await response.json();
				throw new Error(error.reason);
			}
			location.reload();
		}
		catch (error) {
			alert(error.message ?? "Could not update reaction");
		}
		finally {
			isSubmitting = false;
			delete post.dataset.reactionPending;
			buttons.forEach((button, index) => button.disabled = previousStates[index]);
			activeButton.focus();
		}
	}

	picker.append(menu);

	const reactButton = document.createElement("button");
	reactButton.type = "button";
	reactButton.className = "btn btn-outline-primary reaction-action reaction-picker-toggle";
	reactButton.textContent = controls.dataset.reactionLabel ?? "React";
	if (controls.dataset.reactionLabel === "+") {
		const glyph = document.createElement("span");
		glyph.className = "reaction-add-glyph";
		glyph.textContent = "+";
		glyph.setAttribute("aria-hidden", "true");
		reactButton.replaceChildren(glyph);
	}
	reactButton.disabled = disabled;
	reactButton.setAttribute("aria-label", "Add a reaction");
	reactButton.dataset.reactionAction = "react";
	reactButton.dataset.reactionpath = controls.dataset.reactpath;
	reactButton.setAttribute("aria-expanded", "false");
	reactButton.setAttribute("aria-haspopup", "dialog");
	picker.append(reactButton);
	reactButton.addEventListener("click", async event => {
		event.stopPropagation();
		if (isSubmitting || controls.closest("[data-postid]").dataset.reactionPending === "true") return;
		const isOpen = !menu.classList.contains("show");
		closeReactionPicker(picker);
		activeButton = reactButton;
		if (isOpen) {
			try {
				const emojis = await loadReactionCatalog();
				if (isSubmitting || controls.closest("[data-postid]").dataset.reactionPending === "true" || !reactButton.isConnected) return;
				if (!emojiPicker) {
					emojiPicker = document.createElement("emoji-picker");
					emojiPicker.dataSource = "/public/emoji/data.json";
					emojiPicker.i18n = {
						...emojiPicker.i18n,
						categories: {...emojiPicker.i18n.categories, custom: "Twit-arr"},
					};
					// The stock indicator assumes all category tabs fit equally across the width.
					// Use a scrollable tab strip with an indicator attached to each selected tab.
					const layoutStyle = document.createElement("style");
					layoutStyle.textContent = `
						.nav { display: flex; overflow-x: auto; overscroll-behavior-x: contain; }
						.nav-button { flex: 0 0 auto; border-bottom: 3px solid transparent; }
						.nav-button[aria-selected="true"] { border-bottom-color: var(--indicator-color); }
						.indicator-wrapper { display: none; }
						.tabpanel { overflow-x: hidden; }
						.emoji-menu { grid-template-columns: repeat(auto-fit, var(--total-emoji-size)); }
					`;
					emojiPicker.shadowRoot.append(layoutStyle);
					const arrEmoji = emojis.find(emoji => emoji.reaction === ":arr:");
					if (arrEmoji) {
						// The library exposes category labels, but no category icon option.
						// Style the custom tab inside its shadow root without modifying vendor code.
						const tabStyle = document.createElement("style");
						tabStyle.textContent = `.nav-button[data-group-id="-1"] .nav-emoji {
							font-size: 0;
							background: center / var(--category-emoji-size) no-repeat url(${JSON.stringify(arrEmoji.imageURL)});
						}`;
						emojiPicker.shadowRoot.append(tabStyle);
					}
					// Leave the subgroup unnamed so the library omits its heading, matching the built-in categories.
					emojiPicker.customEmoji = emojis.map(emoji => ({name: emoji.name,
						shortcodes: [emoji.reaction.slice(1, -1)], url: emoji.imageURL}));
					emojiPicker.addEventListener("emoji-click", event => {
						submitReaction(event.detail.unicode ?? ":" + event.detail.emoji.shortcodes[0] + ":");
					});
					menu.append(emojiPicker);
				}
			} catch (error) { alert(error.message); return; }
			menu.classList.add("show");
			// Keep the popup inside the viewport even when the + chip is near either edge.
			menu.style.left = "0px";
			menu.style.right = "auto";
			const bounds = menu.getBoundingClientRect();
			menu.style.left = Math.max(8 - bounds.left, Math.min(0, window.innerWidth - 8 - bounds.right)) + "px";
			reactButton.setAttribute("aria-expanded", "true");
			emojiPicker.shadowRoot?.querySelector("input")?.focus();
		}
	});

	controls.replaceChildren(picker);

	menu.addEventListener("keydown", event => {
		if (event.key === "Escape") {
			event.preventDefault();
			closeReactionPicker(picker);
			activeButton?.focus();
		}
	});
}

for (let controls of document.querySelectorAll("[data-reaction-controls]")) {
	initializeReactionControls(controls);
}

// WebSocket fragments contain a usable + button before their picker has been initialized.
document.addEventListener("click", event => {
	const button = event.target.closest("[data-open-reaction-picker]");
	if (!button || button.disabled) return;
	const controls = button.closest("[data-reaction-controls]");
	if (controls.closest("[data-postid]").dataset.reactionPending === "true") return;
	initializeReactionControls(controls);
	controls.querySelector(".reaction-picker-toggle").click();
});

function closeReactionPicker(picker) {
	const menu = picker.querySelector(".reaction-picker-menu");
	menu?.classList.remove("show");
	for (let button of picker.querySelectorAll(".reaction-picker-toggle")) {
		button.setAttribute("aria-expanded", "false");
	}
}

document.addEventListener("click", event => {
	const openPicker = document.querySelector(".reaction-picker-menu.show")?.closest(".reaction-control");
	if (openPicker && !openPicker.contains(event.target)) {
		closeReactionPicker(openPicker);
	}
}, true);
// Updates button state for buttons that perform a data-action
function setActionButtonsState(tappedButton, state, isRadioButton) {
	if (!tappedButton) { return }
	let spinnerElem = tappedButton.labels[0]?.querySelector(".spinner-border") ??
		tappedButton.querySelector(".spinner-border");
	if (state) {
		setTimeout(() => {
			for (let btn of tappedButton.parentElement.children) {
				if (btn.dataset.keepdisabled != "true") {
					btn.disabled = false;
				}
			}
			spinnerElem?.classList.add("d-none");
		}, 1000);
	}
	else {
		for (let btn of tappedButton.parentElement.children) {
			btn.disabled = true;
			if (isRadioButton && btn.checked && btn != tappedButton) {
				btn.checked = false;
			}
		}
		spinnerElem?.classList.remove("d-none");
	}
}

// Button handler for buttons that POST on click, spinner while processing, reload/redirect on completion, and display errors inline.
// on Button: data-actionpath="/path/to/POST/to"
//		data-istoggle="true if it toggles via POST/DELETE of its actionPath"
// 		data-errordiv="id"
// on error div: class="d-none"
// in error div: <span class="errorText"></span>
async function spinnerButtonAction() {
	let tappedButton = event.target;
	let path = tappedButton.dataset.actionpath;
	let actionStr = 'POST'
	if (tappedButton.dataset.istoggle == "true" && !tappedButton.checked) {
		actionStr = 'DELETE';
	}
	let req = new Request(path, { method: actionStr });
	let errorDiv = document.getElementById(tappedButton.dataset.errordiv);
	errorDiv?.classList.add("d-none")
	setActionButtonsState(tappedButton, false, ["like", "laugh", "love"].includes(tappedButton.dataset.action));
	try {
		var response = await fetch(req);
		if (response.ok) {
			// A console message is generated "Fetch failed loading" for operations that
			// return no content (such as 201 and 204). To silence this we pretend to care
			// about the output so that the message is not eroniously interpreted as a problem.
			// https://stackoverflow.com/questions/57477805/why-do-i-get-fetch-failed-loading-when-it-actually-worked
			await response.text();

			let eventLI = tappedButton.closest('[data-eventid]');
			switch (tappedButton.dataset.action) {
				case "like":
				case "laugh":
				case "love":
					let postElement = tappedButton.closest('[data-postid]');
					updateLikeCounts(postElement);
					break;
				case "follow":
					tappedButton.closest('[data-eventfavorite]').dataset.eventfavorite = tappedButton.checked ? "true" : "false";
					if (tappedButton.checked) {
						tappedButton.closest('[data-eventfavorite]').querySelector('.event-favorite-icon').classList.remove('d-none');
					} else {
						tappedButton.closest('[data-eventfavorite]').querySelector('.event-favorite-icon').classList.add('d-none');
					}
					break;
				case "needsphotographer":
					eventLI.dataset.needsphotographer = tappedButton.checked ? "true" : "false";
					break;
				case "imphotographer":
					eventLI.dataset.imphotographer = tappedButton.checked ? "true" : "false";
					if (tappedButton.checked) {
						eventLI.querySelector('.event-photographer-icon').classList.remove('d-none');
						eventLI.querySelector('.event-photographer-avatar').classList.remove('d-none');
						eventLI.dataset.photographercount = Number(eventLI.dataset.photographercount) + 1;
					} else {
						eventLI.querySelector('.event-photographer-icon').classList.add('d-none');
						eventLI.querySelector('.event-photographer-avatar').classList.add('d-none');
						eventLI.dataset.photographercount = Number(eventLI.dataset.photographercount) - 1;
					}
					break;
				case "reload":
					location.reload();
					break;
				case "redirect":
					let newLoc = tappedButton.dataset.successpath;
					if (newLoc != null) {
						window.location.replace(newLoc);
					}
					else {
						window.location.relace("/");
					}
					break;
				case "block":
				case "mute":
					window.location.href = "/";		// Once blocked, can't see profile anymore.
					break;
				case "unblock": acknowledgeRemovalAction(tappedButton, "unblocked"); break;
				case "unfavorite": acknowledgeRemovalAction(tappedButton, "unfavorited"); break;
				case "unmute": acknowledgeRemovalAction(tappedButton, "unmuted"); break;
				case "alertWordDelete": acknowledgeRemovalAction(tappedButton, "removed"); break;
				case "muteWordDelete": acknowledgeRemovalAction(tappedButton, "removed"); break;
				case "locationHidden":
					tappedButton.closest('[data-postid]')?.querySelector('.location-hidden-badge')
							?.classList.toggle('d-none', !tappedButton.checked);
					// The button names what clicking it will do next.
					tappedButton.labels[0].textContent = tappedButton.checked ? "Unhide" : "Hide";
					break;
				case "showSuccess":
					document.getElementById(tappedButton.dataset.successdiv)?.classList.remove("d-none");
					if (tappedButton.dataset.statustarget) {
						let statusElem = document.getElementById(tappedButton.dataset.statustarget);
						if (statusElem) {
							statusElem.innerText = tappedButton.dataset.statusvalue ?? "";
						}
					}
					tappedButton.classList.add("d-none");
					break;
			}
		}
		else {
			let responseJson = await response.json();
			throw responseJson.reason;
		}
	} catch (error) {
		if (tappedButton.dataset.istoggle == "true") {
			tappedButton.checked = !tappedButton.checked;
		}
		let errorSpan = errorDiv?.querySelector(".errortext");
		if (errorSpan) {
			errorSpan.innerText = error;
		}
		errorDiv?.classList.remove("d-none");
	} finally {
		if (tappedButton && tappedButton.parentNode) {
			setActionButtonsState(tappedButton, true);
		}
	}
}
function acknowledgeRemovalAction(btn, str) {
	let italicElem = document.createElement('i');
	italicElem.append(document.createTextNode(str));
	btn.replaceWith(italicElem);
	btn = null;
}

for (let modal of document.querySelectorAll('.modal')) {
	modal.addEventListener('show.bs.modal', event => {
		modal.querySelector('.error-display')?.classList.add("d-none");
	});
}

// When a Delete Modal is shown, stash the ID of the thing being deleted in the Delete btn.
document.getElementById('deleteModal')?.addEventListener('show.bs.modal', function (event) {
	let postElem = event.relatedTarget.closest('[data-postid]');
	let deleteBtn = event.target.querySelector('[data-delete-postid]');
	deleteBtn.setAttribute('data-delete-postid', postElem.dataset.postid);
})

// Deletes forums, forumposts, tweets, and fez posts. Delete btn handler inside Delete Modal.
async function deleteAction() {
	let postid = event.target.dataset.deletePostid;
	let deleteType = event.target.dataset.deleteType;
	let modal = event.target.closest('.modal');
	let path = "/" + deleteType + "/" + postid + "/delete";
	let req = new Request(path, { method: 'POST' });
	try {
		var response = await fetch(req);
		if (response.ok) {
			bootstrap.Modal.getInstance(modal).hide()
			let deletedPost = document.querySelector('li[data-postid="' + postid + '"]');
			if (deletedPost != null) {
				deletedPost.remove()
			}
			else {
				location.reload();
			}
		}
		else {
			let responseJson = await response.json();
			throw responseJson.reason;
		}
	}
	catch (error) {
		let errorSpan = modal?.querySelector(".errortext");
		if (errorSpan) {
			errorSpan.innerText = error;
		}
		modal?.querySelector(".error-display")?.classList.remove("d-none");
	}
}

// Make every post expand when first clicked, showing the previously hidden action bar.
document.addEventListener("click", event => {
	const post = event.target.closest(".has-action-bar");
	if (post) toggleActionBar(event, post);
});
/** Toggles actions for initial posts and posts inserted by the live message stream. */
function toggleActionBar(event, post) {
	// Action controls keep the bar open while their clicks can still reach Bootstrap's modal handlers.
	if (event.target.closest('[data-label="actionbar"], [data-reaction-chip], [data-reaction-controls], .reaction-chip-disabled')) {
		return;
	}
	let actionBar = post.querySelector('[data-label="actionbar"]');
	if (actionBar && !actionBar.classList.contains("show")) {
		var bsCollapse = new bootstrap.Collapse(actionBar, { toggle: false }).show();
		updateLikeCounts(post);
	}
	else if (actionBar && actionBar.classList.contains("show")) {
		var bsCollapse = new bootstrap.Collapse(actionBar, { toggle: false }).hide();
	}
}
// When a post is expanded, get like count details and update counts.
function updateLikeCounts(postElement) {
	let listType = postElement.closest('ul')?.dataset.listtype;
	let postid = postElement.dataset.postid;
	if (!listType || !postid) return;
	fetch("/" + listType + "/" + postid + "/details")
		.then(response => response.json())
		.then(jsonStruct => {
			let actionBar = postElement.querySelector('[data-label="actionbar"]');
			if (jsonStruct.laughs) {
				let laughspan = actionBar.querySelector('.laughtext');
				if (laughspan) {
					laughspan.textContent = (jsonStruct.laughs.length > 0 ? "\xa0\xa0" + jsonStruct.laughs.length : "");
				}
			}
			if (jsonStruct.likes) {
				let likespan = actionBar.querySelector('.liketext');
				if (likespan) {
					likespan.textContent = (jsonStruct.likes.length > 0 ? "\xa0\xa0" + jsonStruct.likes.length : "");
				}
			}
			if (jsonStruct.loves) {
				let lovespan = actionBar.querySelector('.lovetext');
				if (lovespan) {
					lovespan.textContent = (jsonStruct.loves.length > 0 ? "\xa0\xa0" + jsonStruct.loves.length : "");
				}
			}
		});
}

function dropdownButtonSetup(menuItemBtn) {
	if (menuItemBtn.classList.contains("active")) {
		let dropdownBtn = menuItemBtn.closest('.dropdown').querySelector('[data-bs-toggle="dropdown"]');
		dropdownBtn.innerHTML = menuItemBtn.innerHTML;
		dropdownBtn.dataset.selected = menuItemBtn.dataset.selection;
	}
}

function updateDropdownButton(menuItemBtn) {
	let dropdownBtn = menuItemBtn.closest('.dropdown').querySelector('[data-bs-toggle="dropdown"]');
	dropdownBtn.innerHTML = menuItemBtn.innerHTML;
	dropdownBtn.dataset.selected = menuItemBtn.dataset.selection;
	for (menuItem of dropdownBtn.parentElement.querySelectorAll('[data-action]')) {
		menuItem.classList.remove("active");
	}
	menuItemBtn.classList.add("active");
	// Show the dropdown menu button highlighted with active colors if a filter is applied that is not "all".
	if (menuItemBtn.dataset.selection !== "all") {
		dropdownBtn.classList.add("active");
	} else {
		dropdownBtn.classList.remove("active");
	}
}

function copyToClipboard() {
	let contents = document.getElementById(event.target.dataset.copyTarget).innerText;
	navigator.clipboard.writeText(contents);
	event.target.innerHTML="Copied";
}

// Copies a full, shareable link built from the current origin plus a relative path
// (data-copy-path), e.g. a permalink to a single Quartermaster item. Stops propagation so this
// doesn't also trigger an enclosing `.has-action-bar`'s click handler, which would otherwise
// collapse the action bar the button lives in right after the copy.
function copyLinkToClipboard() {
	event.stopPropagation();
	let url = window.location.origin + event.target.dataset.copyPath;
	navigator.clipboard.writeText(url);
	event.target.innerHTML = "Copied";
}

// MARK: - Quartermaster Add Item(s) form

// Each row's three fields need names unique to their position (itemName0/itemDescription0/itemImage0,
// itemName1/..., ...) -- Vapor's multipart decoder can't collect repeated same-named parts into an
// array the way a plain form-urlencoded body can, and mixing an array field into the same keyed
// container as several sibling Optional fields corrupts decoding of the array field too (see
// QuartermasterFormContent's doc comment), so the server expects discrete per-slot fields for all
// three instead. Rows can be added/removed after page load, so this renumbers every row's fields by
// current DOM position whenever the row list changes, keeping names contiguous.
function renumberQmRowInputs() {
	document.querySelectorAll("#itemRows .qm-item-row").forEach(function (row, index) {
		let nameInput = row.querySelector(".qm-item-name");
		let descInput = row.querySelector(".qm-item-description");
		let fileInput = row.querySelector(".qm-item-image");
		if (nameInput) { nameInput.name = "itemName" + index; }
		if (descInput) { descInput.name = "itemDescription" + index; }
		if (fileInput) { fileInput.name = "itemImage" + index; }
	});
}
renumberQmRowInputs();

// Clones the row <template> into the rows container, up to data-max rows. Button lookups happen by
// ID (data-container, data-template) so this works regardless of how many rows already exist.
function addQuartermasterRowAction() {
	let btn = event.currentTarget;
	let container = document.getElementById(btn.dataset.container);
	let template = document.getElementById(btn.dataset.template);
	let max = parseInt(btn.dataset.max || "10", 10);
	if (!container || !template) { return; }
	if (container.children.length >= max) { return; }
	container.appendChild(template.content.cloneNode(true));
	renumberQmRowInputs();
	if (container.children.length >= max) {
		btn.disabled = true;
	}
}

// Delegated listener for the per-row Remove buttons, since rows can be added after page load.
// Keeps at least one row -- there's always something to submit.
document.addEventListener("click", function (event) {
	let removeBtn = event.target.closest(".qm-remove-row");
	if (!removeBtn) { return; }
	let row = removeBtn.closest(".qm-item-row");
	let container = row?.parentElement;
	if (!row || !container || container.children.length <= 1) { return; }
	row.remove();
	renumberQmRowInputs();
	document.getElementById("qmAddRowBtn")?.removeAttribute("disabled");
});

// Shows/hides a Quartermaster item row's photo preview based on its current state: a newly-chosen
// file wins, then the existing server-side image (unless "Remove photo" is checked), then nothing.
function updateQmImagePreview(row) {
	let fileInput = row?.querySelector(".qm-item-image");
	let img = row?.querySelector(".qm-item-image-preview");
	if (!fileInput || !img) { return; }
	let removeCheckbox = row.querySelector(".qm-remove-item-image");
	let currentImageInput = row.querySelector(".qm-current-item-image");
	if (fileInput.files.length > 0) {
		img.src = window.URL.createObjectURL(fileInput.files[0]);
		img.classList.remove("d-none");
		if (removeCheckbox) { removeCheckbox.checked = false; }
	}
	else if (currentImageInput?.value && !removeCheckbox?.checked) {
		img.src = "/api/v3/image/thumb/" + currentImageInput.value;
		img.classList.remove("d-none");
	}
	else {
		img.src = "";
		img.classList.add("d-none");
	}
}

// Delegated listeners for per-row image controls -- rows can be added after page load, and both
// `change` events bubble, so delegation covers rows added later without extra rebinding.
document.addEventListener("change", function (event) {
	if (event.target.matches(".qm-item-image") || event.target.matches(".qm-remove-item-image")) {
		updateQmImagePreview(event.target.closest(".qm-item-row"));
	}
});
document.addEventListener("click", function (event) {
	let clearBtn = event.target.closest(".qm-item-image-clear");
	if (!clearBtn) { return; }
	let row = clearBtn.closest(".qm-item-row");
	let fileInput = row?.querySelector(".qm-item-image");
	if (fileInput) { fileInput.value = null; }
	updateQmImagePreview(row);
});

// MARK: - messagePostForm Handlers

// Updates the char/line count labels as text input fields change
for (let input of document.querySelectorAll('[data-lengthlabel]')) {
	updateInputFieldCharCounts(input);
	input.addEventListener("input", function () { updateInputFieldCharCounts(event.target); });
}
function updateInputFieldCharCounts(inputElement) {
	let label = document.getElementById(inputElement.dataset.lengthlabel);
	let maxlength = inputElement.getAttribute("maxLength");
	let maxlines = inputElement.dataset.maxlines;
	if (label != null && maxlength != null) {
		let str = inputElement.value;
		let lines = str.split(/\r\n|\r|\n/).length;
		label.innerHTML = "<span " + (str.length > maxlength ? 'class="text-danger">' : ">") + str.length + "/" + maxlength + " chars</span>";
		if (maxlines != null) {
			label.innerHTML += "&nbsp;<span " + (lines > maxlines ? 'class="text-danger">' : ">") + lines + "/" + maxlines + " lines</span>";
		}
	}
}

// scrolls tagged elements into view on first load
document.querySelector("[data-scroll-into-view]")
  ?.scrollIntoView({ behavior: "instant", block: "center" });

// Updates a photo card when its file input field changes (mostly, shows the photo selected).
for (let input of document.querySelectorAll('.image-upload-input')) {
	let card = input.closest('.card');
	updatePhotoCardState(card);
	input.addEventListener("change", function () { updatePhotoCardState(event.target.closest('.card')); })
	card.addEventListener('dragover', (event) => {
		card.classList.add('bg-secondary');
		event.preventDefault();
		event.stopPropagation();
	});
	card.addEventListener('dragleave', (event) => {
		card.classList.remove('bg-secondary');
		event.preventDefault();
		event.stopPropagation();
	});
	card.addEventListener('drop', (event) => {
		event.preventDefault();		
		card.classList.remove('bg-secondary');
		if (event.dataTransfer.files.length == 1) {
			let file = event.dataTransfer.files[0];
			if (['image/jpeg', 'image/png'].includes(file.type)) {
				let fileInputElem = card.querySelector('.image-upload-input');
				let imgElem = card.querySelector('img.img-for-upload');

				const reader = new FileReader();
				reader.onloadend = function(event) {
					imgElem.src = event.target.result;
				}
				reader.readAsDataURL(event.dataTransfer.files[0]);
				fileInputElem.files = event.dataTransfer.files;
				updatePhotoCardState(card);
			}
		}
		else if (event.dataTransfer.getData('URL')) {
			let imgElem = card.querySelector('img');
			let urlInputElem = form.querySelector('.photo-upload-url');
			let imageURL = event.dataTransfer.getData('URL');
			if (urlInputElem != null && imageURL != null) {
				imgElem.src = imageURL;
				urlInputElem.value = imageURL;
				updatePhotoCardState(card);
			}
		}
	});
}
function updatePhotoCardState(cardElement) {
	let imgElem = cardElement.querySelector('img');
	let imgContainer = cardElement.querySelector('.img-for-upload-container');
	let noImgElem = cardElement.querySelector('.no-image-marker');
	let fileInputElem = cardElement.querySelector('.image-upload-input');
	let externalPhotoElem = cardElement.querySelector('input[type="hidden"].external-photo-url');
	let serverPhotoElem = cardElement.querySelector('input[type="hidden"].current-server-photo');
	let imageSwapButton = cardElement.querySelector('.twitarr-image-swap');
	let imageRemoveButton = cardElement.querySelector('.twitarr-image-remove');
	let imageVisible = true;
	if (fileInputElem.files.length > 0) {
		imgElem.src = window.URL.createObjectURL(fileInputElem.files[0]);
		imgContainer.style.display = "block";
		noImgElem.style.display = "none";
		if (externalPhotoElem) {
			externalPhotoElem.value = "";
		}
		if (serverPhotoElem) {
			serverPhotoElem.value = "";
		}
	}
	else if (externalPhotoElem?.value) {
		imgElem.src = externalPhotoElem.value;
		imgContainer.style.display = "block";
		noImgElem.style.display = "none";
	} 
	else if (serverPhotoElem?.value) {
		if (serverPhotoElem.value.startsWith('/api/v3') || serverPhotoElem.value.startsWith('/avatar')) {
			imgElem.src = serverPhotoElem.value;
		}
		else {
			imgElem.src = "/api/v3/image/thumb/" + serverPhotoElem.value;
		}
		imgContainer.style.display = "block";
		noImgElem.style.display = "none";
	}
	else {
		imgContainer.style.display = "none";
		noImgElem.style.display = "block";
		imageRemoveButton.disabled = true
		imageVisible = false;
	}
	if (imageSwapButton) {
		imageSwapButton.disabled = !imageVisible;
	}
	if (imageRemoveButton) {
		imageRemoveButton.disabled = !imageVisible;
	}
	let nextCard = cardElement.nextElementSibling;
	if (nextCard != null && nextCard.classList.contains("card")) {
		nextCard.style.display = imgContainer.style.display;
	}
}

// In photo cards, handles 'remove' button.
for (let btn of document.querySelectorAll('.twitarr-image-remove')) {
	btn.addEventListener("click", removeUploadImage);
}
function removeUploadImage() {
	let cardElement = event.target.closest('.card');
	let nextCard = cardElement;
	while (nextCard = cardElement.nextElementSibling) {
		if (!nextCard.classList.contains("card")) {
			break;
		}
		cardElement.querySelector('.image-upload-input').files = nextCard.querySelector('.image-upload-input').files;
		cardElement.querySelector('input[type="hidden"]').value = nextCard.querySelector('input[type="hidden"]').value;
		updatePhotoCardState(cardElement);
		cardElement = nextCard;
	}
	cardElement.querySelector('.image-upload-input').value = null;
	cardElement.querySelectorAll('input[type="hidden"]').forEach((elem) => { elem.value = ""; });
	updatePhotoCardState(cardElement);
}

// Handles photo card 'swap' button, which swaps image N with N-1.
for (let btn of document.querySelectorAll('.twitarr-image-swap')) {
	btn.addEventListener("click", swapUploadImage);
}
function swapUploadImage() {
	let cardElement = event.target.closest('.card');
	let prevCard = cardElement.previousElementSibling;
	let curFiles = cardElement.querySelector('.image-upload-input').files;
	let curServerFile = cardElement.querySelector('input[type="hidden"]').value
	cardElement.querySelector('.image-upload-input').files = prevCard.querySelector('.image-upload-input').files;
	cardElement.querySelector('input[type="hidden"]').value = prevCard.querySelector('input[type="hidden"]').value;
	prevCard.querySelector('.image-upload-input').files = curFiles;
	prevCard.querySelector('input[type="hidden"]').value = curServerFile;
	updatePhotoCardState(prevCard);
	updatePhotoCardState(cardElement);
}

// For all form submits that display an error alert on fail but load a new page on success.
for (let form of document.querySelectorAll('form.ajax')) {
	form.addEventListener("submit", function (event) { submitAJAXForm(form, event); });
}
async function submitAJAXForm(formElement, event) {
	if (!formElement.classList.contains('ajax')) {
		return;
	}
	let submitter = event.submitter;
	let spinnerElem = submitter?.querySelector(".spinner-border") ??
			formElement.querySelector('[type="submit"] .spinner-border') ?? formElement.querySelector(".spinner-border");
	event.preventDefault();
	try {
		spinnerElem?.classList.remove("d-none");
		var uploadBody = new FormData(formElement);
		if (submitter?.name) {
			uploadBody.append(submitter.name, submitter.value);
		}
		if (formElement.classList.contains('fileupload')) {
			uploadBody = formElement.querySelector('input[type=file]').files[0];
		}
		else if (!formElement.querySelector('input[type=file]')) {
			// For forms without file inputs, use URL-encoded instead of multipart/form-data
			// to avoid MultipartKit parsing issues with simple text/checkbox forms.
			uploadBody = new URLSearchParams(uploadBody);
		}
		formElement.querySelector('.alert-danger')?.classList.add("d-none");
		formElement.querySelector('.alert-success')?.classList.add("d-none");
		let response = await fetch(formElement.action, { method: 'POST', body: uploadBody });
		if (response.status < 300) {
			let locationHeader = response.headers.get('Location');
			let successURL = (locationHeader && locationHeader.startsWith('/seamail'))
				? locationHeader
				: formElement.dataset.successurl;
			if (!successURL) {
				location.reload();
				return;
			}
			if (successURL == "createdFez") {
				let data = await response.json();
				location.assign("/lfg/" + data.fezID);
				return;
			}
			if (successURL == "createdPrivateEvent") {
				let data = await response.json();
				location.assign("/privateevent/" + data.fezID);
				return;
			}
			if (successURL == "message") {
				let data = await response.json();
				let successAlert = formElement.querySelector('.alert-success');
				let field = formElement.dataset.successfield;
				let valueElem = successAlert?.querySelector("[data-success-value]");
				if (successAlert && valueElem && field && data[field] != null) {
					valueElem.textContent = data[field];
					successAlert.classList.remove("d-none");
				}
				formElement.reset();
				spinnerElem?.classList.add("d-none");
				return;
			}
			formElement.reset();
			for (let elem of formElement.querySelectorAll('textarea,input.text')) {
				elem.value = "";
				updateInputFieldCharCounts(elem);
			}
			if (successURL == "reset") {
				formElement.querySelector('.twitarr-image-remove')?.click();
				formElement.querySelector('.alert-success')?.classList.remove("d-none")
				spinnerElem?.classList.add("d-none");
			}
			else {
				location.assign(successURL);
				spinnerElem?.classList.add("d-none");
			}
		}
		else {
			let newloc = response.headers.get('Location');
			if (newloc != null) {
				formElement.classList.remove("ajax");
				formElement.setAttribute("action", newloc);
				formElement.submit();
				return;
			}
			let data = await response.json();
			let alertElement = formElement.querySelector('.alert-danger');
			if (alertElement) {
				alertElement.innerHTML = "<b>Error:</b> " + data.reason;
				alertElement.classList.remove("d-none");
				spinnerElem?.classList.add("d-none");
			}
		}
	}
	catch (e) {
		let alertElement = formElement.querySelector('.alert-danger');
		alertElement.innerHTML = "<b>Error:</b> " + this.statusText;
		alertElement.classList.remove("d-none");
		spinnerElem?.classList.add("d-none");
	}
}

// Post forms with a Preview button: renders the current post text the way it will look once posted, without posting it.
for (let btn of document.querySelectorAll('button[data-previewaction]')) {
	btn.addEventListener("click", showPostPreview);
}
// The newest preview request of each Preview button. Clicking again aborts the older request, so only the newest one
// updates the preview, the spinner and the error alert.
const postPreviewRequests = new WeakMap();
async function showPostPreview(event) {
	let previewButton = event.currentTarget;
	postPreviewRequests.get(previewButton)?.abort();
	let request = new AbortController();
	postPreviewRequests.set(previewButton, request);
	let isNewestRequest = () => postPreviewRequests.get(previewButton) === request;

	let formElement = previewButton.closest('form');
	let previewRegion = document.getElementById(previewButton.getAttribute('aria-controls'));
	let previewItem = previewRegion.closest('li');
	let previewBody = previewRegion.querySelector('[data-previewbody]');
	let statusElem = formElement.querySelector('[data-previewstatus]');
	let alertElement = formElement.querySelector('.alert-danger');
	let spinnerElem = previewButton.querySelector('.spinner-border');
	alertElement?.classList.add("d-none");
	spinnerElem?.classList.remove("d-none");
	statusElem.textContent = "Loading preview";
	try {
		let body = new URLSearchParams({ postText: formElement.querySelector('textarea[name="postText"]').value });
		let response = await fetch(previewButton.dataset.previewaction, { method: 'POST', body: body, signal: request.signal });
		if (!response.ok) {
			let data = await response.json().catch(() => null);
			let reason = typeof data?.reason === "string" ? data.reason.trim() : "";
			throw new Error(reason || response.statusText.trim() || `Preview failed with HTTP status ${response.status}.`);
		}
		let html = await response.text();
		if (!isNewestRequest()) {
			return;
		}
		previewBody.innerHTML = html;
		previewItem.classList.remove("d-none");
		previewItem.scrollIntoView({ block: "nearest" });
		statusElem.textContent = "Preview updated";
	}
	catch (e) {
		if (!isNewestRequest()) {
			return;
		}
		// Hide the last preview, so that it can't pass for a preview of the current text.
		previewItem.classList.add("d-none");
		previewBody.replaceChildren();
		statusElem.textContent = "";
		if (alertElement) {
			alertElement.innerHTML = "<b>Error:</b> ";
			alertElement.append(e.message || "Preview failed.");
			alertElement.classList.remove("d-none");
		}
	}
	finally {
		if (isNewestRequest()) {
			postPreviewRequests.delete(previewButton);
			spinnerElem?.classList.add("d-none");
		}
	}
}

// MARK: - Schedule Page Handlers

// Apply the locally saved event type and following filters to the list of events.
if (new URL(document.location).pathname == "/events") {
	let onlyFollowing = false;
	if (localStorage.getItem('eventFollowingFilterState') == 'true') {
		document.getElementById("eventFollowingFilter").classList.add('active');
		onlyFollowing = true;
	}
	let category = localStorage.getItem('eventCategoryFilterState');
	if (category) {
		let menuElement = document.getElementById("eventFilterMenuItems").querySelector(`[data-selection="${category}"]`);
		if (menuElement) {
			updateDropdownButton(menuElement);
		}
	}
	let ageRating = localStorage.getItem('eventAgeRatingFilterState');
	if (ageRating) {
		let menuElement = document.getElementById("ageRatingMenuItems").querySelector(`[data-selection="${ageRating}"]`);
		if (menuElement) {
			updateDropdownButton(menuElement);
		}
	}
	for (let listItem of document.querySelectorAll('[data-eventid]')) {
		let hideEvent = (onlyFollowing && listItem.dataset.eventfavorite == "false") ||
			(category && category != "all" && category != listItem.dataset.eventcategory) ||
			(ageRating && ageRating != "all" && (ageRating == "unrated" ? listItem.dataset.agerating != "" : ageRating != listItem.dataset.agerating))
		if (hideEvent && listItem.classList.contains("show")) {
			listItem.classList.remove("show");
		}
		else if (!hideEvent && !listItem.classList.contains("show")) {
			listItem.classList.add("show");
		}
	}
}

// Every 15 secs, update the 'Soon' and 'Now' banners on the event cells.
if (document.querySelector('[data-cruiseday]') != null) {
	function updateEventBanners() {
		let now = scheduleNowSeconds();
		for (let listItem of document.querySelectorAll('[data-eventid]')) {
			let eventStart = Number(listItem.getAttribute('data-starttime'));
			let eventEnd = Number(listItem.getAttribute('data-endtime'));
			if (now >= eventStart && now < eventEnd) {
				listItem.classList.remove("event-soon-badge");
				listItem.classList.add("event-now-badge");
			}
			else if (now >= eventStart - 30 * 60 && now < eventStart) {
				listItem.classList.remove("event-now-badge");
				listItem.classList.add("event-soon-badge");
			}
			else {
				listItem.classList.remove("event-soon-badge");
				listItem.classList.remove("event-now-badge");
			}
		}
	}
	updateEventBanners();
	if ((new URL(document.location)).searchParams.get('now') != null) {
		scrollToCurrentEvent();
	}
	let timerFn = setInterval(updateEventBanners, 15000);
}

// The current time, in seconds since 1970, for comparing with event start and end times. These are all real instants, so no
// time zone math is needed and the browser's time zone doesn't matter. Outside the sailing, the server's data-nowoffset moves
// 'now' onto the matching moment of the sailing week, so the schedule can be tested year-round.
function scheduleNowSeconds() {
	let offsetElement = document.querySelector('[data-nowoffset]');
	let offsetSeconds = offsetElement ? (Number(offsetElement.getAttribute('data-nowoffset')) || 0) : 0;
	return serverNowMillis() / 1000 + offsetSeconds;
}

function soonButtonTappedAction() {
	if (!scrollToCurrentEvent()) {
		window.location.href = "/events?now";
	}
}

function scrollToCurrentEvent() {
	let now = scheduleNowSeconds();
	for (let listItem of document.querySelectorAll('[data-eventid]')) {
		let eventStart = Number(listItem.getAttribute('data-starttime'));
		let eventEnd = Number(listItem.getAttribute('data-endtime'));
		// Skip long (2h+) informational entries like daily themes.
		if (now <= eventEnd && (eventEnd - eventStart) / 60 <= 120) {
			listItem.scrollIntoView({ block: "center" });
			return true;
		}
	}
	return false;
}

function eventFilterDropdownTappedAction(event) {
	updateDropdownButton(event.target);
	filterEvents();
}

// The venue filter is applied by the server, so reload /events with the chosen venue, keeping the other query parameters.
function eventVenueTappedAction(event) {
	let url = new URL(document.location);
	let venue = event.currentTarget.dataset.selection;
	if (venue) {
		url.searchParams.set("location", venue);
	}
	else {
		url.searchParams.delete("location");
	}
	window.location.href = url.toString();
}

function filterEvents() {
	let onlyFollowing = document.getElementById("eventFollowingFilter").classList.contains("active")
	let category = document.getElementById("eventFilterMenu").dataset.selected;
	let ageRating = document.getElementById("ageRatingMenu").dataset.selected;
	let shutternaut = document.getElementById("shutternautMenu")?.dataset.selected || "all";
	let dayCheckboxes = document.getElementById("cruiseDayButtonGroup").querySelectorAll('input');
	let selectedDays = [];
	for (let checkbox of dayCheckboxes) {
		if (checkbox.checked) {
			selectedDays.push(checkbox.dataset.cruiseday);
		}
	}
	for (let listItem of document.querySelectorAll('[data-eventid]')) {
		var shutternautHide = false;
		switch (shutternaut) {
			case "all": break;
			case "needsPhotographer": 
				shutternautHide = listItem.dataset.needsphotographer == "false" || listItem.dataset.photographercount > 0; 
			break;
			case "hasphotographer": shutternautHide = listItem.dataset.photographercount == 0; break;
			case "nophotographer": shutternautHide = listItem.dataset.photographercount > 0; break;
			case "imphotographer": shutternautHide = listItem.dataset.imphotographer == "false"; break;
		}		
		let hideEvent = (onlyFollowing && listItem.dataset.eventfavorite == "false") ||
			(category && category != "all" && category != listItem.dataset.eventcategory) ||
			(ageRating && ageRating != "all" && (ageRating == "unrated" ? listItem.dataset.agerating != "" : ageRating != listItem.dataset.agerating)) ||
			(selectedDays.length > 0 && !selectedDays.includes(listItem.dataset.cruiseday)) ||
			shutternautHide;
		if ((hideEvent && listItem.classList.contains("show")) || (!hideEvent && !listItem.classList.contains("show"))) {
			bootstrap.Collapse.getOrCreateInstance(listItem).toggle();
		}
	}
	localStorage.setItem('eventFollowingFilterState', onlyFollowing.toString());
	localStorage.setItem('eventCategoryFilterState', category);
	localStorage.setItem('eventAgeRatingFilterState', ageRating);
}

// MARK: - Fez Handlers

function fezFilterDropdownTappedAction(event) {
	updateDropdownButton(event.target);
	applyFezSearchFilters();
}

function applyFezSearchFilters() {
	let queryString = ""

	let typeSelection = document.getElementById("fezTypeFilterMenu").dataset.selected;
	if (typeSelection != "all") {
		queryString = "?type=" + typeSelection;
	}

	let daySelection = document.getElementById("fezDayFilterMenu").dataset.selected;
	if (daySelection != "all") {
		if (queryString.length > 0) {
			queryString = queryString + "&cruiseday=" + daySelection;
		}
		else {
			queryString = "?cruiseday=" + daySelection;
		}
	}

	let hidePastSelection = document.getElementById("fezHidePastFilterMenu").dataset.selected;
	if (hidePastSelection != "default") {
		if (queryString.length > 0) {
			queryString = queryString + "&hidePast=" + hidePastSelection;
		}
		else {
			queryString = "?hidePast=" + hidePastSelection;
		}
	}
	window.location.href = window.location.href.split("?")[0] + queryString;
}

function photographerReportDayFilterTappedAction(event) {
	updateDropdownButton(event.target);
	applyPhotographerReportDayFilter();
}

function applyPhotographerReportDayFilter() {
	let url = new URL(window.location.href);
	url.searchParams.delete("start");
	url.searchParams.delete("limit");
	let daySelection = document.getElementById("photographerReportDayFilterMenu").dataset.selected;
	if (daySelection == "all") {
		url.searchParams.delete("cruiseday");
	} else {
		url.searchParams.set("cruiseday", daySelection);
	}
	window.location.href = url.toString();
}

// MARK: - Forum Handlers

function forumSortDirectionDropdownTappedAction(event) {
	updateDropdownButton(event.target);
	applyForumDirection();
}

function applyForumDirection() {
	let orderSelection = document.getElementById("forumOrderMenu").dataset.selected;
    let url = new URL(window.location.href);
    let params = url.searchParams;

    if (orderSelection === "default") {
        params.delete("order");
    } else {
        params.set("order", orderSelection);
    }

    window.location.href = url.origin + url.pathname + (params.toString() ? "?" + params.toString() : "");
}

// Populates username completions for a partial username. Works on any `input.user-autocomplete`. Suggestions go in the element whose id is
// in the input's data-suggestions (default 'name_suggestions'). data-nameusage picks what choosing a suggestion does:
//   "seamail": adds the user to the seamail participant list.
//   "fill": puts "@username" in the input (the field stays free text, so the suggestions are only a help).
for (let userSearch of document.querySelectorAll('input.user-autocomplete')) {
let userSearchAPICallTimeout = null;
userSearch.addEventListener('input', function (event) {
	if (userSearchAPICallTimeout) {
		clearTimeout(userSearchAPICallTimeout);
	}
	userSearchAPICallTimeout = setTimeout(() => {
		userSearchAPICallTimeout = null;
		let searchString = userSearch.value?.replace(/^@/, '').replace(/\s+/g, '');
		if (searchString.length < 2) { return }
		fetch("/seamail/usernames/search/" + encodeURIComponent(searchString))
			.then(response => response.json())
			.then(userHeaders => {
				let suggestionDiv = document.getElementById(userSearch.dataset.suggestions || 'name_suggestions');
				suggestionDiv.innerHTML = "";
				if (userSearch.dataset.nameusage == "fill") {
					for (let user of userHeaders) {
						let item = document.createElement('button');
						item.type = 'button';
						item.className = 'list-group-item list-group-item-action';
						item.textContent = "@" + user.username + " " + user.displayName;
						item.addEventListener('click', function () {
							userSearch.value = "@" + user.username;
							suggestionDiv.innerHTML = "";
						});
						suggestionDiv.append(item);
					}
					return;
				}
				for (user of userHeaders) {
					let listItem = document.getElementById('potentialMemberTemplate').content.firstElementChild.cloneNode(true);
					listItem.dataset.userid = user.userID;
					listItem.dataset.username = user.username;
					listItem.querySelector('.username-here').innerHTML = ["@", user.username, " <b>", user.displayName, "</b>"].join('');
					suggestionDiv.append(listItem);
					let checkbox = listItem.querySelector('.btn-check');
					if (checkbox != null) {
						checkbox.dataset.actionpath = checkbox.dataset.actionpath + user.userID;
						checkbox.dataset.errordiv = "waitlisterror_" + user.userID;
						listItem.querySelector('.error-display').id = "waitlisterror_" + user.userID;
						if (userSearch.dataset.nameusage == "seamail") {
							checkbox.addEventListener('click', addToNamedParticipants);
						}
						else {
							checkbox.addEventListener('click', spinnerButtonAction);
						}
					}
					let anchorButton = listItem.querySelector('.append-userid-to-href')
					if (anchorButton != null) {
						anchorButton.href = anchorButton.href + user.userID;
					}
				}
			})

	}, 200);
})
}

function addToNamedParticipants(event) {
	let listItem = event.target.closest('li');
	let participantsDiv = document.getElementById('named_participants');
	for (index = 0; index < participantsDiv.children.length; ++index) {
		if (participantsDiv.children[index].dataset.userid == listItem.dataset.userid) {
			return;
		}
	}
	let divCopy = listItem.cloneNode(true);
	divCopy.querySelector('.button-title-here').innerText = "Remove";
	participantsDiv.append(divCopy);
	updateParticipantFormElement(participantsDiv);
	divCopy.addEventListener('click', function (event) {
		divCopy.remove();
		updateParticipantFormElement(participantsDiv);
	});
}

function updateParticipantFormElement(participantsDiv) {
	let names = [];
	for (index = 1; index < participantsDiv.children.length; ++index) {
		names.push(participantsDiv.children[index].dataset.userid);
	}
	let hiddenFormElem = document.getElementById('participants_hidden');
	hiddenFormElem.value = names;
}

function syncSeamailCreatorName() {
	let creatorName = document.getElementById('seamailCreatorName');
	if (!creatorName) {
		return;
	}
	let selected = document.querySelector('input[name="postAs"]:checked')?.value;
	let name = creatorName.dataset.usernameSelf;
	if (selected === 'moderator') {
		name = creatorName.dataset.usernameModerator;
	}
	else if (selected === 'twitarrteam') {
		name = creatorName.dataset.usernameTwitarrteam;
	}
	else if (selected === 'communitysupport') {
		name = creatorName.dataset.usernameCommunitysupport;
	}
	creatorName.textContent = '@' + name;
}
for (let radio of document.querySelectorAll('input[name="postAs"]')) {
	radio.addEventListener('change', syncSeamailCreatorName);
}

// MARK: - User Profile Handlers

// In Edit User Avatar photo card, handles 'Reset and 'Default' buttons
for (let btn of document.querySelectorAll('.twitarr-image-reset')) {
	btn.addEventListener("click", resetAvatarImage);
}
function resetAvatarImage() {
	let cardElement = event.target.closest('.card');
	cardElement.querySelector('.image-upload-input').value = null
	let hiddenElem = cardElement.querySelector('input[type="hidden"]');
	hiddenElem.value = hiddenElem.dataset.originalvalue;
	updatePhotoCardState(cardElement);
}
for (let btn of document.querySelectorAll('.twitarr-image-default')) {
	btn.addEventListener("click", setDefaultAvatarImage);
}
function setDefaultAvatarImage() {
	let cardElement = event.target.closest('.card');
	cardElement.querySelector('.image-upload-input').value = null
	let hiddenElem = cardElement.querySelector('input[type="hidden"]');
	hiddenElem.value = hiddenElem.dataset.defaultvalue;
	updatePhotoCardState(cardElement);
}

document.getElementById('imageCarouselModal')?.addEventListener('show.bs.modal', function (event) {
	let pageImg = event.relatedTarget.querySelector('img');
	let modalImg = event.target.querySelector('.swiftarr-closeup-image');
	if (pageImg && modalImg) {
		modalImg.src = pageImg.src.replace("thumb", "full");
	}
})

// It would be really nice if we could easily break this out into a time-only script. But since
// we don't have a pattern for that yet I'm not looking to re-invent the wheel just yet.
window.addEventListener('DOMContentLoaded', function () {
	if (document.getElementById('browserTimeDisplay')) {
		browserTime = new Date();
		// Format to match the server's "MMMM dd 'at' hh:mm a" followed by the UTC offset ("GMT-4")
		// https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Intl/DateTimeFormat/formatToParts
		var formatter = new Intl.DateTimeFormat('en-us', {
			month: 'long',
			day: '2-digit',
			hour: '2-digit', // Match server's hh (2-digit hour)
			minute: '2-digit',
			hour12: true,
			timeZoneName: 'shortOffset' // Match the server's offset label
		});
		// Build format string to match server's localized output
		// Example: "December 20 at 11:47 AM GMT-5"
		var parts = formatter.formatToParts(browserTime);
		var month = '', day = '', hour = '', minute = '', dayPeriod = '', timeZoneName = '';
		for (var i = 0; i < parts.length; i++) {
			var part = parts[i];
			if (part.type === 'month') {
				month = part.value;
			} else if (part.type === 'day') {
				day = part.value;
			} else if (part.type === 'hour') {
				hour = part.value;
			} else if (part.type === 'minute') {
				minute = part.value;
			} else if (part.type === 'dayPeriod') {
				dayPeriod = part.value;
			} else if (part.type === 'timeZoneName') {
				timeZoneName = part.value;
			}
		}
		var formattedTime = month + ' ' + day + ' at ' + hour + ':' + minute + ' ' + dayPeriod + ' ' + timeZoneName;
		document.getElementById('browserTimeDisplay').innerHTML = formattedTime;
	}
})

// Keep the planner's edge shadows in sync with its horizontal scroll position.
let dayPlannerScrollFrame = document.querySelector(".dayplanner-scroll-frame");
let dayPlannerScroll = dayPlannerScrollFrame == null ? null : dayPlannerScrollFrame.querySelector(".dayplanner-scroll");
if (dayPlannerScrollFrame != null && dayPlannerScroll != null) {
	const updateDayPlannerScrollShadows = function () {
		let maxScrollLeft = dayPlannerScroll.scrollWidth - dayPlannerScroll.clientWidth;
		dayPlannerScrollFrame.classList.toggle("can-scroll-left", dayPlannerScroll.scrollLeft > 1);
		dayPlannerScrollFrame.classList.toggle(
			"can-scroll-right",
			maxScrollLeft > 1 && dayPlannerScroll.scrollLeft < maxScrollLeft - 1
		);
	};
	dayPlannerScroll.addEventListener("scroll", updateDayPlannerScrollShadows, { passive: true });
	window.addEventListener("resize", updateDayPlannerScrollShadows);
	window.addEventListener("load", updateDayPlannerScrollShadows);
	updateDayPlannerScrollShadows();
}

// MARK: - Day Planner 
let table = document.querySelector('[data-daystart]');
let dayStart = table == null ? null : new Date(table.getAttribute('data-daystart') * 1000);
let dayEnd =  table == null ? null : new Date(table.getAttribute('data-dayend') * 1000);
if (dayStart != null && dayEnd != null) {
	updateTimeHorizRule(true);
	let timerFn = setInterval(updateTimeHorizRule, 60000, false);
}

function updateTimeHorizRule(isPageLoad) {
	let timeRow = document.querySelector(".currentTimeLine");
	let currentDate = new Date(serverNowMillis());
	if (currentDate > dayStart && currentDate < dayEnd) {
		timeRow.classList.remove("d-none");
		var rowIndex = Math.floor((currentDate - dayStart) / (1000 * 30 * 60));
		let row = table.querySelector("tbody").children[rowIndex];
		let horizRuleOffset = row.offsetTop + row.offsetHeight * ((currentDate - dayStart) / (1000 * 30 * 60) - rowIndex) - 2;
		timeRow.style.setProperty("top", horizRuleOffset + "px");
		if (isPageLoad) {
			let scrollIndex = Math.max(rowIndex - 2, 0);
			window.scrollTo({ top: document.getElementById(`dayPlannerRow${scrollIndex}`).offsetTop, left: 0, behavior: "instant"});
		}
	}
	else {
		timeRow.classList.add("d-none");
		if (isPageLoad) {
			window.scrollTo({ top: document.getElementById("dayPlannerRow16").offsetTop, left: 0, behavior: "instant"});
		}
	}
}
