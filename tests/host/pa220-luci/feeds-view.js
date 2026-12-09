// Runs the PA-220 LuCI feeds module (dialog of System -> Software) against minimal LuCI mocks (node).
'use strict';
const fs = require('fs'), path = require('path');
const src = fs.readFileSync(path.join(__dirname, '../../../openwrt/files/target/linux/octeon/base-files/www/luci-static/resources/pa220/feeds.js'), 'utf8');
String.prototype.format = function() { let a = [...arguments], i = 0; return this.replace(/%(?:1024\.\d)?[sdm]B?/g, () => String(a[i++])); };
const _ = s => s;
function E(tag, attr, kids) {
	if (Array.isArray(tag)) return { tag: 'frag', kids: tag.concat(attr || []) };
	if (Array.isArray(attr) || typeof attr === 'string') { kids = attr; attr = {}; }
	return { tag, attr: attr || {}, kids: kids == null ? [] : [].concat(kids) };
}
const conf = { feeds: { '.type': 'feeds', ghproxy: 'https://ghfast.top/' } };
const uci = { load: () => Promise.resolve(), get: (c, s, o) => o ? (conf[s] || {})[o] : conf[s], add: (c, t, n) => { conf[n] = { '.type': t }; } };
const opts = [];
class Opt { constructor(t, n) { this.type = t; this.name = n; this.values = []; } value(k, v) { this.values.push([k, v]); } depends() {} }
class Section { constructor(n) { this.name = n; } option(t, n, title) { const o = new Opt(t.name, n); opts.push([this.name, o]); return o; } }
let saved = 0;
class Map { constructor() {} section(t, n) { return new Section(n); } render() { return Promise.resolve(E('div', { 'class': 'cbi-map' })); } save() { saved++; return Promise.resolve(); } }
const form = { Map, NamedSection: function NamedSection() {}, ListValue: function ListValue() {}, Value: function Value() {}, Flag: function Flag() {} };
const baseclass = { extend: o => o };
let modal = null, applied = null, hidden = 0;
const ui = { createHandlerFn: () => () => {}, showModal: (t, k) => { modal = { t, k }; }, hideModal: () => { hidden++; }, addNotification: () => {}, changes: { apply: c => { applied = c; } } };
const L = { bind: (f, t) => f.bind(t) };
const feeds = 'proxy\thttps://ghfast.top/\nkmods_local\t\nimmortalwrt\t0\nkmods_known\t3\n' +
	'choice\tghfast\thttps://ghfast.top/\tCloudflare\nchoice\tgh-proxy\thttps://gh-proxy.com/\t\nchoice\tedgeone\thttps://edgeone.gh-proxy.org/\tEdgeOne\n' +
	'feed\tdistfeeds.list\thttps://downloads.openwrt.org/x/packages.adb\nfeed\tpa220-kmods.list\thttps://ghfast.top/https://github.com/a/b\n';
const xfs = { exec_direct: (c, a) => Promise.resolve(/pkgrestore/.test(c) ? restore : feeds) };
const restore = 'state\twaiting\t30\nenabled\t1\nimage\t0\nuser\t+tcpdump\nuser\t-ppp\nfailed\t+foo\nlog\tline 1\n';
const V = new Function('baseclass', 'form', 'fs', 'ui', 'uci', 'dom', 'L', '_', 'E', src.replace(/^'use strict';/, ''))(baseclass, form, xfs, ui, uci, {}, L, _, E);
let fail = 0;
const ok = (c, m) => { console.log((c ? 'ok   ' : 'FAIL ') + m); if (!c) fail = 1; };
const text = n => n == null ? '' : typeof n !== 'object' ? String(n) : (n.kids || []).map(text).join(' ');
V.render([feeds, restore]).then(el => {
	ok(el.tag === 'frag' && el.kids.length === 4, 'render: map + 3 boxes');
	ok(conf.pkgrestore && conf.pkgrestore['.type'] === 'pkgrestore', 'missing pkgrestore section created');
	const gp = opts.find(([s, o]) => o.name === 'ghproxy')[1];
	ok(gp.values.length === 5 && gp.values[0][0] === '' && gp.values[4][0] === 'custom', 'proxy dropdown: off + 3 + custom');
	ok(gp.values[1][0] === 'https://ghfast.top/', 'proxy dropdown stores the URL');
	const cu = opts.find(([s, o]) => o.name === 'ghproxy_custom')[1];
	ok(cu.validate('x', 'https://p.example/') === true && cu.validate('x', 'ftp://x') !== true, 'custom proxy validation');
	const lo = opts.find(([s, o]) => o.name === 'kmods_local')[1];
	ok(lo.validate('x', '') === true && lo.validate('x', '/srv/k') === true && lo.validate('x', 'srv') !== true, 'local feed validation');
	const t = text(el);
	ok(/waiting for the package feeds \(30 s\)/.test(t), 'state text');
	ok(/\+tcpdump -ppp/.test(t) && /\+foo/.test(t), 'recorded and failed lists');
	ok(/package list of the firmware image is missing/.test(t), 'warning without image list');
	ok(/pa220-kmods\.list/.test(t), 'feed table');
	return V.showModal();
}).then(() => {
	ok(modal && modal.t === 'Package feeds (PA-220)' && modal.k.length === 2, 'dialog: form + buttons');
	const btns = modal.k[1].kids.filter(k => k && k.tag === 'button').map(text);
	ok(btns.join() === 'Cancel,Save & Apply', 'dialog buttons: Cancel, Save & Apply');
	return V.handleSaveApply();
}).then(() => {
	ok(saved === 1 && hidden === 1 && applied === true, 'Save & Apply: map saved, dialog closed, changes applied (checked)');
	process.exit(fail);
}).catch(e => { console.log('FAIL exception ' + e.stack); process.exit(1); });
