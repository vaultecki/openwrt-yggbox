// SPDX-FileCopyrightText: 2026 ecki
// SPDX-License-Identifier: GPL-2.0-or-later
'use strict';
'require view';
'require form';
'require uci';
'require dom';

const LINKS = [
	[ 'system/admin/password', 'Passwort' ],
	[ 'system/admin/sshkeys', 'SSH-Schlüssel' ],
	[ 'system/flash', 'Update und Sicherung' ],
	[ 'system/reboot', 'Neustart' ]
];

function wan(m) {
	let s = m.section(form.NamedSection, 'wan', 'interface', 'Internetanschluss',
		'Gäste kommen nie direkt darüber ins Internet, nur über Tor.');
	let o = s.option(form.ListValue, 'proto', 'Verbindung');
	o.value('dhcp', 'Automatisch (DHCP), z. B. hinter einem Router');
	o.value('pppoe', 'PPPoE, direkt am Modem');
	o.value('static', 'Feste Adresse');
	o.value('none', 'Kein Anschluss');
	o.write = function(id, value) {
		uci.set('network', id, 'proto', value);
		// PPPoE bringt IPv6 selbst mit, ohne Anschluss gibt es nichts zu fragen
		if (uci.get('network', 'wan6'))
			uci.set('network', 'wan6', 'disabled', value == 'pppoe' || value == 'none' ? '1' : '0');
	};
	const field = (proto, name, title, type, optional) => {
		o = s.option(type == 'list' ? form.DynamicList : form.Value, name, title);
		o.depends('proto', proto);
		o.rmempty = !!optional;
		if (type == 'password')
			o.password = true;
		else if (type)
			o.datatype = type == 'list' ? 'ipaddr' : type;
	};
	field('pppoe', 'username', 'Benutzername');
	field('pppoe', 'password', 'Passwort', 'password');
	field('static', 'ipaddr', 'IPv4-Adresse', 'ip4addr');
	field('static', 'netmask', 'Netzmaske', 'ip4addr("nomask")', true);
	o.placeholder = '255.255.255.0';
	o.validate = (id, value) => value || /\//.test(m.lookupOption('ipaddr', id)[0].formvalue(id) ?? '')
		? true : 'Nötig, wenn die Adresse kein /24 oder Ähnliches enthält';
	field('static', 'gateway', 'Gateway', 'ip4addr("nomask")');
	field('static', 'dns', 'DNS-Server', 'list', true);
}

return view.extend({
	load() {
		return Promise.all([ 'network', 'system', 'wireless', 'yggbox' ].map(c => L.resolveDefault(uci.load(c))));
	},

	render() {
		let m, s, o;
		const maps = [];

		m = new form.Map('system', 'Einstellungen');
		s = m.section(form.TypedSection, 'system', 'Box');
		s.anonymous = true;
		o = s.option(form.Value, 'hostname', 'Name der Box');
		o.datatype = 'hostname';
		o.rmempty = false;
		maps.push(m);

		m = new form.Map('network');
		if (uci.get('network', 'wan'))
			wan(m);
		s = m.section(form.NamedSection, 'ygg', 'interface', 'Yggdrasil');
		o = s.option(form.Flag, 'public_peers', 'Öffentliche Peers',
			'Verbindet entfernte Netze über das Internet. Ausgeschaltet bleibt die Box mit ihren Nachbarn unter sich, ' +
			'sofern keine davon verbunden ist. Beim Umschalten ist Yggdrasil kurz weg.');
		o.default = '1';
		o.rmempty = false;
		maps.push(m);

		m = new form.Map('yggbox');
		s = m.section(form.NamedSection, 'main', 'yggbox', 'Tor und Updates');
		o = s.option(form.Flag, 'share_tor', 'Tor-Zugang teilen',
			'Boxen ohne Internet erreichen Tor über diesen Anschluss. Sie kommen damit nur zu Tor-Relays.');
		o.default = '1';
		o.rmempty = false;
		o = s.option(form.Flag, 'auto_update', 'Updates automatisch',
			'Installiert signierte Updates nachts von selbst, die Box startet dabei neu. Ausgeschaltet sucht sie nur ' +
			'danach, installiert wird auf der Statusseite.');
		o.rmempty = false;
		maps.push(m);

		const radios = uci.sections('wireless', 'wifi-device');
		if (radios.length) {
			m = new form.Map('wireless');
			radios.forEach((r, i) => {
				s = m.section(form.NamedSection, r['.name'], 'wifi-device', i ? null : 'Sendeleistung',
					i ? null : 'Gilt für Mesh und WLAN zusammen. Mehr als im Land erlaubt lässt die Box nicht zu.');
				o = s.option(form.Value, 'txpower', ({ '5g': '5 GHz', '2g': '2,4 GHz' }[r.band] ?? r['.name']) + ', dBm');
				o.datatype = 'range(1,30)';
				o.placeholder = 'höchste erlaubte';
				o.optional = true;
			});
			maps.push(m);
		}

		return Promise.all(maps.map(x => x.render())).then(nodes => E('div', {}, nodes.concat(
			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, [ 'Weitere Einstellungen' ]),
				E('p', {}, LINKS.flatMap(([ path, title ]) => [
					E('a', { 'class': 'btn cbi-button', 'href': L.url('admin/' + path) }, [ title ]), ' '
				]))
			]))));
	},

	// LuCI speichert mehrere Formulare sonst gleichzeitig. Gelöschte Werte würden
	// dann doppelt gemeldet, und der zweite Versuch bricht das Speichern ab.
	handleSave() {
		return Array.from(document.querySelectorAll('#maincontent .cbi-map')).reduce(
			(done, map) => done.then(() => dom.callClassMethod(map, 'save')), Promise.resolve());
	}
});
