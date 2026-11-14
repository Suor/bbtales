// The game's UI page in jsdom, driven by the game over stdin/stdout (bb-ui/src/jsdom.rs
// has the protocol). Everything the page does happens inside one of the game's
// messages; between them this process blocks on stdin, so the page's own tasks (timers,
// animation frames, inserted scripts) run only on the game's ticks, as the original's
// UI ran on the game's thread.
//
// Coherent's native half is emulated as bb-ui/src/host/bootstrap.js does for Chromium:
// `window.engine` exists before coherent.js runs, every `engine.call` blocks until the
// game has run it, and the game's calls into the page nest inside it.
//
// Time is virtual: Date, performance.now, setTimeout/setInterval and
// requestAnimationFrame follow the page's clock, which only ticks move.
'use strict';
const fs = require('fs');
const vm = require('vm');
const { JSDOM, VirtualConsole } = require('jsdom');

const MAIN = 'coui://ui/main.html';

// ---- the wire ----

let pending = '';
const chunk = Buffer.alloc(1 << 16);

function readLine() {
	for (;;) {
		const newline = pending.indexOf('\n');
		if (newline >= 0) {
			const line = pending.slice(0, newline);
			pending = pending.slice(newline + 1);
			return line;
		}
		let n;
		try {
			n = fs.readSync(0, chunk, 0, chunk.length, null);
		} catch (e) {
			if (e.code === 'EAGAIN') continue;
			throw e;
		}
		if (n === 0) process.exit(0); // the game is gone
		pending += chunk.toString('utf8', 0, n);
	}
}

function send(message) {
	const bytes = Buffer.from(JSON.stringify(message) + '\n');
	for (let off = 0; off < bytes.length; ) {
		try {
			off += fs.writeSync(1, bytes, off);
		} catch (e) {
			if (e.code !== 'EAGAIN') throw e;
		}
	}
}

// Wait for the game's answer to what was just sent, running its calls into the page
// that come first (nested in ours).
function waitFor(key) {
	for (;;) {
		const message = JSON.parse(readLine());
		if (key in message) return message[key];
		handle(message);
	}
}

function consoleLine(level, text) {
	send({ console: [level, String(text)] });
}

function fetchText(url) {
	send({ file: String(url) });
	return waitFor('text');
}

// ---- the page ----

let dom = null;
let window = null;
let context = null;

// The page's clock, ms since it opened.
let now = 0;
const epoch = Date.now();
let timerSeq = 0;
const timers = new Map(); // id -> {id, due, order, fn, args, every}
let frameCallbacks = [];
let frameSeq = 0;

function stackOf(e) {
	return e && e.stack ? String(e.stack) : String(e);
}

function reportUncaught(e) {
	consoleLine('uncaught', stackOf(e));
}

// Run page code as a task of its own: what it throws is uncaught.
function task(fn, args) {
	try {
		fn.apply(window, args || []);
	} catch (e) {
		reportUncaught(e);
	}
}

function installClock(w) {
	w.setTimeout = function (fn, delay, ...args) {
		const id = ++timerSeq;
		if (typeof fn === 'string') fn = new w.Function(fn);
		timers.set(id, { id, due: now + Math.max(0, Number(delay) || 0), order: id, fn, args });
		return id;
	};
	w.setInterval = function (fn, delay, ...args) {
		const id = ++timerSeq;
		if (typeof fn === 'string') fn = new w.Function(fn);
		const every = Math.max(1, Number(delay) || 0);
		timers.set(id, { id, due: now + every, order: id, fn, args, every });
		return id;
	};
	w.clearTimeout = w.clearInterval = function (id) {
		timers.delete(id);
	};
	w.requestAnimationFrame = function (fn) {
		const id = ++frameSeq;
		frameCallbacks.push({ id, fn });
		return id;
	};
	w.cancelAnimationFrame = function (id) {
		frameCallbacks = frameCallbacks.filter((f) => f.id !== id);
	};
	w.performance.now = () => now;
	w.__bbClock = () => epoch + now;
	// A Date of the page's realm whose present is the page's clock.
	vm.runInContext(`(function () {
		var RealDate = Date;
		function BBDate(a, b, c, d, e, f, g) {
			if (!(this instanceof BBDate)) return new RealDate(__bbClock()).toString();
			switch (arguments.length) {
				case 0: return new RealDate(__bbClock());
				case 1: return new RealDate(a);
				default: return new RealDate(a, b, c === undefined ? 1 : c, d || 0, e || 0, f || 0, g || 0);
			}
		}
		BBDate.prototype = RealDate.prototype;
		BBDate.now = function () { return __bbClock(); };
		BBDate.UTC = RealDate.UTC;
		BBDate.parse = RealDate.parse;
		Date = BBDate;
	})();`, context);
}

