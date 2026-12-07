# NEXORA — Retrieval & Data Engine

Standalone implementation of the Retrieval and Data role specified in the NEXORA project presentation (Tables 6–8). This repository implements document processing, retrieval, evidence citations, storage adapters and a demo UI. It is not the full multi-agent NEXORA platform.

## 1. Start immediately (Windows PowerShell)

Install Node.js 22 LTS (or newer compatible LTS). Extract the ZIP and open its `nexora-retrieval` folder in VS Code. Run:

```powershell
Copy-Item .env.example .env
node --version
npm start
```

Open http://localhost:8080. Create an account, upload `samples/nexora-demo.txt`, and ask **Which database stores vector embeddings?**. Try Inspect retrieval, switch strategies, and ask **How many moons does Neptune have?** to demonstrate abstention. No npm dependency installation or API key is needed in local mode. Local storage survives restarts in `data/`; if JWT_SECRET is empty, sign in again after restarting. To generate a persistent secret, run `node -e "console.log(require('crypto').randomBytes(48).toString('hex'))"` and paste the output into `.env`.

For PDFs, install Poppler (`pdfinfo` and `pdftotext` must be in PATH). Check with `pdftotext -v`. Or use Docker Desktop (Linux containers) instead, which already includes Poppler:

```powershell
Copy-Item .env.example .env
 docker compose up --build -d
```

Open http://localhost:8080. Stop with `docker compose down`; do not use `-v` unless you intend to delete all local data. The Docker volume is separate from the native data directory. PDF supports selectable text, up to 150 pages; scanned PDF OCR is not included. Uploads are capped at 10 MB, 600 chunks per file and 3,000 ready chunks per user.

## 2. Enable semantic embeddings and a generative LLM

Set `.env` (requires an account with API access and billing where applicable):

```dotenv
AI_BASE_URL=https://api.openai.com/v1
AI_API_KEY=YOUR_API_KEY
EMBEDDING_MODEL=text-embedding-3-small
EMBEDDING_DIM=1536
CHAT_MODEL=gpt-4o-mini
```

These model IDs are examples; confirm availability with your provider. Other OpenAI-compatible endpoints can be configured if they implement the same embeddings and chat/completions contracts. Restart and **re-upload** documents after changing embedding model/dimension. Use a new Qdrant collection when changing models, even with the same dimension. Old indexes are not automatically migrated. Without external embeddings, the system uses deterministic hashed lexical vectors (not true semantic embeddings). Without a chat model, it displays a relevant exact excerpt, not a synthesized answer. External mode sends document text and user questions to the configured AI provider; only upload approved data. ChatGPT subscriptions do not include API billing.

## 3. Architecture

```mermaid
flowchart LR
  UI[Demo UI or team React UI] --> API[REST API / JWT]
  API --> ING[Extract + page-aware chunking]
  ING --> EMB[Embedding provider]
  EMB --> Q[Qdrant]
  ING --> S3[S3 originals]
  ING --> M[MongoDB metadata and chunks]
  API --> RET[Hybrid retrieval / BM25 + vector + RRF]
  RET --> Q
  RET --> M
  RET --> R[Redis cache]
  RET --> GEN[Extractive or LLM answer]
  GEN --> CHECK[Exact quote check and citations]
  CHECK --> API
```

Local mode uses the native Node HTTP server, JSON metadata, local cosine search, in-memory cache and disk files. Cloud mode mounts the same API handler in Express and uses MongoDB, Qdrant, Redis and S3. Chunk size is 180 words, overlap 35 words, and chunks never cross PDF page boundaries. BM25 operates on the bounded set of authorized chunks; reciprocal rank fusion combines ranks (not raw scores). Cache keys include owner, selected document versions, model, strategy, question and top-K. Queries only search ready documents, owner-filtered in both MongoDB and Qdrant. Upload and deletion are serialized per owner in a single process. Redis is used for result caching, not JWT sessions or distributed rate limiting.

## 4. AWS deployment (single EC2 VM, academic demonstration)

You must create the AWS resources yourself; this bundle has not been deployed. AWS charges may apply. Use a Linux EC2 instance with Docker Engine and Compose v2 installed, initially about 4 GB RAM or more, an encrypted EBS volume and security group allowing SSH only from your IP. Do not open 27017, 6379, 6333 or 8080 publicly.

