// SPDX-FileCopyrightText: 2026 ecki
// SPDX-License-Identifier: GPL-2.0-or-later
'use strict';
'require view';
'require form';
'require uci';
'require dom';

const LINKS = [
	[ 'system/admin/password', _('Password') ],
	[ 'system/admin/sshkeys', _('SSH keys') ],
	[ 'system/flash', _('Update and backup') ],
	[ 'system/reboot', _('Restart') ]
];

function wan(m) {
	let s = m.section(form.NamedSection, 'wan', 'interface', _('Internet connection'),
		_('Guests never reach the internet directly through it, only over Tor.'));
	let o = s.option(form.ListValue, 'proto', _('Connection'));
	o.value('dhcp', _('Automatic (DHCP), e.g. behind a router'));
	o.value('pppoe', _('PPPoE, directly at the modem'));
	o.value('static', _('Fixed address'));
	o.value('none', _('No connection'));
	o.write = function(id, value) {
		uci.set('network', id, 'proto', value);
		// PPPoE brings its own IPv6, and without a connection there is nothing to ask for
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
	field('pppoe', 'username', _('User name'));
	field('pppoe', 'password', _('Password'), 'password');
	field('static', 'ipaddr', _('IPv4 address'), 'ip4addr');
	field('static', 'netmask', _('Netmask'), 'ip4addr("nomask")', true);
	o.placeholder = '255.255.255.0';
	o.validate = (id, value) => value || /\//.test(m.lookupOption('ipaddr', id)[0].formvalue(id) ?? '')
		? true : _('Required unless the address contains a prefix such as /24');
	field('static', 'gateway', _('Gateway'), 'ip4addr("nomask")');
	field('static', 'dns', _('DNS servers'), 'list', true);
}

return view.extend({
	load() {
		return Promise.all([ 'network', 'system', 'wireless', 'yggbox' ].map(c => L.resolveDefault(uci.load(c))));
	},

	render() {
		let m, s, o;
		const maps = [];

		m = new form.Map('system', _('Settings'));
		s = m.section(form.TypedSection, 'system', _('Box'));
		s.anonymous = true;
		o = s.option(form.Value, 'hostname', _('Name of the box'));
		o.datatype = 'hostname';
		o.rmempty = false;
		maps.push(m);

		m = new form.Map('network');
		if (uci.get('network', 'wan'))
			wan(m);
		s = m.section(form.NamedSection, 'ygg', 'interface', 'Yggdrasil');
		o = s.option(form.Flag, 'public_peers', _('Public peers'),
			_('Connect distant networks over the internet. When switched off, the box stays among its neighbours, unless one of them is connected. Switching interrupts Yggdrasil briefly.'));
		o.default = '1';
		o.rmempty = false;
		maps.push(m);

		m = new form.Map('yggbox');
		s = m.section(form.NamedSection, 'main', 'yggbox', _('Tor and updates'));
		o = s.option(form.Flag, 'share_tor', _('Share Tor access'),
			_('Boxes without internet reach Tor through this connection. It takes them to Tor relays only.'));
		o.default = '1';
		o.rmempty = false;
		o = s.option(form.Flag, 'auto_update', _('Automatic updates'),
			_('Installs signed updates by itself at night, which restarts the box. When switched off, the box only checks for them, and you install them on the status page.'));
		o.rmempty = false;
		maps.push(m);

		const radios = uci.sections('wireless', 'wifi-device');
		if (radios.length) {
			m = new form.Map('wireless');
			radios.forEach((r, i) => {
				s = m.section(form.NamedSection, r['.name'], 'wifi-device', i ? null : _('Transmit power'),
					i ? null : _('Applies to mesh and Wi-Fi together. The box does not know its antenna: set the limit for your country minus the antenna gain.'));
				o = s.option(form.Value, 'txpower', ({ '5g': _('5 GHz'), '2g': _('2.4 GHz') }[r.band] ?? r['.name']) + ', dBm');
				o.datatype = 'range(1,30)';
				o.placeholder = _('highest allowed');
				o.optional = true;
			});
			maps.push(m);
		}

		return Promise.all(maps.map(x => x.render())).then(nodes => E('div', {}, nodes.concat(
			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, [ _('More settings') ]),
				E('p', {}, LINKS.flatMap(([ path, title ]) => [
					E('a', { 'class': 'btn cbi-button', 'href': L.url('admin/' + path) }, [ title ]), ' '
				]))
			]))));
	},

	// By default LuCI saves several forms at the same time. Deleted values would then
	// be reported twice, and the second attempt aborts saving.
	handleSave() {
		return Array.from(document.querySelectorAll('#maincontent .cbi-map')).reduce(
			(done, map) => done.then(() => dom.callClassMethod(map, 'save')), Promise.resolve());
	}
});
