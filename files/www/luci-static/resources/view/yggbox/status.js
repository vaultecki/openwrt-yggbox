// SPDX-FileCopyrightText: 2026 ecki
// SPDX-License-Identifier: GPL-2.0-or-later
'use strict';
'require view';
'require rpc';
'require poll';
'require dom';
'require ui';

// Text is always passed in arrays: LuCI inserts a bare string as HTML, and part
// of the data comes from other people's boxes.

const callStatus = rpc.declare({ object: 'yggbox', method: 'status' });
const callCheck = rpc.declare({ object: 'yggbox', method: 'update_check' });
const callInstall = rpc.declare({ object: 'yggbox', method: 'update_install' });
const BANDS = { '5g': _('5 GHz'), '2g': _('2.4 GHz') };

function table(head, rows, empty) {
	return E('table', { 'class': 'table' }, [
		head ? E('tr', { 'class': 'tr table-titles' }, head.map(h => E('th', { 'class': 'th' }, [ h ]))) : ''
	].concat(rows.length
		? rows.map(r => E('tr', { 'class': 'tr' }, r.map((c, i) => E('td', {
			'class': 'td left', 'data-title': head ? head[i] : null, 'width': !head && i == 0 ? '33%' : null
		}, Array.isArray(c) ? c : [ c ]))))
		: E('tr', { 'class': 'tr' }, E('td', { 'class': 'td', 'colspan': head.length }, [ E('em', {}, [ empty ]) ]))));
}

function section(title, content) {
	return E('div', { 'class': 'cbi-section' }, [ E('h3', {}, [ title ]), content ]);
}

function ms(latency) {
	return latency ? '%d ms'.format(Math.max(1, Math.round(latency / 1e6))) : '–';
}

function uplink(name) {
	return { wan: _('WAN port'), tether: _('Phone by USB') }[name] ?? name ?? _('none');
}

function torState(t) {
	if (!t)
		return _('The yggbox-gate service does not respond');
	if (!t.current)
		return t.wan ? _('Starting') : _('No way to the internet: no uplink here and no box with a gateway found');
	return t.connected ? _('Connected') : _('Connecting');
}

function torPath(t) {
	if (!t?.current)
		return '–';
	if (t.current == 'direct')
		return _('own internet connection');
	const gate = t.gates.find(g => g.address == t.current);
	return _('via box %s').format(t.current) + (gate ? ', ' + hops(gate.hops) : '');
}

function hops(n) {
	return n == 1 ? _('1 hop') : _('%d hops').format(n);
}

function radioState(r) {
	if (r.radar)
		return _('Radar detected, channel blocked for 30 minutes');
	if (!r.active)
		return r.band == '5g' ? _('Radio off or waiting for the radar check') : _('Radio off');
	if (r.active != r.channel)
		return _('transmits on channel %d instead of %d, where other boxes cannot find it').format(r.active, r.channel);
	return _('running');
}

function link(box, path) {
	const l = box.links[path];
	if (!l)
		return '–';
	const others = Object.keys(box.links).filter(p => p != path).map(p => box.links[p]);
	const text = (l.signal != null ? '%d dBm, '.format(l.signal) : '') + ms(l.latency);
	return others.every(o => l.priority < o.priority) ? [ E('strong', {}, [ text + ' ' + _('(active)') ]) ] : text;
}

function install(version) {
	ui.showModal(_('Install version %s?').format(version), [
		E('p', {}, [ _('The box downloads the image over Tor, which can take several minutes. It then restarts and is unreachable for a few minutes. Settings and address are kept. Do not unplug it.') ]),
		E('div', { 'class': 'right' }, [
			E('button', { 'class': 'btn', 'click': ui.hideModal }, [ _('Cancel') ]), ' ',
			E('button', { 'class': 'btn cbi-button-positive', 'click': () => callInstall().then(ui.hideModal) }, [ _('Install') ])
		])
	]);
}

function updates(s) {
	const u = s.update, busy = [ 'checking', 'loading', 'installing' ].includes(u?.state);
	const buttons = [ E('button', { 'class': 'btn cbi-button', 'disabled': busy || null, 'click': () => callCheck() }, [ _('Check now') ]) ];
	if (u?.available && !busy)
		buttons.push(' ', E('button', { 'class': 'btn cbi-button-positive', 'click': () => install(u.available) },
			[ _('Install version %s').format(u.available) ]));
	// The message is one of the fixed texts in yggbox-update, %s stands for the version
	return [
		[ _('Version'), s.yggbox ?? '–' ],
		[ _('Updates'), u ? '%s (%s)'.format(_(u.message).format(u.version), new Date(u.time * 1000).toLocaleString())
			: _('not checked since the last start') ],
		[ '', L.hasViewPermission() ? buttons : '' ]
	];
}

function render(s) {
	const t = s.tor, up = s.peers.filter(p => p.up).length;
	const net = [
		[ _('Internet connection'), uplink(s.uplink) ],
		[ _('Ygg address'), s.address ?? _('Yggdrasil is not running') ],
		[ _('Network for clients'), s.subnet ?? '–' ],
		[ _('Names of devices here'), s.meshname ? _('<device>') + '.' + s.meshname : '–' ],
		[ _('Public Ygg peers'), s.public_peers ? _('%d of %d connected').format(up, s.peers.length) : _('switched off') ]
	];
	const tor = [
		[ _('State'), torState(t) ],
		[ _('Path'), torPath(t) ],
		[ _('Clock'), t?.clock_proven ? _('fits the Tor directory') : _('not checked yet') ],
		[ _('Gateway for other boxes'), t?.serving ? _('offered, %d connections').format(t.connections) : _('not offered') ]
	];
	return [
		section(_('Network'), table(null, net)),
		section('Tor', table(null, tor)),
		section(_('Direct neighbours'), table([ _('Ygg address'), _('WAN port'), _('LAN, Wi-Fi'), _('Mesh, 5 GHz'), _('Mesh, 2.4 GHz') ],
			s.boxes.map(b => [ b.address, link(b, 'wan'), link(b, 'lan'), link(b, '5g'), link(b, '2g') ]), _('No neighbour found'))),
		section(_('Known Tor gateways'), table([ _('Box'), _('Distance'), _('Last report'), _('State') ],
			(t?.gates ?? []).map(g => [ g.address, hops(g.hops), _('%d s ago').format(g.age),
				g.address == t.current ? _('in use') : (g.bad ? _('blocked after a failure') : _('ready')) ]),
			_('No other box offers a gateway'))),
		section(_('Radio'), table([ _('Band'), _('State'), _('Channel'), _('Wi-Fi'), _('Mesh ID') ],
			Object.values(s.radios).map(r => [ BANDS[r.band], radioState(r),
				r.channel ? '%d, %d MHz'.format(r.channel, r.width) : '–', r.ssid ?? '–', r.mesh_id ?? '–' ]))),
		section('yggbox', table(null, updates(s))),
		section(_('Box'), table(null, [
			[ _('Name'), s.hostname ?? '–' ],
			[ _('Uptime'), '%t'.format(s.uptime) ],
			[ _('Free memory'), _('%d of %d MB').format(s.memory.available / 1048576, s.memory.total / 1048576) ],
			[ 'OpenWrt', s.version ?? '–' ]
		]))
	];
}

return view.extend({
	load: callStatus,

	render(data) {
		const body = E('div', {}, render(data));
		poll.add(() => callStatus().then(s => dom.content(body, render(s))), 5);
		return E('div', {}, [ E('h2', {}, [ 'yggbox' ]), body ]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
