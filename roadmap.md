# Roadmap: Smart `/desk` Slack Command

> **Goal**: Replace the basic Outline `/desk` slash command with a custom Slack app that returns tiered, context-rich search results with verbatim excerpts from source documents. No generative AI — all results are deterministic and traceable. Designed to expand into a multi-system search hub (Google Drive, Slack archives, WordPress, Coda/n8n).

> **GCP Project**: `the-desk-484516` · **Outline**: `https://desk.coloradosun.com` · **Slack workspace**: The Colorado Sun

---

## Architecture Overview

```
Slack ──POST /desk──▶ Cloud Run (desk-bot) ──POST /api/documents.search──▶ Outline (VM)
                            │
                            ├── Tiered relevance scoring (deterministic)
                            ├── Markdown structure parsing (tables, headings, lists)
                            └── Block Kit formatting ──POST response_url──▶ Slack
```

- **desk-bot** is a Python (FastAPI) service deployed on Cloud Run in `us-central1`
- Completely isolated from the Outline VM — no shared containers, no startup script changes
- Connects to Outline via its public API at `https://desk.coloradosun.com`
- Scales to zero when idle (cost-efficient for ~50 users)

---

## Phase 1: Foundation — Custom Slack App + Outline Search Proxy

### Prerequisites

- [ ] Create a dedicated "Desk Bot" user in Outline with read access to all collections
- [ ] Generate an Outline API key for that user
- [ ] Create a new Slack app (not the renamed Outline integration) with:
  - `/desk` slash command pointing to the Cloud Run URL
  - Interactivity enabled (for "Go Deeper" button)
  - Bot token scopes: `commands`, `chat:write`
- [ ] Store secrets in GCP Secret Manager:
  - `desk-bot-slack-signing-secret`
  - `desk-bot-slack-bot-token`
  - `desk-bot-outline-api-key`

### Implementation

1. **Create `desk-bot/` directory** with:
   - `main.py` — FastAPI app handling `/desk` slash command
   - `Dockerfile` — Python 3.12 slim image
   - `requirements.txt` — `fastapi`, `uvicorn`, `httpx`, `mistune`

2. **Slash command flow**:
   - Receive POST from Slack → verify request signature using signing secret
   - Immediately return HTTP 200 (empty body) to meet Slack's 3-second deadline
   - In a background task: query Outline API, format results, POST to `response_url`

3. **Deploy to Cloud Run**:
   - Build container image via Cloud Build or `gcloud run deploy --source`
   - Add Cloud Run service, IAM bindings, and secret references to `terraform/main.tf`
   - Cloud Run service account needs `roles/secretmanager.secretAccessor`
   - No load balancer needed — Cloud Run provides HTTPS endpoint directly

4. **Add management shortcuts** to `desk-shortcuts.sh`:
   - `desk-bot-logs` — view Cloud Run logs
   - `desk-bot-deploy` — deploy latest code to Cloud Run

### Files to create

```
desk-bot/
├── main.py              # FastAPI app
├── search.py            # Outline API client + search logic
├── formatting.py        # Slack Block Kit message builder
├── excerpt.py           # Markdown structure parser + excerpt extractor
├── config.py            # Environment/secret loading
├── Dockerfile
├── requirements.txt
└── tests/
    ├── test_search.py
    ├── test_excerpt.py
    └── test_formatting.py
```

### Files to modify

- `terraform/main.tf` — add Cloud Run service, IAM, Artifact Registry repo
- `terraform/variables.tf` — add `desk_bot_image` variable
- `desk-shortcuts.sh` — add bot management shortcuts

### Verification

- [ ] `/desk hello` returns Outline search results formatted with Block Kit
- [ ] Response arrives within 2 seconds
- [ ] Outline VM is completely unaffected by bot deploys/restarts
- [ ] Slack signature verification rejects forged requests

---

## Phase 2: Tiered Relevance + Smart Excerpts

### Tiered Scoring

Outline's API returns a `ranking` float (PostgreSQL `ts_rank`) and a `context` HTML snippet. The bot adds deterministic heuristics on top:

| Tier | Criteria | Display |
|------|----------|---------|
| **1 — Direct Hit** | Title contains query terms, OR ranking > high threshold | 1-2 results with expanded excerpts |
| **2 — Strong Match** | Ranking > medium threshold, body match | 3-5 results with standard snippets |
| **3 — Related** | Lower ranking results | Compact list: title + collection only |

Heuristics (all deterministic, no ML):
- Exact phrase match in title → always Tier 1
- Multiple query words in title → Tier 1
- Single query word in title → Tier 2
- Body-only match → Tier 2 or 3 based on ranking score

### Smart Excerpt Extraction

For Tier 1 results, fetch the full document Markdown (already included in the API response) and parse its structure to extract the most relevant section:

- **Table matches**: Find the row(s) containing query terms → extract header row + matching row(s). *This is how `/desk css class for white link` works: it finds the `.white-link` row in the CSS index table and shows it directly in Slack.*
- **Heading section matches**: Extract the heading + first ~100 words of that section.
- **List item matches**: Extract matching item(s) with parent context.
- **Fallback**: Use Outline's built-in `context` snippet with `snippetMinWords=40, snippetMaxWords=80`.

All excerpts are **verbatim text** from the source document. No rewriting, no summarization.

### Slack Block Kit Layout

