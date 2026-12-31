# Values the server sends only when asked

Companion to CLAUDE.md § Sync — non-obvious rules. How the app reads, saves and shows a payment gateway's
credentials and the company's service keys when a list or a refresh does not carry them.

## A gateway config of {} was withheld, and is left out of an update

A newer server answers `config: '{}'` for every gateway in a list, a bundle or an include. The real
one comes from `GET /company_gateways/{id}/edit`.

- `CompanyGateway.isConfigWithheld` is true for a saved gateway whose config is blank or `{}`.
- `CompanyGatewayRepository.save` then drops the `config` key. `UpdateCompanyGatewayRequest` lays the
  config it is sent over the provider's blank default fields and stores the result, so sending `'{}'`
  saves every field blank. A body with no `config` leaves the stored one alone from 5.14.2 on.
- **Up to 5.14.1 a body with no `config` blanks it** (`encrypt($input['config'] ?? '')`), so a config the
  app does hold always goes, changed or not. Those servers send every config in full, so one is only ever
  left out there when it really is empty.
- A discarded edit leaves its credentials in the row, so `refreshByIds` re-reads the gateway: the next
  save would send them.
- Clearing a field of a saved gateway sends it as `''`, as React does, never as a missing key: a server
  may take a missing one for "unchanged", and an empty config for "not sent to us".
- A missing key proves nothing while the config is withheld: a Stripe Connect gateway may or may not
  be connected, so Disconnect is offered and the server answers.
- A clone fetches the config first: its create needs it.
- The answer to a create or an update carries the whole config, so that row holds it until the next
  refresh brings `{}` back. A fetched one (`fetchConfig`) is never written to Drift.

`GatewayConfigLoader` is the Credentials tab until the config is there. It asks on opening, with the
password confirmed in the last few minutes if there is one. If the server wants a password (412) the
tab says so beside **Show**, rather than opening a prompt nobody asked for.
`GenericEditViewModel.adoptServerPart` puts the answer into the draft and the record it opened on, so
the form stays as clean or dirty as it was.

## A setting of only asterisks goes back exactly as it came

`isMaskedValue` (`lib/data/models/value/parsing.dart`): eight or more asterisks and nothing else.

- The server rebuilds `company.settings` from `CompanySettings::defaults()` on every save
  (`CompanySettingsSaver::saveSettings`), so a key left out is blanked. The untouched mask is sent
  back, and the server puts the stored value in its place.
- The SMTP login is the exception: those are columns, an absent key is left alone, and the app drops
  the mask (`_isMaskedSmtpCredential`). Nothing ever sends the real one, `reveal_settings` included, on
  any server version, so those two fields have no Show button until a new value is typed.
- A new record has no stored value for a mask to stand for: a create drops masked settings
  (`withoutMaskedSettings`), and an override switched on over a masked company value starts empty.
- Typing in a masked field replaces the whole mask (`MaskedValueFormatter`).

## Showing a value edits nothing and stores nothing

A masked field's Show button posts to `/companies/{id}/reveal_settings`, behind the password, and
keeps the answer in the field's own state. The draft still holds the mask, so the form is not dirty
and a save sends the mask. The button is there for admins and owners on the company's own settings
only: the route answers for the company, not for a group or a client. A server without the route
answers 404 (a `ServerException`, not a `NotFoundException`) and the field stays as it is.
