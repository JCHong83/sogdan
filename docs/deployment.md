# Deployment

Production runs on **one Hetzner server managed by Coolify**, chosen to keep costs minimal at launch
(about €25 a month in all). `compose.production.yaml` describes the whole stack, and Coolify builds and runs it:

- **web** (`frontend/Dockerfile`): the Next.js website on `sogdan.com`
- **api** (`backend/Dockerfile`, FrankenPHP): the Laravel API on `api.sogdan.com`; also the admin dashboard at `/admin` and the Stripe webhook
- **queue**, **scheduler**, **reverb**: the same API image with other commands; Reverb is reachable on `ws.sogdan.com`
- **postgres**, **redis**, **meilisearch**: in containers, with their data in Docker volumes
- **backup** (`backend/docker/backup/`): an hourly `pg_dump` uploaded to a Cloudflare R2 bucket

The browser only talks to the website (and to `ws.sogdan.com` for live updates). Next.js forwards `/api/*` and
`/sanctum/*` to the api container inside the Docker network, so the sign-in cookies belong to the website's own
domain and CORS isn't needed. Coolify's proxy (Traefik) handles TLS; no container publishes a port.

When revenue allows, move the database to a managed one with point-in-time recovery first: everything on one
server means a dead server takes the site down until it is rebuilt from git and the latest dump.

## Services

| Service | Purpose | Choice |
|---|---|---|
| Server | everything below | Hetzner Cloud CX33 (4 vCPU, 8 GB; Germany or Finland). Builds run on it too, so 4 GB (CX23) needs swap |
| PostgreSQL 17 | all data | container; hourly dumps to R2, kept 30 days |
| Redis | cache, queue, rate limits | container, append-only file so queued jobs survive restarts |
| Meilisearch | directory search | container; rebuilt from the database with `php artisan scout:import` |
| Cloudflare R2 (EU jurisdiction) | logos and product images (public bucket on `media.sogdan.com`); message attachments (private bucket); database dumps (private bucket) | about $1 a month at launch, no download fees |
| Amazon SES (EU region, SMTP) | verification, messages, billing | SPF, DKIM and DMARC for the sending domain |
| Reverb | live inbox updates | the `reverb` container |
| Stripe | Pro subscriptions | see `backend/.env.example` |
| DeepL | machine translation (Pro) | DeepL API Pro key (texts deleted after translation, as the privacy policy says) |
| Anthropic | AI search (Pro) | Claude Console organization and API key; see Go-live steps 4 |
| Sentry | error monitoring | one project for the API, one for the website (free plan) |
| Plausible | visitor statistics | EU-hosted; `PLAUSIBLE_DOMAIN=sogdan.com` |

## Coolify

1. **Server:** create the Hetzner server (Ubuntu LTS) with your SSH key. In Hetzner's firewall allow 22 (from your
   IP only, if you can), 80 and 443. Install Coolify with its one-line installer, open `http://<server-ip>:8000`
   and create the admin account at once.
2. **Coolify's own domain:** give the dashboard a domain (e.g. `coolify.sogdan.com`), then close ports 8000, 6001
   and 6002 in the firewall. Turn on automatic security updates (`unattended-upgrades`) on the server.
3. **Resource:** New resource → Git repository (connect GitHub) → build pack **Docker Compose**, compose file
   `/compose.production.yaml`.
4. **Domains** (per service, in the resource's settings): `web` → `https://sogdan.com:3000` (add `www.sogdan.com`
   with a redirect to the main domain), `api` → `https://api.sogdan.com:8000`, `reverb` → `https://ws.sogdan.com:8080`.
   The number is the container port. DNS: an A record for each name pointing to the server.
5. **Environment variables:** see below. Then deploy. Each deploy rebuilds the images and replaces the containers;
   the api container migrates the database when it starts.