1. Create a private S3 bucket in your chosen region, block all public access, enable default encryption. Attach an EC2 IAM role with the restricted bucket permissions in `deploy/s3-policy.example.json` (replace `REPLACE_BUCKET`). The AWS SDK can obtain temporary credentials from the instance role. If using IMDSv2 from bridge-network containers, configure the instance metadata response hop limit to 2, and do not expose metadata to untrusted workloads. Alternatively inject short-lived credentials securely; never commit them.
2. Copy the project to EC2 with `scp -r nexora-retrieval ubuntu@YOUR_EC2_IP:~/` (use your actual SSH username/key), or clone your own repository. SSH into EC2 and `cd ~/nexora-retrieval`.
3. `cp .env.example .env` and `chmod 600 .env`. Edit `.env`: set MODE=cloud, JWT_SECRET to a strong random value, S3_BUCKET to your bucket name, AWS_REGION to the bucket region. Set optional AI variables as in section 2; use a distinct QDRANT_COLLECTION name if changing embeddings. The Compose file configures internal DB hostnames automatically. Do not add a Qdrant key unless Qdrant is configured with the same key. Database services are isolated on the Compose network, not authenticated internally; use a dedicated trusted VM for this demo.
4. Run:

```bash
# Create a secret (paste into .env; do not commit)
openssl rand -hex 48
# Build and start
docker compose -f compose.cloud.yaml up --build -d
# Inspect logs and health
docker compose -f compose.cloud.yaml ps
docker compose -f compose.cloud.yaml logs -f app
# In another terminal:
curl http://127.0.0.1:8080/api/retrieval/health
```

If a database is still starting, the app's restart policy retries startup. First test securely from your laptop via SSH forwarding: `ssh -L 8080:127.0.0.1:8080 ubuntu@YOUR_EC2_IP`. Then open localhost:8080, register, upload, query and delete. Confirm storage in S3, MongoDB and Qdrant using authenticated server-side tooling. Never expose the database ports.

5. For public HTTPS access, point a domain/subdomain to the EC2 public IP, allow inbound TCP 80 and 443, install Caddy on the host, replace `retrieval.example.com` in `deploy/Caddyfile.example`, copy to `/etc/caddy/Caddyfile`, run `sudo caddy validate --config /etc/caddy/Caddyfile` and `sudo systemctl reload caddy`. Ensure the domain resolves and certificate issuance succeeds before sharing. Create intended accounts first and set `ALLOW_REGISTER=false` for a private demo; restart the app with `docker compose -f compose.cloud.yaml up -d --force-recreate app`. Do not expose the app directly over HTTP.
6. Check health, run the API smoke cases below on the deployed instance, monitor expenses, configure backups for Mongo/Qdrant/S3, and stop/delete resources after the demo if no longer needed. Redis cache is disposable. Avoid `docker compose down -v` on a real deployment.

