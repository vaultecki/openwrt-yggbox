// SPDX-FileCopyrightText: 2026 ecki
// SPDX-License-Identifier: GPL-2.0-or-later
'use strict';
'require view';
'require rpc';

const callSetup = rpc.declare({ object: 'yggbox', method: 'setup', params: [ 'password' ], expect: { result: false } });

function done() {
	location.href = L.url('admin/logout');
}

return view.extend({
	// If the password was set another way, e.g. by SSH, this unlocks the page
	load: () => callSetup(''),

	render(unlocked) {
		if (unlocked)
			return done();
		const field = () => E('input', { 'type': 'password', 'class': 'cbi-input-text', 'autocomplete': 'new-password' });
		const first = field(), second = field(), message = E('p', { 'class': 'alert-message warning', 'style': 'display:none' });
		const say = text => { message.textContent = text; message.style.display = ''; };
		const row = (title, input) => E('div', { 'class': 'cbi-value' }, [
			E('label', { 'class': 'cbi-value-title' }, [ title ]), E('div', { 'class': 'cbi-value-field' }, [ input ]) ]);
		const save = ev => {
			ev.preventDefault();
			message.style.display = 'none';
			if (first.value.length < 8)
				return say(_('The password needs at least 8 characters'));
			if (first.value != second.value)
				return say(_('The passwords do not match'));
			return callSetup(first.value).then(ok => ok ? done() : say(_('The password could not be saved')));
		};
		return E('form', { 'submit': save }, [
			E('h2', {}, [ _('Set a password') ]),
			E('p', {}, [ _('This box has no password yet. Set one to use the administration. It also applies to SSH. Afterwards, log in with it.') ]),
			message, row(_('New password'), first), row(_('Repeat'), second),
			E('div', { 'class': 'cbi-page-actions' }, [
				E('button', { 'class': 'btn cbi-button-positive', 'type': 'submit' }, [ _('Save password') ]) ])
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
