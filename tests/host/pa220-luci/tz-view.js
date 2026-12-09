// Runs the PA-220 LuCI time zone module (tab of System -> System) against minimal LuCI mocks (node).
'use strict';
const fs = require('fs'), path = require('path');
const src = fs.readFileSync(path.join(__dirname, '../../../openwrt/files/target/linux/octeon/base-files/www/luci-static/resources/pa220/tz.js'), 'utf8');
String.prototype.format = function() { let a = [...arguments], i = 0; return this.replace(/%s/g, () => String(a[i++])); };
const _ = s => s;
function E(tag, attr, kids) {
	if (Array.isArray(tag)) return { tag: 'frag', kids: tag.concat(attr || []) };
	if (Array.isArray(attr) || typeof attr === 'string') { kids = attr; attr = {}; }
	return { tag, attr: attr || {}, kids: kids == null ? [] : [].concat(kids) };
}
const calls = [];
let answer = 'zone\tAsia/Hong_Kong\nposix\tHKT-8\nauto\ton\nlast\tdone Asia/Hong_Kong\n';
const xfs = { exec: (cmd, args) => { calls.push([cmd].concat(args).join(' ')); return Promise.resolve({ code: 0, stdout: args[0] === 'status' ? answer : 'time zone set', stderr: '' }); } };
const baseclass = { extend: o => o };
const handlers = [];
const ui = { createHandlerFn: (self, name, arg) => { handlers.push([name, arg]); return () => self[name](arg); }, addNotification: () => {} };
const L = { bind: (f, t) => f.bind(t) };
global.document = { getElementById: () => null };
let reloaded = false;
global.window = { location: { reload: () => { reloaded = true; } } };
const V = new Function('baseclass', 'fs', 'ui', 'L', '_', 'E', src.replace(/^'use strict';/, ''))(baseclass, xfs, ui, L, _, E);
let fail = 0;
const ok = (c, m) => { console.log((c ? 'ok   ' : 'FAIL ') + m); if (!c) fail = 1; };
const text = n => n == null ? '' : typeof n !== 'object' ? String(n) : (n.kids || []).map(text).join(' ');
V.load().then(st => {
	ok(calls[0] === '/usr/sbin/pa220-tz status --tsv', 'status call matches the ACL');
	ok(st.zone === 'Asia/Hong_Kong' && st.auto === 'on', 'tsv parsed');
	const t = text(V.render(st));
	ok(/Asia\/Hong_Kong \(HKT-8\)/.test(t) && /found Asia\/Hong_Kong/.test(t), 'zone and last lookup shown');
	ok(handlers.map(h => h[1]).join() === 'auto,enable,disable', 'buttons: auto, enable, disable');
	const acl = JSON.parse(fs.readFileSync(path.join(__dirname, '../../../openwrt/files/target/linux/octeon/base-files/usr/share/rpcd/acl.d/luci-app-pa220-tz.json'), 'utf8'))['luci-app-pa220-tz'];
	ok(handlers.every(h => acl.write.file['/usr/sbin/pa220-tz ' + h[1]]), 'every button command is in the ACL');
	ok(/chosen by hand/.test(text(V.table({ zone: 'UTC', posix: 'GMT0', auto: 'manual', last: 'skipped' }))), 'manual state text');
	ok(/failed/.test(text(V.table({ auto: 'on', last: 'failed' }))), 'failed state text');
	return V.action('auto');
}).then(() => {
	ok(calls.includes('/usr/sbin/pa220-tz auto') && calls[calls.length - 1] === '/usr/sbin/pa220-tz status --tsv', 'action runs, then refreshes');
	ok(!reloaded, 'same zone: no page reload');
	answer = answer.replace(/Asia\/Hong_Kong/g, 'Europe/Berlin');
	return V.action('enable');
}).then(() => {
	ok(reloaded, 'zone changed: page reloads (General Settings would save the old zone back)');
	process.exit(fail);
}).catch(e => { console.log('FAIL exception ' + e.stack); process.exit(1); });