```
┌─────────────────────────────────────────────┐
│ 🔍 Results for: "css class for white link"  │  ← Header
├─────────────────────────────────────────────┤
│ ★ CSS special style index                   │  ← Tier 1: Title (linked)
│ Technical Docs · Updated Apr 3              │  ← Context block
│                                             │
│ > | Selector    | Description             | │  ← Extracted table row
│ > | .white-link | Forces href color white | │
│                                             │
│ [Open in Outline]                           │  ← Button (URL)
├─────────────────────────────────────────────┤
│ Also relevant:                              │  ← Tier 2 header
│ • Template CSS overrides — "Custom styles…" │
│ • Site design system — "Color variables…"   │
├─────────────────────────────────────────────┤
│ [Go Deeper] [View all in Outline]           │  ← Actions
└─────────────────────────────────────────────┘
```

### Verification

- [ ] `/desk css class for white link` → Tier 1 with `.white-link` table row extracted
- [ ] `/desk budget` → Tier 1 if a doc titled "Budget" exists; Tier 2 body matches otherwise
- [ ] Empty query → helpful usage message
- [ ] No results → friendly "nothing found" message with suggestions
- [ ] Block Kit renders correctly on desktop and mobile Slack

---

## Phase 3: "Go Deeper" Interactive Mode

### Implementation

1. **Register interactivity URL** in Slack app settings (points to Cloud Run)
2. **Handle button click**: When user clicks "Go Deeper":
   - Acknowledge the interaction (HTTP 200)
   - Re-query Outline with `limit=25`
   - Also query `documents.search_titles` for title-only matches
   - Return expanded results grouped by collection
3. **"View all in Outline" button**: Deep links to `https://desk.coloradosun.com/search/{query}`

### Verification

- [ ] "Go Deeper" returns more results than the initial response
- [ ] Results are grouped by collection with clear headers
- [ ] "View all in Outline" opens the correct search in browser

---

## Phase 4: Multi-System Connectors (Future — Design Only)

### Connector Interface

```python
class SearchConnector:
    """Base interface for all data source connectors."""

    name: str           # e.g., "outline", "google-drive", "slack"
    
    async def search(self, query: str, limit: int = 5) -> list[SearchResult]:
        """Returns ranked results from this data source."""
        ...

@dataclass
class SearchResult:
    title: str
    url: str
    snippet: str        # Verbatim excerpt from source
    score: float        # Normalized 0.0–1.0
    source: str         # Connector name
    metadata: dict      # Source-specific (collection, channel, folder, etc.)
```

### Planned Connectors

| Connector | Data Source | Auth | Notes |
|-----------|------------|------|-------|
| `OutlineConnector` | Outline API | API key | Phase 1 — implemented first |
| `GoogleDriveConnector` | Google Drive API | Service account | Search files shared with the org |
| `SlackArchiveConnector` | Slack search API | Bot token | Search message history |
| `WordPressConnector` | WordPress REST API | App password | Search published posts |
| `CodaConnector` | Coda API | API token | Search docs and tables |

### Result Aggregation

- Each connector returns normalized scores (0.0–1.0)
- Configurable source weights (e.g., Outline 1.0, Drive 0.8, Slack 0.6)
- Merged results are re-tiered using the same Tier 1/2/3 logic
- Results display their source icon/label so users know where each result came from

---

## Decisions Log

| Decision | Choice | Rationale |
|----------|--------|-----------|
| Language | Python (FastAPI) | Lightweight, excellent Markdown parsing (`mistune`), fast enough |
| Hosting | Cloud Run | Isolated from Outline VM, scales to zero, independent deploys |
| Ranking | Deterministic (Postgres `ts_rank` + heuristics) | No hallucination risk, 100% reproducible, always traceable to source |
| Excerpts | Verbatim extraction from Markdown structure | No rewriting or summarization — what you see is what's in the doc |
| Slack app | New app (not the Outline integration) | Clean separation, own credentials, extensible to other systems |
| Scope | Phases 1-3 now, Phase 4 design only | Ship useful search first, expand to other systems later |

---

## Operational Notes

### The bot does NOT touch the Outline VM

- No changes to `startup-script.sh` or `docker-compose.yml`
- Bot communicates with Outline only via its public HTTPS API
- VM reboots, Outline upgrades, and startup script changes have zero impact on the bot
- Bot outages have zero impact on Outline

### Secrets

All secrets live in GCP Secret Manager (`the-desk-484516`):

| Secret | Purpose |
|--------|---------|
| `desk-bot-slack-signing-secret` | Verify incoming Slack requests |
| `desk-bot-slack-bot-token` | Post messages to Slack |
| `desk-bot-outline-api-key` | Authenticate Outline API searches |

### Cost

Cloud Run free tier: 2M requests/month, 360K vCPU-seconds, 180K GiB-seconds. A ~50-user org doing a few dozen `/desk` queries per day will be well within free tier.

### Caching

60-second TTL in-memory cache for identical queries. Prevents redundant Outline API calls when multiple users search the same term in quick succession. Cache is per-instance and resets on cold starts — no external cache dependency.

---

## Getting Started (Next Session)

1. Start with Phase 1 prerequisites: create the Slack app, generate the Outline API key, add secrets to Secret Manager
2. Scaffold `desk-bot/` with the FastAPI app, Dockerfile, and basic Outline search proxy
3. Deploy to Cloud Run and verify the slash command works end-to-end with basic results
4. Then layer on Phase 2 (tiered scoring + smart excerpts) iteratively
