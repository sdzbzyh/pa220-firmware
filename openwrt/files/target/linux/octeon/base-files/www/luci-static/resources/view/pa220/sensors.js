'use strict';
'require view';
'require fs';
'require poll';
'require dom';

/* sdzbzyh: PA-220 voltages, power inputs, power-good bits, QSGMII lock
 * (read only, from /usr/sbin/pa220-sensors --tsv) */

function readSensors() {
	return fs.exec_direct('/usr/sbin/pa220-sensors', [ '--tsv' ]).then(function(out) {
		return (out || '').trim().split('\n').filter(function(l) {
			return l.length;
		}).map(function(l) {
			var f = l.split('\t');
			return { kind: f[0], id: f[1], label: f[2], value: f[3], unit: f[4],
				min: f[5], max: f[6], state: f[7] };
		});
	}).catch(function() {
		return null;
	});
}

var stateText = {
	ok: _('ok'), low: _('too low'), high: _('too high'), warm: _('warm'),
	fault: _('sensor fault'), absent: _('not found'), error: _('read error'),
	present: _('present'), unknown: _('unknown'), bad: _('BAD'),
	unreadable: _('not readable'), locked: _('locked'), unchecked: _('not checked yet'),
	nopsu: _('no power supply on this input')
};

function stateCell(r) {
	var st = r.state || '', txt = stateText[st];
	var bad = (st == 'low' || st == 'high' || st == 'fault' || st == 'bad' ||
		st == 'error' || st.indexOf('nolock') == 0);

	if (!txt && st.indexOf('nolock') == 0)
		txt = _('no lock (%s)').format(st.replace('nolock:', ''));
	if (r.kind == 'psu' && st == 'absent')
		txt = _('not connected');

	return E('td', { 'class': 'td left', 'style': bad ? 'font-weight:bold;color:#d9534f' : '' },
		txt || st);
}

function table(titles, rows, empty) {
	if (!rows.length)
		rows = [ E('tr', { 'class': 'tr' }, E('td', { 'class': 'td', 'colspan': titles.length }, empty)) ];

	return E('table', { 'class': 'table' }, [
		E('tr', { 'class': 'tr table-titles' }, titles.map(function(t) {
			return E('th', { 'class': 'th' }, t);
		}))
	].concat(rows));
}

function rails(data) {
	return table([ _('Rail'), _('Voltage'), _('Range'), _('Status') ],
		data.filter(function(r) { return r.kind == 'volt'; }).map(function(r) {
			var label = r.label.replace('12V input A', _('12V input A'))
				.replace('12V input B', _('12V input B'));
			return E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td left' }, label),
				E('td', { 'class': 'td left' }, r.value !== '' ? r.value + ' V' : '-'),
				E('td', { 'class': 'td left' }, r.min + ' – ' + r.max + ' V'),
				stateCell(r)
			]);
		}), _('The voltage monitor (MAX1139) was not found.'));
}

function power(data) {
	var rows = data.filter(function(r) {
		return r.kind == 'psu' || r.kind == 'pgood' || r.kind == 'info';
	}).map(function(r) {
		var label = r.label;

		if (r.kind == 'psu')
			label = r.id == 'cpld' ? _('CPLD') : _('Power supply %s').format(r.id.replace('psu', ''));
		else if (r.kind == 'pgood')
			label = _('Power good %s').format(r.id.replace('pg_', ''));
		else if (r.id == 'board_id')
			label = _('CPLD board id (reg 0x0b)');

		return E('tr', { 'class': 'tr' }, [
			E('td', { 'class': 'td left' }, label),
			r.kind == 'info' ? E('td', { 'class': 'td left' }, r.value) : stateCell(r)
		]);
	});

	return table([ _('Item'), _('Status') ], rows, _('The CPLD could not be read.'));
}

function links(data) {
	return table([ _('Link'), _('Lane lock'), _('Receiver resets') ],
		data.filter(function(r) { return r.kind == 'qsgmii'; }).map(function(r) {
			return E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td left' }, _('QSGMII link %s (ports %s)').format(
					r.id.replace('link', ''), r.id == 'link0' ? '1-4' : '5-8')),
				stateCell(r),
				E('td', { 'class': 'td left' }, r.value)
			]);
		}), _('No lane lock information (kernel without the PA-220 QSGMII check).'));
}

function render(node, data) {
	if (!data) {
		dom.content(node, E('p', {}, _('pa220-sensors could not be run.')));
		return;
	}
	dom.content(node, [
		E('h3', {}, _('Voltages')),
		rails(data),
		E('h3', {}, _('Power inputs and power-good signals')),
		power(data),
		E('h3', {}, _('Front-port QSGMII links')),
		links(data)
	]);
}

return view.extend({
	load: function() {
		return readSensors();
	},

	render: function(data) {
		var node = E('div', {});

		render(node, data);
		poll.add(function() {
			return readSensors().then(function(d) { render(node, d); });
		}, 10);

		return E([], [
			E('h2', {}, _('Voltages & Power')),
			E('div', { 'class': 'cbi-map-descr' },
				_('Read only. Rails and limits follow the PA-220 table of the original firmware; the temperatures are on the Status → Temperatures page.')),
			node
		]);
	},

	handleSave: null,
	handleSaveApply: null,
	handleReset: null
});