References: [Qdrant Query API](https://api.qdrant.tech/api-reference/search/query-points/), [AWS JavaScript SDK credentials](https://docs.aws.amazon.com/sdk-for-javascript/v3/developer-guide/setting-credentials-node.html).

## 5. REST integration contract

All protected endpoints require `Authorization: Bearer <JWT>` (same-origin demo UI). Authenticate with `POST /api/auth/register` or `/api/auth/login`, JSON `{"email":"student@example.com","password":"choose-a-strong-password"}`. JWT issuer is `nexora`, audience `nexora-retrieval`, subject is the user UUID, HS256 expiry 24h. Team backend should agree on issuer/audience/secret or replace the verifier with its own trusted auth integration; never accept a client-supplied user ID. Prefer backend-to-backend calls or a same-origin reverse proxy; CORS is intentionally not enabled.

| Method | Route | Body / result |
|---|---|---|
| GET | `/api/retrieval/health` | storage and provider mode |
| POST | `/api/documents/upload?filename=notes.pdf` | raw file bytes (not multipart), returns document/status |
| GET | `/api/documents` | owned documents |
| GET | `/api/documents/:id/status` | current status |
| DELETE | `/api/documents/:id` | removes source and index |
| POST | `/api/retrieval/search` | query and ranked passages |
| POST | `/api/rag/query` | grounded answer, evidence, timing |
| GET | `/api/chats` | latest 50 chat snapshots |

Query JSON:

```json
{"query":"What is Qdrant?","strategy":"hybrid","topK":5}
```

Optional `documentIds` array restricts the retrieval. Omitting it searches all ready documents; passing `[]` searches none. IDs not owned/ready return 404. The search endpoint returns `results` with `id`, `documentId`, `filename`, `page`, `index`, `text`, `score`. The RAG endpoint returns `answer`, `citations` (number, chunkId, documentId, filename, page, quote), `abstained`, `answerMode`, `cacheHit`, `latencyMs`, `retrieved`. `page:null` means TXT/MD. Scores differ between strategies and must not be interpreted as calibrated confidence.

Example for the agent workflow developer (`token` must come from authenticated request context):

```js
export async function retrieveForAgent({query, documentIds, token}) {
  const r = await fetch(process.env.RETRIEVAL_URL + '/api/retrieval/search', {
    method: 'POST',
    headers: {Authorization: `Bearer ${token}`, 'Content-Type': 'application/json'},
    body: JSON.stringify({query, documentIds, topK: 5, strategy: 'hybrid'}),
    signal: AbortSignal.timeout(45000)
  });
  if (!r.ok) throw new Error(`Retrieval failed: ${r.status}`);
  return (await r.json()).results;
}
```

The team can register this function as a LangGraph tool or use the `/api/rag/query` endpoint for the entire answer. Keep tokens outside model-visible tool arguments. The full team's LangGraph workflow, streaming chat and React/Redux frontend are not included; the demo UI is vanilla HTML/CSS/JS and is intended for independent testing.

## 6. Testing and research

```bash
npm test
npm run evaluate
```

Tests exercise the real local REST server, user isolation, login token checks, upload, duplicates, cache, citations, abstention, restart persistence and deletion. PDF test runs when Poppler is available. The evaluation harness compares local dense/keyword/hybrid retrieval on a six-question synthetic benchmark, with Recall@3, Precision@3 (denominator fixed at 3), MRR, abstention accuracy and latency. It does not establish novelty or paper-grade accuracy. Expand to a fixed human-labelled set of real PDFs including paraphrases, technical terms, no-answer cases and adversarial content. Hold out test questions, compare with a no-RAG LLM baseline, measure claim-level support manually with two judges, measure cloud p50/p95 latency and cost from provider usage. Record dataset, model, chunk size and random/experiment settings. Never present the smoke benchmark as scientific evidence.

## 7. Important limitations / security checklist

- Exact quote matching proves the quoted text is present, **not** that every generated claim is entailed by the quote. Extractive mode selects lexical matches and can retrieve irrelevant passages. Both modes need human evaluation; no guarantee of no hallucinations. LLM output with malformed or unverifiable citations falls back to extractive mode. Provider failures return errors instead of fabricated output.
- Ingestion is synchronous; long files can exceed a reverse proxy's timeout. Failed or interrupted indexing records stay excluded from search; delete and retry. Cross-store writes are not transactional and can leave orphaned records until deletion succeeds. Use a durable queue, reconciliation and retries for production.
- Single-instance prototype. Rate limits are process-local and database network trust is not sufficient for multi-tenant production. Add authenticated/TLS DB connections, centralized rate limits, token rotation/revocation, account lifecycle, quotas, monitoring and a security review before public production.
- Document deletion removes the original and index, but previous chat snapshots may retain quoted text. Cache entries expire in five minutes and cannot be found by new retrievals after deletion. Local JSON is not encrypted at rest; use encrypted storage and managed backup/retention policies. S3 versioning/backups may retain versions after logical deletion.
- No OCR, DOCX, PDF images/tables interpretation, semantic reranker, adaptive chunking or streaming output in this release. PDF layout text can be imperfect. The deployment files and external provider mode need live credentialed testing. Docker/npm registry were unavailable in the build environment, so cloud dependency install and container startup are not verified; there is no lockfile yet. Run `npm install` and commit the generated lockfile after checking dependencies before production.
