'use strict';
'require baseclass';
'require fs';
'require ui';

// PA-220 automatic time zone (sdzbzyh build): runs /usr/sbin/pa220-tz.
// Not a page of its own (r23+): a tab of System -> System -> System
// Properties (luci-patches/0001) renders load() + render().

function status() {
	return fs.exec('/usr/sbin/pa220-tz', [ 'status', '--tsv' ]).then(function(res) {
		var st = {};
		(res.stdout || '').split('\n').forEach(function(l) {
			var i = l.indexOf('\t');
			if (i > 0)
				st[l.substring(0, i)] = l.substring(i + 1);
		});
		return st;
	}).catch(function(e) {
		return { error: e.message };
	});
}

function run(arg) {
	return fs.exec('/usr/sbin/pa220-tz', [ arg ]).then(function(res) {
		var out = ((res.stdout || '') + (res.stderr || '')).trim();
		if (res.code !== 0)
			throw new Error(out || _('Time zone lookup failed'));
		return out;
	});
}

function row(label, value) {
	return E('tr', { 'class': 'tr' }, [
		E('td', { 'class': 'td left', 'style': 'width:33%' }, label),
		E('td', { 'class': 'td left' }, value)
	]);
}

var autoText = {
	on: _('on'),
	off: _('off'),
	manual: _('on, but the zone was chosen by hand – not changed')
};

function lastText(l) {
	if (!l || l == 'none')
		return _('not run yet (runs once the internet is reachable)');
	if (l == 'failed')
		return _('failed: no lookup service answered with a known zone');
	if (l == 'skipped')
		return _('skipped (zone chosen by hand)');
	if (l.indexOf('done ') == 0)
		return _('found %s').format(l.substring(5));
	return l;
}

return baseclass.extend({
	load: status,

	action: function(arg) {
		return run(arg).then(function(out) {
			ui.addNotification(null, E('p', out), 'info');
		}).catch(function(e) {
			ui.addNotification(null, E('p', e.message), 'error');
		}).then(function() {
			return status();
		}).then(L.bind(function(st) {
			var n = document.getElementById('pa220-tz');
			// the Timezone field of the General Settings tab would still
			// show (and save back) the old zone: reload the page
			if (this.zone != null && st.zone != null && st.zone != this.zone)
				return window.location.reload();
			if (n)
				n.parentNode.replaceChild(this.table(st), n);
		}, this));
	},

	table: function(st) {
		if (st.error)
			return E('p', { 'id': 'pa220-tz', 'class': 'alert-message warning' }, st.error);
		return E('table', { 'id': 'pa220-tz', 'class': 'table' }, [
			row(_('Time zone'), '%s (%s)'.format(st.zone || 'UTC', st.posix || '')),
			row(_('Automatic'), autoText[st.auto] || st.auto || '?'),
			row(_('Last lookup'), lastText(st.last))
		]);
	},

	render: function(st) {
		var self = this;
		var btn = function(label, cls, arg) {
			return E('button', {
				'type': 'button',
				'class': 'cbi-button ' + cls,
				'click': ui.createHandlerFn(self, 'action', arg)
			}, label);
		};
		this.zone = st.zone;
		return E('div', {}, [
			E('p', { 'class': 'cbi-section-descr' }, [
				_('The time zone is looked up from the internet once it is reachable after boot (a request to a public geo-IP service, which sees the public IP address). It is only changed while it is still the factory UTC or the zone set here last time: choosing a zone by hand on the General Settings tab switches this off by itself.'),
				' ',
				_('The time itself comes from NTP (Time Synchronization tab).')
			]),
			this.table(st),
			E('div', { 'class': 'cbi-page-actions', 'style': 'text-align:left' }, [
				btn(_('Look up now'), 'cbi-button-action', 'auto'),
				' ',
				btn(_('Automatic: on (also replaces a zone chosen by hand)'), 'cbi-button-apply', 'enable'),
				' ',
				btn(_('Automatic: off'), 'cbi-button-reset', 'disable')
			])
		]);
	}
});
