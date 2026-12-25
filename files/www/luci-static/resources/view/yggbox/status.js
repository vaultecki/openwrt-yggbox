// SPDX-FileCopyrightText: 2026 ecki
// SPDX-License-Identifier: GPL-2.0-or-later
'use strict';
'require view';
'require rpc';
'require poll';
'require dom';

// Texte stehen immer in Listen: Einen bloßen String setzt LuCI als HTML ein,
// und Teile der Daten stammen von fremden Boxen.

const callStatus = rpc.declare({ object: 'yggbox', method: 'status' });
const BANDS = { '5g': '5 GHz', '2g': '2,4 GHz' };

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

function torState(t) {
	if (!t)
		return 'Der Dienst yggbox-gate antwortet nicht';
	if (!t.current)
		return t.wan ? 'Startet' : 'Kein Weg ins Internet: kein eigener Anschluss und keine Box mit Zugang gefunden';
	return t.connected ? 'Verbunden' : 'Verbindet sich';
}

function torPath(t) {
	if (!t?.current)
		return '–';
	if (t.current == 'direct')
		return 'eigener Internetanschluss';
	const gate = t.gates.find(g => g.address == t.current);
	return 'über Box %s'.format(t.current) + (gate ? ', %s entfernt'.format(hops(gate.hops)) : '');
}

function hops(n) {
	return n == 1 ? '1 Sprung' : '%d Sprünge'.format(n);
}

function radioState(r) {
	if (r.radar)
		return 'Radar erkannt, Kanal für 30 Minuten gesperrt';
	if (!r.active)
		return r.band == '5g' ? 'Funk aus oder wartet auf Radarprüfung' : 'Funk aus';
	if (r.active != r.channel)
		return 'sendet auf Kanal %d statt %d, andere Boxen finden sie dort nicht'.format(r.active, r.channel);
	return 'in Betrieb';
}

function link(box, band) {
	const l = box.links[band];
	if (!l)
		return '–';
	const other = box.links[band == '5g' ? '2g' : '5g'];
	const text = (l.signal != null ? '%d dBm, '.format(l.signal) : '') + ms(l.latency);
	return !other || l.priority < other.priority ? [ E('strong', {}, [ text + ' (aktiv)' ]) ] : text;
}

function render(s) {
	const t = s.tor, up = s.peers.filter(p => p.up).length;
	const net = [
		[ 'Ygg-Adresse', s.address ?? 'Yggdrasil läuft nicht' ],
		[ 'Netz für Clients', s.subnet ?? '–' ],
		[ 'Namen der Geräte hier', s.meshname ? '<gerät>.' + s.meshname : '–' ],
		[ 'Öffentliche Ygg-Peers', s.public_peers ? '%d von %d verbunden'.format(up, s.peers.length) : 'abgeschaltet' ]
	];
	const tor = [
		[ 'Zustand', torState(t) ],
		[ 'Weg', torPath(t) ],
		[ 'Zugang für andere Boxen', t?.serving ? 'wird angeboten, %d Verbindungen'.format(t.connections) : 'wird nicht angeboten' ]
	];
	return [
		section('Netz', table(null, net)),
		section('Tor', table(null, tor)),
		section('Nachbarboxen im Mesh', table([ 'Box', BANDS['5g'], BANDS['2g'] ],
			s.boxes.map(b => [ b.address, link(b, '5g'), link(b, '2g') ]), 'Keine Box in Funkreichweite')),
		section('Bekannte Tor-Zugänge', table([ 'Box', 'Entfernung', 'Zuletzt gemeldet', 'Zustand' ],
			(t?.gates ?? []).map(g => [ g.address, hops(g.hops), 'vor %d s'.format(g.age),
				g.address == t.current ? 'wird benutzt' : (g.bad ? 'nach Ausfall gesperrt' : 'bereit') ]),
			'Keine andere Box bietet einen Zugang an')),
		section('Funk', table([ 'Band', 'Zustand', 'Kanal', 'WLAN', 'Mesh-ID' ],
			Object.values(s.radios).map(r => [ BANDS[r.band], radioState(r),
				r.channel ? '%d, %d MHz'.format(r.channel, r.width) : '–', r.ssid ?? '–', r.mesh_id ?? '–' ]))),
		section('Box', table(null, [
			[ 'Name', s.hostname ?? '–' ],
			[ 'Laufzeit', '%t'.format(s.uptime) ],
			[ 'Freier Speicher', '%d von %d MB'.format(s.memory.available / 1048576, s.memory.total / 1048576) ],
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
