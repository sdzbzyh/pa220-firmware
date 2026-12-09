'use strict';
'require baseclass';
'require form';
'require fs';
'require ui';
'require uci';
'require dom';

// PA-220 package feeds and package restore (sdzbzyh build).
// Settings: /etc/config/pa220, sections "feeds" and "pkgrestore".
// /etc/init.d/pa220-feeds rewrites the apk feed lists when pa220 is applied.
// Not a page of its own (r23+): System -> Software has a button
// "Package feeds (PA-220)..." (luci-patches/0002) that calls showModal().

function tsv(text) {
	return String(text || '').split(/\n/).filter(function(l) {
		return l.length;
	}).map(function(l) {
		return l.split(/\t/);
	});
}

function exec(cmd, args) {
	return fs.exec(cmd, args).then(function(res) {
		if (res.code !== 0)
			throw new Error(((res.stderr || '') + (res.stdout || '')).trim() || cmd);
		return res.stdout || '';
	});
}

function table(head, rows) {
	return E('table', { 'class': 'table' }, [
		E('tr', { 'class': 'tr table-titles' }, head.map(function(h) {
			return E('th', { 'class': 'th left' }, h);
		}))
	].concat(rows.map(function(r) {
		return E('tr', { 'class': 'tr' }, r.map(function(c) {
			return E('td', { 'class': 'td left' }, c);
		}));
	})));
}

var testText = {
	'ok': _('OK'),
	'bad-content': _('answered, but not with a package index (proxy error page?)')
};

function testResult(r) {
	if (testText[r])
		return testText[r];
	if (/^error-/.test(r))
		return _('failed (uclient-fetch exit code %s)').format(r.substr(6));
	return r;
}

var stateText = {
	idle: _('nothing to do'),
	pending: _('queued, starts at boot'),
	waiting: _('waiting for the package feeds'),
	installing: _('installing'),
	removing: _('removing'),
	done: _('done'),
	failed: _('some packages could not be restored'),
	disabled: _('disabled')
};