// Run the timers due by `until`, earliest first, then one round of animation frames.
function advance(ms) {
	const until = now + ms;
	for (let guard = 0; guard < 100000; guard++) {
		let next = null;
		for (const t of timers.values()) {
			if (t.due <= until && (next === null || t.due < next.due || (t.due === next.due && t.order < next.order))) next = t;
		}
		if (next === null) break;
		now = Math.max(now, next.due);
		if (next.every) {
			next.due += next.every;
			next.order = ++timerSeq;
		} else {
			timers.delete(next.id);
		}
		task(next.fn, next.args);
		runInserted();
	}
	now = until;
	const frames = frameCallbacks;
	frameCallbacks = [];
	for (const f of frames) {
		task(f.fn, [now]);
		runInserted();
	}
}

// ---- inserted scripts and stylesheets ----
//
// A `<script src>` the page inserts runs after the code that inserted it, in insertion
// order (as Coherent ran them, bb-ui/src/host/script_order.js), then fires its load
// event (Modern Hooks waits for the last one's); an inserted stylesheet `<link>` gets its
// text as a `<style>` beside it.

const insertedQueue = [];
const seen = new WeakSet();

function runScript(source, url) {
	const script = new vm.Script(source, { filename: url });
	script.runInContext(context);
}

function classicScript(node) {
	const type = node.getAttribute('type');
	return type === null || type === '' || /^\s*(text|application)\/(x-)?(java|ecma)script\s*$/i.test(type);
}

function watchInsertions(w) {
	const proto = w.Node.prototype;
	for (const name of ['appendChild', 'insertBefore', 'replaceChild']) {
		const original = proto[name];
		proto[name] = function (node) {
			const result = original.apply(this, arguments);
			if (node && node.nodeType === 1 && !seen.has(node) && node.isConnected) {
				const tag = node.tagName;
				if (tag === 'SCRIPT' && node.hasAttribute('src') && classicScript(node)) {
					seen.add(node);
					// A copy of a script still waiting to run runs right after it: Coherent
					// loaded the URL once for both (Nested Tooltips registers its setup.js
					// twice, and the second copy resets what the hooks between saved).
					let at = insertedQueue.length;
					for (let i = 0; i < insertedQueue.length; i++) if (insertedQueue[i].src === node.src) at = i + 1;
					insertedQueue.splice(at, 0, node);
				} else if (tag === 'LINK' && /stylesheet/i.test(node.rel || '') && node.href) {
					seen.add(node);
					addStyle(node.href, node);
				}
			}
			return result;
		};
	}
	Object.defineProperty(w, '__bbScriptsPending', { get: () => insertedQueue.length });
}

let styling = null; // the stylesheet being parsed, for jsdom's complaints

// Which of the page's CSS is applied (BB_UI_JS_CSS): `full`; `0`, none; by default only
// the rules' `display`, `visibility` and `overflow`, which is what the UI's scripts
// read back (`:visible`, `.css('display')`, the scroll bars' overflow check). jsdom's
// style cascade walks every rule on each getComputedStyle, and the game's ~2100 rules
// made a battle's frames several times slower.
const CSS = process.env.BB_UI_JS_CSS || 'shown';

