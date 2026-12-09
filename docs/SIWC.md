# Sign in with ChatGPT (SIWC): status

Build 1 does not have SIWC. The summary uses the user's own OpenAI API key (Settings, Keychain).
`AISettings.chatGPTSignInEnabled` is `false`. Research date: 2026-12-09.

## Route 1: commercial client ID
Source: https://developers.openai.com/siwc/request-client-id
- SIWC for commercial apps is a limited trial for selected partners. A company joins a waitlist through an
  interest form. The docs give no wait time.
- The client lives in an OpenAI Platform org that has "OAuth apps" turned on. You must be an org owner or
  have the "OAuth apps > Manage" permission.
- Steps: register the app, enter the exact callback URL, "Submit for review", then Publish. Before Publish,
  only members of the org can sign in.
- iOS (https://developers.openai.com/siwc/native-mobile): ASWebAuthenticationSession, OIDC with PKCE (S256),
  no client secret. The callback is an HTTPS Universal Link, so we need a domain with an
  `apple-app-site-association` file plus the Associated Domains entitlement (`applinks:`, `webcredentials:`).
- Nothing was submitted. The form needs Q.

## Route 2: open-source token sharing (no form)
Source: https://developers.openai.com/siwc/token-sharing-open-source
- For "open-source and locally hosted apps". "Paid or remotely hosted offerings require a separate interest form."
- Self-registration: authorize with `client_id=dynamic_agent_client` and an opaque `ext_agent_host_id`.
  The callback returns an issued `client_id` bound to the user and workspace. Save and reuse it.
- Authorize: `https://auth.openai.com/api/accounts/authorize`. Token: `https://auth.openai.com/api/accounts/oauth/token`
  (form-encoded `authorization_code` grant with `client_id`, `code`, `code_verifier`, `redirect_uri`, `resource`).
- Scopes: `openid profile email offline_access resource.invoke chatgpt.tokens.use.direct`.
  `resource=https://api.openai.com/v1`.
- Redirect: an HTTP loopback on `127.0.0.1` (not `localhost`). Only the port may change. On iOS this means a
  local NWListener during the sign-in. The docs do not cover custom schemes or Universal Links here.
- Calls: `POST /v1/responses` with `Authorization: Bearer <access token>`, `store:false`, `stream:true`.
  Success only after `response.completed`. Models: `GET /v1/models`, keep `visibility == "list"`.
  Omit `max_output_tokens`, `temperature`, `top_p`, `metadata`, `user`, `previous_response_id`.
- Tokens: access 1 hour, refresh 30 days (rotated on each refresh).
- Risk: Sift's repo is private. A closed-source TestFlight app may not count as "open-source".

## What Q must choose
1. Make `Quinton03/sift` public (open source). Then build route 2 (about one day of work).
2. Or fill the commercial interest form and wait for the trial. Then build route 1 (needs a domain for the
   Universal Link).

SiftCore already parses streamed Responses (`SummaryParser.parseStream`) and builds `stream:true` bodies, so
either route reuses the summary code.
