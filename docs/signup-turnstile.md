# Cloudflare Turnstile on signup, login and password reset

Companion to CLAUDE.md § Strict rules. How an email signup, a login, a password reset and a texted 2FA code prove a person is asking, what the server checks, and what Linux does without a web view.

## An email signup carries a Turnstile token, sent under both names, and a device with no web view signs up in the browser

Spam accounts were being created through `POST /api/v1/signup` (December 2026). The server requires a Cloudflare Turnstile token in `cf-turnstile`, the name React sends (`CreateAccountRequest`, since 17 December 2026): none is a 422 keyed `cf-turnstile`, a refused one a 400 "Captcha Failed" (`AccountController::store`).

- **The site key is React's** (`VITE_CLOUDFLARE_SITE_ID`, `0x4AAAAAAAO8cuP69uruzdUz`, `kTurnstileSiteKey`). It is public: every page showing the check carries it. Cloudflare's widget settings must list `admin.invoicing.co` as an allowed hostname, or the check fails with error 110200.
- **Where it runs.** On the web the check renders in the page itself (`turnstile_check_web.dart`, an `HtmlElementView`). On iOS, Android, macOS and Windows a web view loads `https://admin.invoicing.co/turnstile` (the Worker serves `turnstile.html` there, and redirects the `.html` address to it) (`web/turnstile.html`, deployed with the hosted web app only: the self-hosted tarball leaves it out, since a self-hosted server offers no signup and its gate refuses an `.html` under `public/`): the check only runs on a host its key allows, and a page loaded from a string has none on WebView2. The page reports over WebView2's `chrome.webview.postMessage` or `webview_flutter`'s `Turnstile` channel: `ready`, `interactive`, `token:<t>`, `expired`, `error:<code>`.
- **Out of sight unless it asks.** `appearance: interaction-only`: most people never see it. The web view is laid out at one pixel while it checks (a web view of no size may run nothing) and grows to Cloudflare's box when the page says `interactive`.
- **Both names** (`AuthService.turnstileFields`). The body sends the token as `cf-turnstile`, which the server requires, and as `cf-turnstile-response`, Cloudflare's own name, which its other Turnstile rule reads.
- **The server is the gate, so the app fails open.** `SignupViewModel.submit` waits up to 15 s for a token (`TurnstileController.waitForToken`; no limit while Cloudflare is asking the person something). A check that fails or times out sends the signup without one, and the server decides: a wrong hostname or a Cloudflare outage must never stop signups from the app, and a bot does not use the app anyway.
- **One token, one try.** A fresh one is asked for after every attempt; a page that never loaded is loaded again, and a device that turned out to have no web view is not waited for twice.
- **Linux has no web view the app ships** (docs/windows-web-view.md), so its signup screen keeps the Google / Microsoft sign-up buttons and replaces the email form with a button to the web app's signup (`kBrowserSignupUrl`), which shows the check; the new account then signs in.
- **Social signups are not covered.** Google, Microsoft and Apple create accounts through `/oauth_login`, which checks no token; the provider's own sign-in is the bar there.

## A login, a password reset and a texted 2FA code carry a token too, on the hosted service only

Those routes were abused at a high rate in December 2026, so the server is to require the token on `/api/v1/login`, `/api/v1/reset_password` and `/api/v1/sms_reset`, exactly as at signup and with no exception for a passkey (Dave, 28 December 2026). Until then the token is sent and ignored. It may be required on and off before then, while an attack lasts.

- **Every caller of those routes sends one**: the password and the passkey login, "Forgot your password?", both Disable 2FA dialogs (`/sms_reset` and `/sms_reset/confirm`), and the phone check in Settings > User Details > Two-Factor Authentication, which uses the same `/sms_reset` signed in. A new caller needs one as well.
- **Hosted only.** `LoginViewModel.usesTurnstile`: the Hosted choice, a page the hosted service served, or `invoicing.co` typed under Self-hosted. A self-hosted server checks nothing, so its users' devices never ask Cloudflare.
- **The check starts when the credentials step opens**, so it is usually over before the password is typed. A login waits at most 20 seconds for it (a cold web view took over 10 on an Android emulator), or 2 minutes while Cloudflare is asking something, and then goes without (`TurnstileTokens.take`): the server is the gate here too.
- **A dialog has its own check**, in Cloudflare's compact box: the login form's is behind the dialog, where no one could answer it, and the normal box is wider than a phone's dialog.
- **A refusal is told by its shape** (`isTurnstileRefusal`: the 422's `cf-turnstile` key, or "Captcha Failed") and said in the app's words, since Laravel's are "The cf-turnstile field is required."

## Without a web view the check runs in the browser, only once the server has refused

**Linux (and a Windows without WebView2's runtime) sends the request without a token; when the server refuses it for that, `showTurnstileBrowserCheck` offers the check in the browser and then sends the same request again.** Asking first would open a browser on every login for a token no server wanted.

- **The token comes back over the loopback address.** Linux registers no `invoiceninja://` handler, so the app listens on `127.0.0.1`, at a port the system picks, for one GET carrying a random `state` (RFC 8252's way), and answers with a page that says to go back to the app. Anything else is a 404.
- **`web/turnstile.html?port=…&state=…`** shows itself in that mode and navigates to `http://127.0.0.1:<port>/`. The port must be a plain number, so a crafted link can send a token nowhere but the visitor's own computer.
- **The snap needs `network-bind`** (connected automatically); the Flatpak's `--share=network` covers it. macOS never uses this: its sandbox would need `network.server`, and it always has a web view.
- **It needs the page of the same release on admin.invoicing.co.** An older page ignores `port` and shows nothing.