function shownOnly(text) {
	let out = '';
	text = text.replace(/\/\*[\s\S]*?\*\//g, '');
	for (const [, selector, body] of text.matchAll(/([^{}]+)\{([^{}]*)\}/g)) {
		const kept = body.split(';').filter((d) => /^\s*(display|visibility|overflow(-[xy])?)\s*:/i.test(d));
		if (kept.length && !/^\s*@/.test(selector)) out += `${selector.trim()} { ${kept.join('; ')} }\n`;
	}
	return out;
}

function addStyle(url, after) {
	if (CSS === '0') return;
	let text = fetchText(url);
	if (text === null) {
		consoleLine('error', `stylesheet not found: ${url}`);
		return;
	}
	if (CSS !== 'full') text = shownOnly(text);
	const style = window.document.createElement('style');
	style.setAttribute('data-href', url);
	style.textContent = text;
	styling = url;
	if (after && after.parentNode) after.parentNode.insertBefore(style, after.nextSibling);
	else window.document.head.appendChild(style);
	styling = null;
}

function runInserted() {
	while (insertedQueue.length) {
		const node = insertedQueue.shift();
		const url = node.src;
		const source = fetchText(url);
		if (source === null) {
			consoleLine('error', `script not found: ${url}`);
			task(() => node.dispatchEvent(new window.Event('error')));
			continue;
		}
		Object.defineProperty(window.document, 'currentScript', { configurable: true, get: () => node });
		try {
			runScript(source, url);
		} catch (e) {
			reportUncaught(e);
		} finally {
			delete window.document.currentScript;
		}
		task(() => node.dispatchEvent(new window.Event('load')));
	}
}

// ---- layout ----
//
// jsdom lays nothing out: sizes and positions are 0. What the UI needs of them is
// shimmed here (see UI_VARIANTS.md for the list).

function installLayoutShims(w) {
	// jQuery's :visible is "has a box"; here, displayed (no `display: none` up the tree).
	w.__bbDisplayed = function (el) {
		for (let e = el; e && e.nodeType === 1; e = e.parentElement) {
			if (w.getComputedStyle(e).display === 'none') return false;
		}
		return !!(el && el.isConnected);
	};
	// Images never load in jsdom: each image given a source fires its load event on the
	// next tick, as if it had loaded (the loading screen fades in on it).
	const loads = (img) => {
		const src = img.getAttribute('src');
		if (src) w.setTimeout(() => img.getAttribute('src') === src && img.dispatchEvent(new w.Event('load')), 0);
	};
	const setAttribute = w.Element.prototype.setAttribute;
	w.Element.prototype.setAttribute = function (name) {
		const result = setAttribute.apply(this, arguments);
		if (this instanceof w.HTMLImageElement && String(name).toLowerCase() === 'src') loads(this);
		return result;
	};
	const src = Object.getOwnPropertyDescriptor(w.HTMLImageElement.prototype, 'src');
	Object.defineProperty(w.HTMLImageElement.prototype, 'src', {
		configurable: true,
		get: src.get,
		set(value) {
			src.set.call(this, value);
			loads(this);
		},
	});
	// Computed styles are kept until the document changes: jsdom computes each from
	// scratch, and the UI asks for the same element's again and again (each event log
	// line makes the scroll bars measure themselves).
	const computed = CSS === 'full' ? w.getComputedStyle : shownStyle(w);
	let cache = new WeakMap();
	const changes = new w.MutationObserver(() => {});
	changes.observe(w.document, { subtree: true, childList: true, attributes: true, characterData: true });
	w.getComputedStyle = function (el, pseudo) {
		if (pseudo) return computed.apply(this, arguments);
		if (changes.takeRecords().length) cache = new WeakMap();
		let style = cache.get(el);
		if (style === undefined) {
			style = computed.call(this, el);
			cache.set(el, style);
		}
		return style;
	};
	w.HTMLCanvasElement.prototype.getContext = function () {
		return null;
	};
	w.scrollTo = w.scroll = w.scrollBy = function () {};
	w.HTMLElement.prototype.scrollIntoView = function () {};
	w.HTMLMediaElement.prototype.play = function () {
		return Promise.resolve();
	};
	w.HTMLMediaElement.prototype.pause = function () {};
	w.HTMLMediaElement.prototype.load = function () {};
}

// getComputedStyle when only the rules' display, visibility and overflow apply (CSS
// above): those from the matching rules (by specificity, then order) or the inline
// style, the rest from the inline style alone, as jsdom gives them then. jsdom's own
// matched every rule against the element and took ~150 µs a call; the UI makes ~10 a
// frame in a battle.
const SHOWN = ['display', 'visibility', 'overflow', 'overflow-x', 'overflow-y'];
const BLOCK = new Set(['ADDRESS', 'ARTICLE', 'ASIDE', 'BLOCKQUOTE', 'BODY', 'DIV', 'DL', 'FIELDSET', 'FIGURE',
	'FOOTER', 'FORM', 'H1', 'H2', 'H3', 'H4', 'H5', 'H6', 'HEADER', 'HR', 'HTML', 'MAIN', 'NAV', 'OL', 'P', 'PRE',
	'SECTION', 'TABLE', 'UL', 'DD', 'DT']);
const HIDDEN = new Set(['HEAD', 'SCRIPT', 'STYLE', 'LINK', 'META', 'TITLE']);

function specificity(selector) {
	const s = selector.replace(/\([^)]*\)/g, '');
	const ids = (s.match(/#[\w-]+/g) || []).length;
	const classes = (s.match(/(\.[\w-]+|\[[^\]]*\]|:(?!:)[\w-]+)/g) || []).length;
	const tags = (s.replace(/(#|\.|:+)[\w-]+|\[[^\]]*\]/g, ' ').match(/[a-z][\w-]*/gi) || []).length;
	return ids * 1e6 + classes * 1e3 + tags;
}

// What an element must have for `selector` to match it: a class, else the id, else the
// tag of its last compound, or '*'.
function keyOf(selector) {
	const last = selector.split(/\s*[\s>+~]\s*/).pop().replace(/\([^)]*\)|\[[^\]]*\]|::?[\w-]+/g, '');
	const cls = /\.([\w-]+)/.exec(last);
	if (cls) return '.' + cls[1];
	const id = /#([\w-]+)/.exec(last);
	if (id) return '#' + id[1];
	const tag = /^[a-z][\w-]*/i.exec(last);
	return tag ? tag[0].toLowerCase() : '*';
}

function shownStyle(w) {
	let indexed = -1;
	let rules = new Map(); // the key of a selector's last compound (keyOf) -> its rules
	function index() {
		const sheets = w.document.styleSheets;
		if (sheets.length === indexed) return;
		indexed = sheets.length;
		rules = new Map();
		let order = 0;
		for (const sheet of sheets) {
			let list;
			try {
				list = sheet.cssRules;
			} catch (e) {
				continue;
			}
			for (const rule of list) {
				if (!rule.selectorText || !rule.style) continue;
				const decls = {};
				let any = false;
				for (const name of SHOWN) {
					const value = rule.style.getPropertyValue(name);
					if (value) {
						decls[name] = { value, important: rule.style.getPropertyPriority(name) === 'important' };
						any = true;
					}
				}
				if (!any) continue;
				for (const selector of rule.selectorText.split(',')) {
					const key = keyOf(selector.trim());
					if (!rules.has(key)) rules.set(key, []);
					rules.get(key).push({ selector: selector.trim(), weight: specificity(selector), order: order++, decls });
				}
			}
		}
	}
	function candidates(el) {
		const keys = ['*', el.tagName.toLowerCase()];
		if (el.id) keys.push('#' + el.id);
		for (const c of el.classList) keys.push('.' + c);
		return keys.flatMap((k) => rules.get(k) || []);
	}
	function cascaded(el, name) {
		let best = null;
		for (const r of candidates(el)) {
			const d = r.decls[name];
			if (!d) continue;
			let hit;
			try {
				hit = el.matches(r.selector);
			} catch (e) {
				hit = false;
			}
			if (!hit) continue;
			if (best === null || d.important > best.d.important || (d.important === best.d.important && (r.weight > best.r.weight || (r.weight === best.r.weight && r.order > best.r.order)))) {
				best = { r, d };
			}
		}
		const inline = el.style.getPropertyValue(name);
		if (inline && !(best && best.d.important)) return inline;
		return best ? best.d.value : '';
	}
	function value(el, name) {
		if (name === 'display') return cascaded(el, name) || (HIDDEN.has(el.tagName) ? 'none' : BLOCK.has(el.tagName) ? 'block' : el.tagName === 'LI' ? 'list-item' : 'inline');
		if (name === 'visibility') {
			const own = cascaded(el, name);
			if (own && own !== 'inherit') return own;
			return el.parentElement ? value(el.parentElement, name) : 'visible';
		}
		if (name === 'overflow') {
			const x = value(el, 'overflow-x'), y = value(el, 'overflow-y');
			return x === y ? x : cascaded(el, name) || x;
		}
		if (name === 'overflow-x' || name === 'overflow-y') {
			const own = cascaded(el, name);
			if (own) return own;
			const both = cascaded(el, 'overflow');
			return both ? both.split(/\s+/)[name === 'overflow-x' ? 0 : 1] || both : 'visible';
		}
		return el.style.getPropertyValue(name);
	}
	const hyphenate = (name) => (name === 'cssFloat' ? 'float' : name.replace(/[A-Z]/g, (c) => '-' + c.toLowerCase()));
	return function (el) {
		index();
		const values = new Map();
		const get = (name) => {
			let v = values.get(name);
			if (v === undefined) {
				v = value(el, name);
				values.set(name, v);
			}
			return v;
		};
		const style = {
			getPropertyValue: (name) => get(String(name).toLowerCase()),
			getPropertyPriority: () => '',
			item: () => '',
			length: 0,
			cssText: '',
		};
		return new Proxy(style, {
			get(target, key) {
				if (key in target || typeof key !== 'string') return target[key];
				return get(hyphenate(key));
			},
		});
	};
}

// ---- the engine ----

// A JS value as the original hands it to a script (bootstrap.js's toWire).
function toWire(value) {
	if (value === undefined || value === null) return null;
	if (typeof value === 'number') return isFinite(value) ? value : -2147483648;
	if (typeof value === 'function') return [];
	if (Array.isArray(value)) return value.map(toWire);
	if (typeof value === 'object') {
		const object = {};
		for (const key of Object.keys(value)) object[key] = toWire(value[key]);
		return object;
	}
	return value;
}

let depth = 0; // the game's calls into the page running now

function installEngine(w) {
	const engine = {
		SendMessage(...args) {
			send({ call: toWire(args) });
			const reply = waitFor('reply');
			const id = args[1];
			const e = w.engine;
			// Answered in a later task, as in the original (bootstrap.js's answer()).
			if (reply.result !== undefined) w.setTimeout(() => e._Result(id, reply.result), 0);
			else if (reply.noValue) w.setTimeout(() => e._Result(id), 0);
			else if (reply.errors) w.setTimeout(() => e._OnError(id, reply.errors), 0);
			else if (e._ActiveRequests) delete e._ActiveRequests[id];
		},
		TriggerEvent() {},
		BindingsReady() {
			engine._OnReady();
		},
		RemoveOnHandler() {},
		__observeLifetime() {},
		translate: (text) => text,
	};
	w.engine = engine;
}

// A game's call into the page: an error it throws goes to coherent.js's _ThrowError,
// as Coherent's did (it logs an Error through console.error).
function runEntry(entry) {
	depth++;
	try {
		if (entry[0] === 't') return window.engine._trigger.apply(window.engine, entry.slice(1));
	} catch (e) {
		const engine = window.engine;
		if (e instanceof window.Error && engine && typeof engine._ThrowError === 'function') {
			try {
				engine._ThrowError(e);
			} catch (ignored) {}
		} else {
			reportUncaught(e);
		}
	} finally {
		depth--;
	}
	return null;
}

function evaluate(code) {
	depth++;
	try {
		const value = vm.runInContext(code, context, { filename: 'bbtales-js' });
		return { ok: toJsonValue(value) };
	} catch (e) {
		return { error: stackOf(e) };
	} finally {
		depth--;
	}
}

function toJsonValue(value) {
	try {
		const text = JSON.stringify(value === undefined ? null : value);
		return text === undefined ? null : JSON.parse(text);
	} catch (e) {
		return String(value);
	}
}

function load() {
	const virtualConsole = new VirtualConsole();
	for (const level of ['log', 'info', 'warn', 'error', 'debug']) {
		virtualConsole.on(level, (...args) => consoleLine(level, args.map(String).join(' ')));
	}
	virtualConsole.on('jsdomError', (e) => {
		if (e.type === 'unhandled-exception') consoleLine('uncaught', stackOf(e.cause || e));
		else if (e.type === 'css-parsing') consoleLine('jsdom', `${e.message} ${styling || ''}: ${e.cause && e.cause.message}`);
		else consoleLine('jsdom', e.message);
	});
	// The page without its scripts and stylesheets: they run and load below, in order,
	// each under its own URL (stack traces, coverage).
	let html = fetchText(MAIN).replace(/^\uFEFF/, '').replace(/<!--[\s\S]*?-->/g, '');
	const scripts = [];
	html = html.replace(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi, (all, attrs, body) => {
		const src = /\bsrc\s*=\s*"([^"]*)"/i.exec(attrs);
		scripts.push(src ? { src: src[1] } : { body });
		return '';
	});
	const styles = [];
	html = html.replace(/<link\b[^>]*>/gi, (all) => {
		const href = /\bhref\s*=\s*"([^"]*)"/i.exec(all);
		if (/stylesheet/i.test(all) && href) styles.push(href[1]);
		return '';
	});
	dom = new JSDOM(html, {
		url: MAIN,
		runScripts: 'dangerously',
		virtualConsole,
	});
	window = dom.window;
	context = dom.getInternalVMContext();
	installClock(window);
	installLayoutShims(window);
	installEngine(window);
	for (const href of styles) addStyle(new URL(href, MAIN).href, null);
	watchInsertions(window);
	for (const s of scripts) {
		depth++;
		try {
			if (s.src) {
				const url = new URL(s.src, MAIN).href;
				const source = fetchText(url);
				if (source === null) consoleLine('error', `script not found: ${url}`);
				else runScript(source, url);
			} else {
				runScript(s.body, MAIN);
			}
		} catch (e) {
			reportUncaught(e);
		} finally {
			depth--;
		}
	}
	runInserted();
	return null;
}

// ---- the game's messages ----

// What `message` asks for; its value.
function serve(message) {
	if ('run' in message) return toJsonValue(runEntry(message.run));
	if ('eval' in message) return evaluate(message.eval);
	if ('tick' in message) {
		depth++;
		try {
			advance(Number(message.tick) || 0);
		} finally {
			depth--;
		}
		return null;
	}
	if ('load' in message) return load();
	if ('exit' in message) process.exit(0);
	throw new Error('unknown message: ' + JSON.stringify(message));
}

// A game's call into the page while the page waits on the game: nested, so the
// microtasks it queues wait for the outermost call to end, as in a browser.
function handle(message) {
	send({ done: serve(message) });
}

// Promise callbacks (microtasks) run once the stack is empty: let them, and the
// scripts they insert, before the game hears that the call is done.
function settle() {
	return new Promise((resolve) => setImmediate(resolve));
}

(async () => {
	for (;;) {
		const value = serve(JSON.parse(readLine()));
		await settle();
		runInserted();
		send({ done: value });
	}
})();
