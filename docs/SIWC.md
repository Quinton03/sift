# Sign in with ChatGPT (SIWC)

Build 2 has SIWC through route 2 (open-source token sharing). Sift is open source (MIT), so route 2 applies.
The user's own OpenAI API key stays as the fallback. Docs checked: 2026-12-09.

## Sources
- Route 2: https://developers.openai.com/siwc/token-sharing-open-source
- Profiles, reauth and sign-out: the "profiles" page in the same docs.
- Errors: the "errors" page in the same docs.

## Route 2 in Sift
Logic and tests live in SiftCore (`ChatGPTAuth.swift`, `ChatGPTAPI.swift`). The app side lives in `App/AI/`.

### Sign-in
1. `LoopbackServer` listens on `127.0.0.1:1455`. If that port is busy, it takes any free port.
   Loopback traffic does not need the local network permission.
2. `ChatGPTAccount.signIn` builds the authorize URL (`AuthorizeRequest`): PKCE S256, `state`, `nonce`,
   `resource=https://api.openai.com/v1`, the scopes
   `openid profile email offline_access resource.invoke chatgpt.tokens.use.direct`,
   `redirect_uri=http://127.0.0.1:<port>/auth/callback` and `ext_agent_host_id=urn:uuid:<v4>`.
   - First sign-in: `client_id=dynamic_agent_client` and `agent_name_hint=Sift`.
   - Later sign-ins: the issued `oaiapp_...` client id, `login_hint`, and `id_token_hint` (not after a sign-out).
   - "Turn on ChatGPT plan" adds `prompt=consent`.
3. `WebAuth` opens `ASWebAuthenticationSession` (shares Safari cookies, not ephemeral).
4. The listener gets `/auth/callback`. A wrong `state` gets a 404 and the attempt keeps waiting.
   The right callback gets a 302 to `com.quinton.sift://auth-done`, and that closes the sheet.
5. The app exchanges the code (`authorization_code` grant). It checks the ID token: the RS256 signature
   against the JWKS, the issuer, the audience, the expiry and the nonce. On reauth the subject must match the
   saved account.
6. The Keychain write comes first. The app uses the new tokens only after the write succeeds.

### Storage (Keychain, this device only, no iCloud sync)
- `chatgpt-credentials`: the access token, refresh token, ID token, expiry, scope, client id and host id.
- `chatgpt-accounts`: the registrations (account subject to issued client id, email), the active account and
  the expired flag. Sign-out keeps the registration, so the next sign-in reuses the client id.
- `chatgpt-host-id`: the `ext_agent_host_id`. It never changes.

### Tokens
- Access tokens last 1 hour. The app refreshes 5 minutes before expiry, when the app becomes active, and
  once after a 401. One refresh runs at a time; other callers wait for it.
- The refresh body has `grant_type`, `client_id`, `refresh_token` and `resource`, with no `scope`.
  The refresh token rotates, so each refresh saves the new one.
- A terminal refresh error (`invalid_grant`, `refresh_token_expired`, `refresh_token_reused` and the others),
  `invalid_client` or a 401 marks the account expired. Settings then shows "Sign in again".
- With no connection, the app keeps the tokens.

### Sign-out
The app revokes the refresh token (tries at 0, 1 and 3 seconds). Then it clears the tokens and the model
list. If OpenAI does not confirm the revoke, Settings tells the user to disconnect Sift in ChatGPT settings.

### Summaries
- Route: ChatGPT when the user is signed in (or expired, to show "Sign in"). Else the API key if one is saved.
  Else no summary. The app never changes route after an error. A ChatGPT error never falls back to the API
  key or to anything that another person pays for.
- `POST /v1/responses` with `store:false`, `stream:true` and `input` as a message array. Success only after
  `response.completed`. If the route rejects `text.format`, the app tries once more without it.
- Models: `GET /v1/models`, keep `visibility == "list"`. The default is the first match in
  `ModelCatalog.preferred`. The user can pick another model in Settings.
- Errors the user sees: usage limit reached (with "Manage usage", `https://chatgpt.com/settings/usage`),
  plan cannot be used in Sift, plan use is off, signed out, ChatGPT not available, no connection.

## Tests
- SiftCore: `swift test` covers PKCE, the authorize URL, form bodies, callback parsing, token responses,
  ID token checks, JWKS signature checks, refresh timing, the loopback HTTP parser, error mapping, the model
  list and the streamed response parser.
- UI tests (simulator): `testSettingsSignedIn` (a fake signed-in account, `-uiChatGPT`) and `testAuthLoopback`
  (`-uiAuthLoopback`: the real loopback listener and browser sheet with a test callback, no OpenAI call).
  These launch arguments exist only in DEBUG builds. `scripts/testflight.sh` checks that the Release binary
  has none of them.

## Test on a real iPhone
The real sign-in needs a ChatGPT login, so the automatic tests do not cover it. On the phone:
1. Open Settings. Tap "Continue with ChatGPT". Sign in. Settings shows the account email.
2. Record a short clip. Write a summary. It uses the ChatGPT plan.
3. Sign out. Sign in again. The same account comes back.

## Route 1: commercial client ID (not used)
Source: https://developers.openai.com/siwc/request-client-id
This is a limited trial for selected partners, through an interest form. It needs an HTTPS Universal Link
callback and an OpenAI Platform org with "OAuth apps". Sift does not need it while it stays open source.