return baseclass.extend({
	load: function() {
		return Promise.all([
			fs.exec_direct('/usr/sbin/pa220-feeds', [ 'show', '--tsv' ]).catch(function() { return ''; }),
			fs.exec_direct('/usr/sbin/pa220-pkgrestore', [ 'status', '--tsv' ]).catch(function() { return ''; }),
			uci.load('pa220')
		]);
	},

	renderFeeds: function(rows) {
		var feeds = rows.filter(function(r) { return r[0] == 'feed'; });
		if (!feeds.length)
			return E('p', {}, _('No feed lists found.'));
		return table([ _('File'), _('Repository') ], feeds.map(function(r) {
			return [ r[1], E('code', {}, r.slice(2).join('\t')) ];
		}));
	},

	handleTest: function(names, ev) {
		var btn = ev.currentTarget,
		    out = document.getElementById('pa220-feeds-test'),
		    rows = [];

		btn.disabled = true;
		dom.content(out, E('p', { 'class': 'spinning' }, _('Testing…')));

		return names.reduce(function(p, name) {
			return p.then(function() {
				dom.content(out, E('p', { 'class': 'spinning' }, _('Testing %s…').format(name)));
				return exec('/usr/sbin/pa220-feeds', [ 'test', '--tsv', name ]).then(function(stdout) {
					tsv(stdout).forEach(function(r) {
						rows.push([ r[0], testResult(r[2]), r[3] + ' s', '%1024.1mB'.format(+r[4] || 0) ]);
					});
				}).catch(function(e) {
					rows.push([ name, e.message, '-', '-' ]);
				});
			});
		}, Promise.resolve()).then(function() {
			dom.content(out, rows.length
				? table([ _('Connection'), _('Result'), _('Time'), _('Downloaded') ], rows)
				: E('p', {}, _('No kernel module feed is known for this build (local build).')));
			btn.disabled = false;
		});
	},

	handleRestore: function(action) {
		return exec('/usr/sbin/pa220-pkgrestore', [ action ]).then(function(out) {
			ui.addNotification(null, E('p', {}, out.trim()), 'info');
			window.setTimeout(function() { location.reload(); }, 1500);
		}).catch(function(e) {
			ui.addNotification(null, E('p', {}, e.message), 'danger');
		});
	},

	renderRestore: function(rows) {
		var st = rows.filter(function(r) { return r[0] == 'state'; })[0] || [ 'state', 'idle', '' ],
		    image = (rows.filter(function(r) { return r[0] == 'image'; })[0] || [])[1] == '1',
		    pick = function(k) {
			return rows.filter(function(r) { return r[0] == k; }).map(function(r) { return r[1]; });
		    },
		    user = pick('user'), pending = pick('pending'), failed = pick('failed'), log = pick('log'),
		    word = st[1], detail = st[2] || '',
		    text = stateText[word] || word,
		    pkgList = function(l) {
			return l.length ? E('code', {}, l.join(' ')) : E('em', {}, _('none'));
		    };

		if (word == 'waiting' && detail)
			text += ' (' + _('%s s').format(detail) + ')';
		else if (detail)
			text += ': ' + detail;

		var body = [
			table([ _('Item'), _('Value') ], [
				[ _('State'), text ],
				[ _('Recorded for the next upgrade'), pkgList(user) ],
				[ _('Pending'), pkgList(pending) ],
				[ _('Failed'), pkgList(failed) ]
			])
		];

		if (!image)
			body.push(E('p', { 'class': 'alert-message warning' },
				_('The package list of the firmware image is missing (it is saved at the first boot after an install or system upgrade with this feature), so nothing is recorded yet. It starts working after the next system upgrade.')));

		body.push(E('div', { 'class': 'cbi-page-actions', 'style': 'text-align:left' }, [
			E('button', {
				'type': 'button',
				'class': 'btn cbi-button cbi-button-apply',
				'disabled': (failed.length || pending.length) ? null : true,
				'click': ui.createHandlerFn(this, 'handleRestore', 'retry')
			}, _('Retry now')),
			' ',
			E('button', {
				'type': 'button',
				'class': 'btn cbi-button cbi-button-reset',
				'disabled': (failed.length || pending.length) ? null : true,
				'click': ui.createHandlerFn(this, 'handleRestore', 'clear')
			}, _('Forget pending and failed'))
		]));

		if (log.length)
			body.push(E('details', {}, [
				E('summary', {}, _('Log')),
				E('pre', { 'style': 'white-space:pre-wrap' }, log.join('\n'))
			]));

		return E('div', { 'class': 'cbi-section' }, [
			E('h3', {}, _('Package restore status')),
			E('div', {}, body)
		]);
	},

	render: function(data) {
		var feedRows = tsv(data[0]),
		    restoreRows = tsv(data[1]),
		    choices = feedRows.filter(function(r) { return r[0] == 'choice'; }),
		    known = +((feedRows.filter(function(r) { return r[0] == 'kmods_known'; })[0] || [])[1] || 0),
		    m, s, o;

		if (!uci.get('pa220', 'feeds'))
			uci.add('pa220', 'feeds', 'feeds');
		if (!uci.get('pa220', 'pkgrestore'))
			uci.add('pa220', 'pkgrestore', 'pkgrestore');

		m = this.map = new form.Map('pa220', null,
			_('Where apk (System → Software) gets packages. OpenWrt 25.12.6 official feeds provide all user-space packages; kernel modules must come from the pa220 kernel module feed of this very build, because only those fit its kernel. coolsnowwolf/lede packages (opkg/.ipk, different kernel) cannot be installed on this firmware.'));

		s = m.section(form.NamedSection, 'feeds', 'feeds', _('Feeds'));

		o = s.option(form.ListValue, 'ghproxy', _('GitHub proxy'),
			_('The pa220 kernel module feed is hosted on GitHub releases. If GitHub is slow or blocked, download it through a proxy. Packages stay safe: apk still checks this build\'s signature and every package hash.'));
		o.value('', _('Off (direct connection)'));
		choices.forEach(function(c) {
			o.value(c[2], c[1] + ' – ' + c[2] + (c[3] ? ' (' + c[3] + ')' : ''));
		});
		o.value('custom', _('Custom…'));

		o = s.option(form.Value, 'ghproxy_custom', _('Custom proxy prefix'),
			_('Put in front of the GitHub URL, e.g. %s').format('<code>https://proxy.example/</code>https://github.com/…'));
		o.depends('ghproxy', 'custom');
		o.placeholder = 'https://proxy.example/';
		o.rmempty = false;
		o.validate = function(id, v) {
			return /^https?:\/\/[^\s\/]+/.test(v) ? true : _('Must start with http:// or https://');
		};

		o = s.option(form.Value, 'kmods_local', _('Local kernel module feed'),
			_('Directory on this device or HTTP URL in the LAN that contains kmods-a … kmods-d (offline package pa220-openwrt-rN-kmods.tar.gz from the release page; on the command line: pa220-feeds import FILE). Overrides GitHub and the proxy. Leave empty to use GitHub.'));
		o.placeholder = '/srv/pa220-kmods  /  http://192.168.1.10/pa220-kmods';
		o.validate = function(id, v) {
			return (!v || /^(\/|https?:\/\/)/.test(v)) ? true : _('An absolute path or an http(s) URL');
		};

		o = s.option(form.Flag, 'immortalwrt', _('ImmortalWrt 25.12 feeds'),
			_('Extra packages and LuCI apps from ImmortalWrt (same 25.12 base). Tagged: a package is only taken from there when asked for explicitly, e.g. %s. ImmortalWrt kernel modules do not fit this kernel.').format('<code>apk add luci-app-xxx@immortalwrt</code>'));
		o.rmempty = false;

		s = m.section(form.NamedSection, 'pkgrestore', 'pkgrestore', _('Reinstall packages after a system upgrade'),
			_('Packages you install or remove with apk are recorded. After a system upgrade with "keep settings" the same changes are applied again in the background as soon as the feeds answer.'));

		o = s.option(form.Flag, 'enabled', _('Enabled'));
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.Value, 'timeout', _('Wait for the feeds at most (seconds)'));
		o.datatype = 'uinteger';
		o.placeholder = '3600';

		var names = [ 'direct' ].concat(choices.map(function(c) { return c[1]; }));
		if (uci.get('pa220', 'feeds', 'ghproxy_custom'))
			names.push('custom');

		return m.render().then(L.bind(function(mapEl) {
			return E([], [
				mapEl,
				E('div', { 'class': 'cbi-section' }, [
					E('h3', {}, _('Active feed lists')),
					E('p', {}, _('After saving, use Update lists… on this page.')),
					this.renderFeeds(feedRows)
				]),
				E('div', { 'class': 'cbi-section' }, [
					E('h3', {}, _('Test the kernel module feed')),
					E('p', {}, _('Downloads the package index of the pa220 kernel module feed directly and through every proxy (saved settings).')),
					E('button', {
						'type': 'button',
						'class': 'btn cbi-button cbi-button-action',
						'disabled': known ? null : true,
						'click': ui.createHandlerFn(this, 'handleTest', names)
					}, _('Start test')),
					E('div', { 'id': 'pa220-feeds-test' })
				]),
				this.renderRestore(restoreRows)
			]);
		}, this));
	},

	// the dialog opened from System -> Software
	showModal: function() {
		var self = this;
		return this.load().then(function(data) {
			return self.render(data);
		}).then(function(el) {
			ui.showModal(_('Package feeds (PA-220)'), [
				el,
				E('div', { 'class': 'button-row' }, [
					E('button', { 'type': 'button', 'class': 'btn cbi-button-neutral', 'click': ui.hideModal }, _('Cancel')),
					' ',
					E('button', {
						'type': 'button',
						'class': 'btn cbi-button-positive',
						'click': ui.createHandlerFn(self, 'handleSaveApply')
					}, _('Save & Apply'))
				])
			], 'cbi-modal');
		});
	},

	handleSaveApply: function() {
		return this.map.save(null, true).then(function() {
			ui.hideModal();
			return ui.changes.apply(true);
		}).catch(function(e) {
			ui.addNotification(null, E('p', {}, e.message), 'danger');
		});
	}
});
