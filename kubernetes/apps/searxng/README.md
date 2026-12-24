# SearXNG

Self-hosted privacy-respecting metasearch engine (`search.woitzik.dev`).

## Storage

None — stateless, aggregates results from upstream search engines on each query, no
local index or history to lose.

## Known limitation: most general-web engines are disabled

duckduckgo/brave/startpage/wikidata/qwant/mojeek/yahoo and `google` have all been
tried and are disabled: they CAPTCHA, return access-denied, or scrape their own
unrelated "related content" widgets as if they were real results. This is
search-engine bot detection keying on SearXNG's request fingerprint, not this
instance's IP -- see
[ADR-041](../../../docs/decisions/ADR-041-searxng-egress-fingerprint-blocking.md).

Two general-web engines are enabled:

- `bing` -- parses server-rendered results.
- `google cse` -- the Custom Search JSON API on a separate host
  (`cse.google.com`), not the JS-rendered `google.com/search` that `google` uses;
  see [ADR-060](../../../docs/decisions/ADR-060-searxng-google-cse-reenable.md).

The robust long-term fix remains SearXNG's official `braveapi` engine (a real API,
not scraped) -- needs a paid Brave Search API key, not wired up here.

## AI answer

`ai_answer.py` (ConfigMap `searxng-ai-answer`, mounted into the image's plugin
directory) puts a short answer with source links above the results.

- The results page is not delayed: it only carries a token, and the browser then
  streams the text from `/ai_answer/<token>`.
- The pod loads the top six result pages (1.5 s limit, public addresses only) and picks
  the passages that match the query. Those sites see a request from the home IP even if
  nobody clicks the result.
- The Cloudflare Worker in `worker/` writes the answer with `gpt-oss-120b`. It gets the
  query and the passages, nothing else
  ([ADR-096](../../../docs/decisions/ADR-096-searxng-answers-from-workers-ai.md)).
- Without the Worker (no Secret, error, daily limit reached) the local model
  `homelab-chat` on the Ollama LXC answers from fewer pages.
- Queries of three words or more are answered on their own; shorter ones show a
  button, because they are mostly site names.
- With the local model, a newer search cancels the older answer of the same browser tab.
  It writes two answers at once and queues the rest.
- If no answer arrives, the box offers a retry button.
- To turn it off, disable "KI-Antwort" in the SearXNG preferences (per browser), or
  set `active: false` in `settings.yml`.

If an image update breaks it, SearXNG fails at start or shows no box; remove the
`searx.plugins.ai_answer.SXNGPlugin` entry and both `ai-answer` mounts.

### Worker

- Limits: `worker.js` stops at 9,000 neurons a day, below the 10,000 the Workers Free plan
  includes. That is about 125 answers. The Free plan has no payment: past its own limit
  Cloudflare returns an error. Do not switch the account to Workers Paid for this.
- Access: requests need a bearer token. The Worker only knows its SHA-256 hash
  (`TOKEN_SHA256`). URL and token are in Ansible Vault as `vault_searxng_ai_worker_url` and
  `vault_searxng_ai_worker_token`; `ansible/searxng-ai-worker-secret.yml` writes them into
  the Secret `searxng-ai-worker`.
- Usage today: `curl -H "Authorization: Bearer <token>" <url>`.
- Deploy a change: `cd worker && npx wrangler deploy --var TOKEN_SHA256:<hash>`.