6. **After the first deploy** (Coolify's terminal on the `api` container):
   `php artisan scout:import "App\Models\Company"`, then make your account a platform admin
   (Admin → Users, or `role = 'platform_admin'` in the database).

Logs: Coolify shows each container's output. Laravel's own log is `storage/logs/` in the `storage` volume, kept 30
days as the privacy policy says.

## Environment (Coolify)

The compose file sets everything that is the same on every install (database host, queue driver, log retention,
`APP_ENV=production`, `APP_DEBUG=false`…). Set these in Coolify; the ones marked `:?` in the compose file are required.

```dotenv
APP_KEY=base64:…               # `openssl rand -base64 32`, prefixed with base64:
APP_URL=https://api.sogdan.com
FRONTEND_URL=https://sogdan.com
SANCTUM_STATEFUL_DOMAINS=sogdan.com,www.sogdan.com
FRONTEND_API_KEY=…             # `openssl rand -hex 32`; server-rendered pages skip the per-IP limit with it
DB_PASSWORD=…                  # `openssl rand -hex 24`
MEILI_MASTER_KEY=…             # `openssl rand -hex 24`
REVERB_APP_KEY=…  REVERB_APP_SECRET=…   # `openssl rand -hex 16` each
REVERB_PUBLIC_HOST=ws.sogdan.com
ADMIN_ALLOWED_IPS=             # optional: office/VPN ranges for /admin

# Cloudflare R2 (an API token with read/write on the media and attachments buckets)
AWS_ACCESS_KEY_ID=…  AWS_SECRET_ACCESS_KEY=…
AWS_ENDPOINT=https://<account-id>.eu.r2.cloudflarestorage.com
AWS_BUCKET=sogdan-media        # public, served on the custom domain below
AWS_URL=https://media.sogdan.com
ATTACHMENTS_BUCKET=sogdan-attachments   # private; /api/health fails until it is set

# Database dumps: a separate R2 token limited to the backups bucket
BACKUP_BUCKET=sogdan-backups
BACKUP_ACCESS_KEY_ID=…  BACKUP_SECRET_ACCESS_KEY=…
BACKUP_PING_URL=               # optional: a healthchecks.io check, which alerts when hourly pings stop

# Amazon SES (SMTP credentials, created in the SES console)
MAIL_HOST=email-smtp.eu-central-1.amazonaws.com
MAIL_USERNAME=…  MAIL_PASSWORD=…
MAIL_FROM_ADDRESS=hello@sogdan.com

STRIPE_KEY=…  STRIPE_SECRET=…  STRIPE_WEBHOOK_SECRET=…  STRIPE_PRICE_PRO_MONTHLY=…  STRIPE_PRICE_PRO_YEARLY=…
TRANSLATION_DRIVER=deepl  DEEPL_KEY=…
AI_SEARCH_DRIVER=claude  ANTHROPIC_API_KEY=…
SENTRY_LARAVEL_DSN=…  SENTRY_TRACES_SAMPLE_RATE=0.1   # EU region (*.ingest.de.sentry.io); data retention 30 days
NEXT_PUBLIC_SENTRY_DSN=…  SENTRY_AUTH_TOKEN=…  SENTRY_ORG=…  SENTRY_PROJECT=…
PLAUSIBLE_DOMAIN=sogdan.com
```

The website's public values (`NEXT_PUBLIC_*`, the API and admin addresses) are compiled into its build, so after
changing one, redeploy. `TRUSTED_PROXIES=*` is set by the compose file, which is safe only because the api
container is reachable solely through Coolify's proxy and the website container: never publish its port.

PHP settings (`backend/docker/production/php.ini`): `expose_php = Off` and `zend.exception_ignore_args = On`, so
stack traces in logs don't carry function arguments.

## Trying the production stack locally

```sh
docker compose -p sogdan-prod --env-file prod.env -f compose.production.yaml up -d --build
```

with a `prod.env` holding the variables above (dummy storage and mail values work; health checks don't contact
them). No ports are published, so add an override file that maps `api` and `web` to local ports. Remove it all
with `docker compose -p sogdan-prod -f compose.production.yaml down -v`.

## Monitoring

- **Uptime:** check `https://api.sogdan.com/api/health` every minute; it answers 503 naming the failing part (database, cache, search, scheduler, queue). Also check `https://sogdan.com/en` so the website itself is covered. Any uptime service works (Better Stack, UptimeRobot, Oh Dear…); free plans are enough.
- **Backups:** `BACKUP_PING_URL` (healthchecks.io, free) alerts when the hourly dump stops arriving.
- **Disk:** Coolify can alert when the server's disk fills up; old build images are cleaned up by Coolify.
- **Errors:** Sentry, with alerts for new issues. Both apps send no personal data: no user details, cookies, headers or request bodies.
- **Stripe:** watch webhook failures in the Stripe dashboard.

## Backups

| What | How | Keep |
|---|---|---|
| Database | `backup` container: `pg_dump` every hour to the `sogdan-backups` R2 bucket; a lifecycle rule on the bucket deletes dumps after 30 days. At most one hour of data can be lost | 30 days |
| Server | Hetzner's server backups (+20% of the server price), for a quick rebuild | 7 days |
| Files (R2) | R2 keeps one copy (no versioning), so a deleted file stays deleted. Acceptable for logos and product images, which companies can upload again | — |
| Search index | not backed up: rebuilt from the database (`php artisan scout:import`) | — |
| Redis | not backed up: cache and queue only | — |

To restore: download a dump from R2, then `pg_restore --clean --no-owner -d sogdan <file>` inside the postgres
container. Restore one into a scratch database once before launch, and after that every quarter, to make sure the
backups work.

## Go-live steps

In order, staging before production. Sections above give the details.

### 1. Business basics

- [x] Operator: Hong Jae Chol, sole trader (impresa individuale) under the regime forfettario, Via San Carlo 55, 20007 Cornaredo (MI), REA MI-2564660, VAT ID IT11620740966; in the legal texts and the site footer (the P.IVA must be on the home page, DPR 633/72 art. 35)
- [x] Domain sogdan.com bought
- [x] Mailboxes: `jc@sogdan.com` at Hostinger, with the aliases `hello@` (general contact, imprint, sender of the site's emails), `privacy@` (privacy requests and officer), `report@` (reports of illegal content and objections) and `dsa@` (DSA single point of contact). DNS (managed at Hostinger): MX, SPF, DKIM and DMARC (`p=none`) in place
- [ ] A test email to each alias from an outside account arrives in `jc@`
- [ ] Stripe and Anthropic accounts opened in the operator's name (steps 4 and 5)

### 2. Legal texts (`frontend/content/legal/`)

- [x] Operator, address, register, VAT ID, governing law (Italy), courts (Milan), lead authority (Garante), contact addresses and billing-record retention (10 years) filled in
- [ ] "Last updated" date in the terms and privacy policy, set on launch day
- [ ] Hosting providers and regions in the privacy policy (sections 4 and 5), once step 3 settles them
- [ ] Reviewed by a lawyer who knows Italian commercial law and the GDPR, then `<!-- draft -->` removed from each file. Points the drafts leave to the review, each marked in the text:
  - **Liability cap (terms 11.3).** Liability is limited to the fees paid in the last 12 months, at least €500. Under Italian law liability for intent or gross negligence can't be excluded (art. 1229 Civil Code), and onerous clauses in standard terms (limits of liability, the exclusive Milan court, automatic renewal) bind only if the customer approves them specifically (art. 1341–1342 Civil Code, "clausole vessatorie"). Online this usually means a second checkbox at signup listing those clauses; without it they could be void against an Italian customer. If the lawyer asks for one, the signup form needs that checkbox
  - **Transfers to Singapore, Hong Kong, the Philippines and Thailand (privacy section 5, still blank).** When a company there reads a message or profile from an EU company, personal data leaves the EU. Japan and Korea have EU adequacy decisions; these four don't, so the policy must name the legal basis (for example the European Commission's standard contractual clauses, or the exception for performing the contract the user asked for, art. 49 GDPR)
  - **Asian privacy laws.** Japan (APPI), Thailand (PDPA) and the Philippines (Data Privacy Act) may add duties of their own, such as notices or a local representative
  - **Korean domestic agent (privacy "Representatives").** Korea requires one only from foreign businesses above revenue or user thresholds (PIPA art. 31-2); very likely not needed, to be confirmed. If not, remove the line
  - **Identity documents in claims (privacy 2.7, claims with documents).** Companies without their own email domain upload an identity document, and some countries protect national ID numbers specially (Korea's resident registration number, for example). Confirm whether the policy needs to say more, or whether users should be asked to mask such numbers
  - **Anthropic's retention for AI search (privacy section 5 table).** 30 days, or nothing under zero data retention, once step 4 settles it
  - **Unclaimed register profiles.** Already cautious: street addresses from imports are never shown, contact people and claimed companies' addresses only to Pro members. Confirm this is enough, and that showing registers' business email and phone on unclaimed profiles is fine
- [ ] Professional translations of the reviewed texts added (they exist only in English)
- [ ] Data processing agreements accepted with every provider the privacy policy lists

### 3. Hosting and services (EU regions)

- [x] Production Docker setup: `compose.production.yaml`, `backend/Dockerfile`, `frontend/Dockerfile`, backup container (tested locally, including a restore)
- [ ] Hetzner server (CX33), firewall, Coolify installed and given its own domain (see Coolify above)
- [ ] Cloudflare R2: buckets `sogdan-media` (public, custom domain `media.sogdan.com`), `sogdan-attachments` and `sogdan-backups` (private), all with EU jurisdiction; a lifecycle rule deleting `postgres/` objects after 30 days; one API token for media and attachments, another for backups only
- [ ] Attachments on R2 tested: the attachments disk asks for AES256 server-side encryption (`config/filesystems.php`), which R2 may refuse; send a message with a file on staging
- [ ] Amazon SES in an EU region: domain verified, its DKIM records added at Hostinger and `include:amazonses.com` added to the existing SPF record (one SPF record naming both Hostinger and SES; two records break both), production access requested (out of the sandbox), SMTP credentials created. Once both send correctly, raise DMARC from `p=none` to `p=quarantine`
- [ ] DNS at Hostinger: A records for `sogdan.com`, `www`, `api`, `ws` and `coolify` to the server
- [ ] Sentry (two projects, EU region, 30-day retention)
- [ ] Plausible site `sogdan.com`
- [ ] Free uptime monitor and a healthchecks.io check for the backups

### 4. API keys

- [ ] **DeepL:** API Pro plan; `TRANSLATION_DRIVER=deepl`, `DEEPL_KEY`
- [ ] **Anthropic:** a Claude Console organization under the operating company, with billing and a monthly spend limit. An API key from a workspace kept for production, stored only in the platform's environment settings; `AI_SEARCH_DRIVER=claude`, `ANTHROPIC_API_KEY`, `AI_SEARCH_MODEL=claude-haiku-5-5`
- [ ] **Anthropic retention:** zero data retention is not a setting; ask Anthropic for it (Haiku 5.5 works under it). Until it is approved the standard retention applies, and the privacy policy must say so (placeholder in section 5)

An AI search with Haiku 5.5 costs a small fraction of a cent (estimate: about 2,000 input and 300 output tokens), so a company using its 300 monthly searches costs about €0.10.

### 5. Stripe

- [ ] Account activated for live payments (business verification)
- [ ] Product "Pro" with two EUR prices: €29 a month and €290 a year (as in terms 6.1)
- [ ] Stripe Tax left off: under the regime forfettario no VAT is charged (terms 6.2, pricing page). Checkout still collects customers' VAT IDs for the invoices. Revisit with the accountant before revenue nears €100,000 a year
- [ ] Customer portal set up: payment method, plan switch, cancellation, invoices
- [ ] Webhook to `https://api.sogdan.com/stripe/webhook` with `customer.subscription.*`, `customer.updated`, `customer.deleted`, `invoice.payment_action_required`, `invoice.payment_succeeded`, `invoice.payment_failed`
- [ ] `STRIPE_KEY`, `STRIPE_SECRET`, `STRIPE_WEBHOOK_SECRET`, `STRIPE_PRICE_PRO_MONTHLY`, `STRIPE_PRICE_PRO_YEARLY`: test mode on staging, live mode only in production

### 6. Deploy to staging

- [ ] Environment filled in in Coolify (see above); easy to miss: `ATTACHMENTS_BUCKET`, the backup token, `REVERB_PUBLIC_HOST`
- [ ] Deployed; `/api/health` answers 200 and the backup container logs `backup ok`
- [ ] Directory imported. The import files are not in git (`backend/storage/app/private/imports/`, see `docs/imports.md`): copy them to the server and run `php artisan companies:import <file> --source=<key>`, Wikidata first, because the register imports match existing companies by website:

  | Files | `--source` |
  |---|---|
  | `wikidata-companies.jsonl`, `it-furniture-wikidata.jsonl`, `jp-wikidata.jsonl`, `sg-wikidata.jsonl`, `hk-wikidata.jsonl`, `th-wikidata.jsonl`, `ph-wikidata.jsonl` | `wikidata` |
  | `fr-sirene.jsonl` | `sirene` |
  | `no-brreg.jsonl` | `brreg` |
  | `fi-prh.jsonl` | `prh` |
  | `sg-acra.jsonl` | `acra` |

  Then `php artisan scout:import "App\Models\Company"`, and spot-check profiles from each source. The local sample companies and test accounts are not carried over.
- [ ] Your account made a platform admin

### 7. Test on staging

- [ ] Sign-up and verification email, password reset
- [ ] Claiming a company, by domain email and with documents
- [ ] Upgrade with a Stripe test card, cancel in the portal; the webhook deliveries succeed in Stripe
- [ ] AI search with the real Anthropic key (its first live call), and DeepL translation
- [ ] Chat: live updates, attachments, the translator
- [ ] Admin panel, including its emailed sign-in code
- [ ] `make e2e` passing against staging (`E2E_BASE_URL=https://staging… E2E_MAILPIT_URL=…`, with a mail catcher on staging)

### 8. Monitoring and backups

- [ ] Uptime checks and alerts active
- [ ] A test error from each app seen in Sentry
- [ ] A database backup restored once

### 9. Launch

- [ ] Production set up like staging, with the live Stripe keys
- [ ] DNS for the production domains pointing to the server
- [ ] `https://sogdan.com/sitemap.xml` submitted to Google Search Console
- [ ] Sentry and Stripe webhook failures watched during the first days
