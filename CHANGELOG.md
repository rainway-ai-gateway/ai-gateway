# Changelog

## [v0.10.0.1] — 2026-12-04

Kubernetes manifest hotfix on top of v0.10.0.0. No component changed, no image was rebuilt — `ai-gateway:v0.10.0.1` is the same multi-arch index as `v0.10.0.0` (`sha256:cdc3fadfbc5ca2aa2323d957b2eee2b90552de6fac6d8ca87abec38aa0079e6d`). Only `kubernetes/` is affected; Docker Compose deployments need no action.

### Fixed

- **`epp` StatefulSet mounted a TLS certificate that EPP v0.3.0 no longer needs** (`kubernetes/deploy/ai-gateway-epp-deploy.yaml`). The manifest still carried the `epp-tls` ConfigMap, the `AI_GATEWAY_EPP_TLS_CERT` / `AI_GATEWAY_EPP_TLS_KEY` env vars and their `subPath` mounts. EPP v0.3.0 serves the ext-proc gRPC channel in plaintext by default, so the mounts were dead weight — and the self-signed certificate they carried shipped in the repository. All four pieces are removed; the container now runs with `TZ`, `AI_GATEWAY_API_ADDR`, `AI_GATEWAY_API_TOKEN` and `AI_GATEWAY_EPP_GROUP` only. Deployments that need TLS can still set the two env vars themselves.
- **Demo backend Service carried the retired discovery label** (`kubernetes/deploy/llm-d-inference-sim-deploy.yaml`). It used `bfe-product: AI_product`, which the retired `bfe-service-controller` read. The AI Gateway Controller v1.1.0 filters on `ai-gateway-api-name` instead (`internal/controllers/filter/label.go`), so the label was never matched. Renamed to `ai-gateway-api-name`. The image is untouched.

### Documentation

- `kubernetes/README.md`, `kubernetes/README_CN.md`, `kubernetes/BUILD_GUIDE.md`, `kubernetes/BUILD_GUIDE_CN.md` and `AGENTS.md` still documented `bfe-product: AI_product` as the required backend-Service label. All 12 occurrences corrected to `ai-gateway-api-name`, together with the surrounding wording (it described `service-controller`, which no longer exists), the sample image list (was pinned at bfe v1.8.4 / api v0.0.6 / service-controller v1.0.0) and the log-collection selector (`app=service-controller` → `app.kubernetes.io/name=bfe-ai-gateway-controller`).
- The EPP row in the README manifest table no longer claims a TLS ConfigMap is deployed.

### Upgrade

Kubernetes only:

```bash
kubectl apply -k kubernetes/
```

This rolls the `epp` StatefulSet (the pod template changed) and updates the demo backend Service label. The `epp-tls` ConfigMap that v0.10.0.0 created is **not** removed by `apply` — delete it by hand if you deployed it:

```bash
kubectl -n ai-gateway-system delete configmap epp-tls
```

The label rename only matters if you run the demo backend with the AI Gateway Controller. `apply` produces an update event on the Service, which the label filter now passes, so the controller reconciles the pool on its own — no extra step. Note that renaming a label does not delete a pool that was created earlier: only deleting the Service runs the finalizer.

No database change, no configuration change, no API change.

## [v0.10.0.0] — 2026-11-29

Component refresh: BFE v1.10.0, ai-gateway-api v0.2.0, Dashboard v0.2.0, conf-agent v0.1.0. EPP v0.3.0, log-reader v1.6.0, observability v0.1.0 and the AI Gateway Controller v1.1.0 are unchanged.

### Updated Components

| Component | Version |
|---|---|
| BFE | [v1.10.0](https://github.com/bfenetworks/bfe/releases/tag/v1.10.0) |
| AI Gateway API | [v0.2.0](https://github.com/rainway-ai-gateway/ai-gateway-api/releases/tag/v0.2.0) |
| Dashboard | [v0.2.0](https://github.com/rainway-ai-gateway/ai-gateway-web/releases/tag/v0.2.0) |
| conf-agent | [v0.1.0](https://github.com/rainway-ai-gateway/conf-agent/releases/tag/v0.1.0) |
| AI Gateway EPP | [v0.3.0](https://github.com/rainway-ai-gateway/ai-gateway-epp/releases/tag/v0.3.0) (unchanged) |
| AI Gateway Controller | [v1.1.0](https://github.com/rainway-ai-gateway/ai-gateway-controller/releases/tag/v1.1.0) (unchanged) |
| Log Reader | [v1.6.0](https://github.com/rainway-ai-gateway/log-reader/releases/tag/v1.6.0) (unchanged) |
| Observability | [v0.1.0](https://github.com/rainway-ai-gateway/ai-gateway-observability/releases/tag/v0.1.0) (unchanged) |

### Added

- **Access-log header whitelist** (bfe#1506): `mod_access_pb3` now collects request/response headers named in the new `mod_access_pb.data` config into the existing proto fields `req_headers`(55) / `res_headers`(158). Control plane is the new singleton table `access_log_conf` served by `GET/PUT /open-api/v1/access-log/config` (names canonicalized case-insensitively; `Authorization` / `Proxy-Authorization` rejected; `Cookie` allowed with a warn audit) and exported on the new InnerAPI topic `/inner-api/v1/configs/mod-access-pb`. Delivery is conf-agent → BFE via the new `mod_access_pb3` Reloader and `GET /reload/mod_access_pb3`. Dashboard v0.2.0 adds the `/access-log` page (view/edit dual mode).
  - **Zero-config compatible.** `DataConfPath` is optional and a missing data file is tolerated at startup (module runs with empty whitelists), so a deployment that never touches the new page keeps the v0.9.0.0 behaviour.
  - Header names are canonicalized at load time, multi-values joined with `,`, values truncated to 2048 bytes to match the downstream Doris column width.
  - The field pair already existed in the access-log proto and in both report schemas (`req_headers` / `res_headers`), so **no table change is needed** on the report side.
- **Per-Key concurrent session limit** (bfe#1513): `llm_config.max_concurrency_per_key` per cluster (api v0.2.0), exported as `AIConf.MaxConcurrencyPerKey` (bfe v1.10.0) — a cap on distinct client sessions (`ClientKeyId`) per upstream Key, enforced through the `[AIKeyAffinity]` Redis handle as a global ZSet slot set (Lua). Occupancy mirrors the session-affinity lifecycle; a full cap rotates like a 429 without penalties and synthesizes `NO_AVAILABLE_KEY`, so cluster fallback keeps working. `0` (default) = unlimited; Redis failures fail open. New counters `ReqAiKeyConcurrencyLimited` / `ReqAiKeyConcurrencyRedisErr`.

### Changed

- **AI route fallback chain widened** (bfe#1440): attempts are now `[selected target] + [remaining targets by weight desc] + [fallbacks]`, deduplicated by `(cluster_name, model)`. Multi-target rules degrade across their own clusters before reaching the configured fallbacks. Behaviour change only for rules with more than one target.
- **Primary error wins on total failure** (bfe#1511): when the whole attempt chain fails the client receives the primary (target-selected) attempt's error instead of the last attempt's, so a fallback's `model_not_found` no longer masks the primary path's real fault. Pure transport errors on the primary (no response at all) keep the last attempt's result; upstream error normalization consequently uses the primary cluster's config.
- **Control-plane schema**: v0.2.0 adds the `access_log_conf` table only — no column change, no DROP, no data migration. Fresh-install DDL is now 43 tables (`conf/db/api_db_ddl_mysql.sql` and the `mysql-init` ConfigMap both regenerated from the upstream master).
- **Released `conf-agent.toml` now carries 11 Reloaders.** Both hand-maintained copies (the `conf-agent-config` ConfigMap and the heredoc inside `Dockerfile.standalone`) gained `[Reloaders.mod_access_pb3]`; without it the access-log whitelist never reaches BFE even though the control plane and BFE both support it.
- Shipped `conf/bfe.conf` is **unchanged**: the upstream v1.9.0 → v1.10.0 template diff is empty (the `DataConfPath` line lives in `mod_access_pb3.conf`, which ships in the bfe image and is not overridden by this repo).
- Shipped `conf/ai_gateway_api.toml` is **unchanged**: the upstream v0.1.0 → v0.2.0 template diff is empty.
- Dashboard v0.2.0 is pulled by the api image build (`DASHBOARD_VERSION`), not listed in `VERSIONS.yaml`; `static/version.txt` in the image now reads `0.2.0`.

### Fixed (component-level highlights)

- **CWE-863 in `mod_ai_token_auth`** (bfe#1515): the subnet gate accepted a key when *either* `ClientAddr` or `RemoteAddr` was in the allowed subnet, so in a `mod_trust_clientip` deployment an out-of-subnet client could slip through an in-subnet reverse-proxy peer. The check now decides by `ClientAddr` alone when available and only falls back to the peer address when there is none.
- API v0.2.0 carries the v0.1.0 fix set: report TTFT/TPOT convergence to the streaming caliber, quota overage no longer clamped at zero, default pagination backfill, 405 `Allow` header, per-resource serialization of rule-set whole-replace, and a batch of validation hardening.

### Upgrade

- From v0.9.0.0: run `conf/db/api_db_ddl_mysql_upgrade_to_0.2.0.sql`. It only creates the `access_log_conf` table (`CREATE TABLE IF NOT EXISTS`, idempotent) — there is no report-side script this release.
- From v0.8.0.0 or earlier: run the v0.9.0.0 chain first (control plane then report), then the script above.
- Fresh installs need no manual step; both databases initialize from the full DDLs under `conf/db/`.
- **`mysql-init-job` has no guard for `access_log_conf`.** v0.2.0 starts without the table (the whitelist endpoints answer 500, BFE collects no headers); the upgrade is a separate manual step as usual.
- **conf-agent v0.1.0 is configuration-only.** If you maintain your own `conf-agent.toml` instead of using the shipped one, merge the `[Reloaders.mod_access_pb3]` block by hand — Reloaders are map-driven, so nothing else changes.
- Kubernetes: ConfigMap `subPath` mounts do not hot-reload — `kubectl rollout restart` the bfe / api deployments after applying (`log-reader` unchanged, no restart needed).


## [v0.9.0.0] — 2026-11-15

Component refresh: BFE v1.9.0, ai-gateway-api v0.1.0, log-reader v1.6.0, Dashboard v0.1.0, observability v0.1.0. EPP v0.3.0, conf-agent v0.0.8 and the AI Gateway Controller v1.1.0 are unchanged.

### Updated Components

| Component | Version |
|---|---|
| BFE | [v1.9.0](https://github.com/bfenetworks/bfe/releases/tag/v1.9.0) |
| AI Gateway API | [v0.1.0](https://github.com/rainway-ai-gateway/ai-gateway-api/releases/tag/v0.1.0) |
| Dashboard | [v0.1.0](https://github.com/rainway-ai-gateway/ai-gateway-web/releases/tag/v0.1.0) |
| AI Gateway EPP | [v0.3.0](https://github.com/rainway-ai-gateway/ai-gateway-epp/releases/tag/v0.3.0) (unchanged) |
| AI Gateway Controller | [v1.1.0](https://github.com/rainway-ai-gateway/ai-gateway-controller/releases/tag/v1.1.0) (unchanged) |
| Log Reader | [v1.6.0](https://github.com/rainway-ai-gateway/log-reader/releases/tag/v1.6.0) |
| conf-agent | [v0.0.8](https://github.com/rainway-ai-gateway/conf-agent/releases/tag/v0.0.8) (unchanged) |
| Observability | [v0.1.0](https://github.com/rainway-ai-gateway/ai-gateway-observability/releases/tag/v0.1.0) |

### Added

- **Missing-price signals** (bfe#1479): `llm_config.price_miss_action` per cluster (`fallback_chat` default / `bill_zero` / `reject`), four-layer observability (`PRICE_MISS` log, counters, access-log fields `ai_price_miss`/`ai_price_warn`, reconciliation queries), and report detail columns `ai_price_miss` / `ai_price_warn` (MySQL report DDL and Doris detail table both grow; log-reader v1.6.0 registers and serializes the two fields — the shipped `kafka_config.data` now lists all 94 registered fields).
- **Configurable key-affinity penalty TTL** (bfe#1448): `llm_config.key_affinity.penalty_ttl_429` / `penalty_ttl_auth` per cluster, paired with the configurable AI upstream key penalty in BFE v1.9.0.
- **Reasoning-content normalization**: cluster `llm_config.ensure_reasoning_content` (`openai` / `anthropic`) fills an empty `reasoning_content` so thinking-mode upstreams no longer 400 on mirrored turns (bfe `AIConf.EnsureReasoningContent`).
- **Condition engine modes** (bfe v1.9.0): `Server.ConditionEngineMode` (`LegacyFirst` default / `ExprCompatible` / `ExprOnly`); shipped config keeps the default.
- **AI upstream Accept-Encoding governance** (bfe#1468): `Server.AIUpstreamAcceptEncoding = auto` (default) offers upstreams only codings the gateway can decode; compressed SSE usage is now parsed instead of estimated (fixes ~46x overcharge at high cache-hit rates).
- **Unpaginated full lists**: `/entities` and `/entity-types` return complete lists when pagination parameters are absent.

### Changed

- **Control-plane schema**: `providers.k8s_instance_pool` is removed from the fresh-install DDL (api v0.1.0). The k8s pool mirror lives in the `k8s_pools` resource only; a provider keeps `instance_source` + `k8s_pool_name`. First upgrade script with a `DROP COLUMN` — see `conf/db/api_db_ddl_mysql_upgrade_to_0.1.0.sql`.
- **Report detail table**: 99 → 101 columns (`ai_price_miss`, `ai_price_warn`, both nullable, NULL = no price miss on that row).
- **TTFT/TPOT caliber** (api#315): report overview/timeseries and the Doris minute aggregate now count streaming rows (`ai_stream=1`) only, matching the observability backends.
- Shipped `conf/bfe.conf` synced to the BFE v1.9.0 template (new keys above plus the CipherSuites whitelist note and the DEPRECATED marker on `[SessionCache]` — the redis TLS session cache was removed).
- Doris assets regenerated from observability v0.1.0 (price-miss columns in detail table + routine load, streaming-caliber aggregate job).

### Fixed (component-level highlights)

- 52% of production `CLIENT_WRITE` rows were normal client hangs after the terminal event; they now carry `ai_client_closed_after_complete` instead of an error (bfe#1473).
- Affinity binding miss no longer reported as a Redis failure (bfe#1472) — first-request-of-session affinity now binds correctly.
- Provider `PATCH` validates the merged object; same-second config exports no longer 500 on the version unique key; deleting referenced Entities/Entity-Types returns 409; a batch of validation hardening (name charset, length limits, level consistency).

### Upgrade

- From v0.8.0.0: run `conf/db/api_db_ddl_mysql_upgrade_to_0.1.0.sql` then `conf/db/report_db_ddl_mysql_upgrade_to_0.1.0.sql`. The control-plane script drops `providers.k8s_instance_pool` (read-only mirror, no business data).
- From v0.8.0-preview.1 or earlier: run the v0.8.0 upgrade chain first, then the two scripts above.
- Fresh installs need no manual step; both databases initialize from the full DDLs under `conf/db/`.
- Kubernetes: ConfigMap `subPath` mounts do not hot-reload — `kubectl rollout restart` the bfe / api / log-reader deployments after applying.


## [v0.8.0.0] — 2026-10-25 (re-released 2026-10-26, see Configuration Alignment)

General availability of the v0.8.0 feature set first published as `v0.8.0-preview.1`.

### Updated Components

| Component | Version |
|---|---|
| BFE | [v1.8.9](https://github.com/bfenetworks/bfe/releases/tag/v1.8.9) |
| AI Gateway API | [v0.0.11](https://github.com/rainway-ai-gateway/ai-gateway-api/releases/tag/v0.0.11) |
| Dashboard | [v0.11.0](https://github.com/rainway-ai-gateway/ai-gateway-web/releases/tag/v0.11.0) |
| AI Gateway EPP | [v0.3.0](https://github.com/rainway-ai-gateway/ai-gateway-epp/releases/tag/v0.3.0) |
| AI Gateway Controller | [v1.1.0](https://github.com/rainway-ai-gateway/ai-gateway-controller/releases/tag/v1.1.0) |
| Log Reader | [v1.5.0](https://github.com/rainway-ai-gateway/log-reader/releases/tag/v1.5.0) |
| conf-agent | [v0.0.8](https://github.com/rainway-ai-gateway/conf-agent/releases/tag/v0.0.8) |
| Observability | [v0.0.2](https://github.com/rainway-ai-gateway/ai-gateway-observability/releases/tag/v0.0.2) |

### Added

- **New component: AI Gateway Controller (K8s only)** — watches Services labelled `ai-gateway-api-name` and writes pool instances through the InnerAPI `PUT /inner-api/v1/k8s_pools/{name}/instances`. Replaces the retired `bfe-service-controller`.
- **Five data-plane modules enabled in the shipped config**: `mod_ai_cache`, `mod_traffic_mirror`, `mod_ai_intent`, `mod_ai_context`, `mod_ai_batch`, plus the matching conf-agent reloaders.
- **Built-in report module** with MySQL backend (`bfe_report`), read through `/open-api/v1/report/*` and the Dashboard Data Report page. Doris remains the alternative backend.
- Dashboard 0.11.0: AI cache / mirror / intent / context rule modules, batch tasks page, key re-encryption page, read-only admin role.
- `providers.api_keys` / `api_keys.api_key` gained column-level encryption support: when `[Security].MasterKeyFile` is configured the value is stored as an `enc$v1$` AES-256-GCM envelope. Encryption is **off by default** — without that config key the column keeps holding plain JSON, so existing deployments are unaffected.

### Changed

- **EPP assignment unit is the instance group**, and every group holds exactly one instance; `-epp-group` replaces `-instance-id`. api and epp must be the same release.
- **BFE log id is decimal**: `X-Bfe-Log-Id` / `log_id` changed from a 32-char hex form to a decimal string; the report table's dedup key gained `logid` so concurrent requests inside one second no longer merge.
- **log-reader v1.5.0**: out-of-range values are clamped per column (`VALUE_NORMALIZED`) and row-located data errors drop only the offending row (`ROW_DROPPED_DATA`) instead of failing the whole batch; MySQL connectivity loss is no longer fail-fast.
- **Doris detail table** gained 13 columns and `logid` in its `UNIQUE KEY`; the minute aggregate grew to 40 key dimensions. Upgrades go through `doris/sqls/upgrade/`.
- conf-agent ships the `tls_conf` reloader commented out (TLS material is not deployed yet).

### Configuration Alignment (re-released 2026-10-26)

- `conf/ai_gateway_api.toml` and the `ai-gateway-conf` ConfigMap now carry the
  optional blocks from the ai-gateway-api v0.0.11 template: `[Server].MonitorAddr`,
  the Doris / ClickHouse / StarRocks report backend examples, `[BatchJob]`,
  `[AccessControl]` and `[Security]` (`PasswordHashCost`, plus the keyring keys our
  release notes already reference). Comment-only change: every key shown is already
  the effective default (job off, whitelist off, cost 10), the active configuration
  is byte-identical, and no image rebuild is needed — both deploy paths mount this
  file from the repository.
- `conf/bfe.conf` and the `bfe-config` ConfigMap now point BFE's Redis clients at
  the name service entry that actually exists (`BFE.poc-redis-wx` in
  `name_conf.data`) instead of upstream's `example.redis.cluster` placeholder.
  `[SessionCache].Servers` is resolved through `NameConf`, so the placeholder
  silently yielded an empty address list; session cache itself stays disabled.
- `[AIKeyAffinity]` is now enabled (`Disabled = false`,
  `ServiceConf = "BFE.poc-redis-wx"`), so a cluster with `SessionAffinity=true`
  actually gets key affinity instead of failing open. Redis is part of the stack
  on both deploy paths; if it is unreachable BFE still starts and affinity
  degrades to fail-open. Enabling is required per deployment, not optional: with
  the previous default the whole key penalty / session binding feature was inert.
- `conf/log-reader/mod_kafka/kafka_config.data` and the `log-reader-config`
  ConfigMap now list the 30 fields that `log-reader` v1.5.0 already registers but
  the v1.5.0 sample config did not. With `FieldMode = customized` the omitted
  names were never serialized, so the matching columns stayed NULL on the Kafka
  path even though `mod_log_mysql` filled them on the MySQL path:
  - the 12 new access-log fields — `ai_cache_read_tokens`,
    `ai_cache_write_tokens`, `ai_cache_status`, `mirror_hit`, `mirror_cluster`
    and the `ai_intent_*` group (including `ai_intent_questions_version`);
  - the 18 base access-log fields the Doris pipeline maps directly in
    `conf/doris/03_create_routine_load.sql` — `log_tag`, `client_network`,
    `req_num`, `session_id`, `bfe_ip`, `sock_src_ip`, `vip`, `vip6`, `referrer`,
    `user_agent`, `delegation`, `uid`, `cookie`, `req_headers`, `res_location`,
    `res_transfer_encoding`, `res_headers`, `session_offset_time`. These were the
    larger gap: the Doris dashboard reads some of them and the two report
    backends disagreed column by column.
  The list now covers all 92 registered fields, i.e. it is equivalent to
  `FieldMode = default` while staying explicit. Config-only: no image rebuild,
  the v1.5.0 binary already registers every one of them.

### Breaking Changes

- **Control-plane schema**: `providers.api_keys` becomes `MEDIUMTEXT` (fresh installs). The widening is **forward-looking, not mandatory**: column encryption is off by default, so a preview-era `JSON` column continues to accept plain-JSON provider secrets. Widen it (`ALTER TABLE providers MODIFY COLUMN api_keys MEDIUMTEXT NULL ..., ALGORITHM=COPY, LOCK=SHARED`) before you enable `[Security].MasterKeyFile`, otherwise the `enc$v1$` envelope is rejected by the JSON column with MySQL Error 3140. The Compose entrypoint and the Kubernetes init Job do **not** block startup on the old column type — the only hard guards remain `providers.instance_source` and `bfe_ai_request_log.ai_intent_questions_version`.
- `epp_assignments.primary_instance_id` dropped; `epp_data` export shape is `assignment[cluster] = {group}`.
- Controller flags `--enable-rs-pool`, `--enable-inference-pool`, `--bfe-product-name` removed; `--ai-gateway-api-name` is required.
- `/alb-pool` OpenAPI and the `AIInstancePool` Dashboard page removed; the OpenAPI `product_pool` write channel is replaced by the InnerAPI `k8s_pools` channel.
- `ai_cost_value` is written as `0` (not `NULL`) for zero-cost 2xx rows; `ai_usage_source` gains `aborted`.

### Upgrade

- From v0.7.x: run `conf/db/api_db_ddl_mysql_upgrade_to_0.0.11.sql` and `conf/db/report_db_ddl_mysql_upgrade_to_0.0.11.sql`.
- From v0.8.0-preview.1: run **section 5** of `conf/db/api_db_ddl_mysql_upgrade_to_0.0.11.sql` (4 indexes on `operation_logs`, performance only). **Section 1.6** (the `providers.api_keys` widening) is optional — only needed before enabling `[Security].MasterKeyFile`. The script is not idempotent — do not re-run it whole.
- Fresh installs need no manual step; both databases initialize from the full DDLs under `conf/db/`.

## [v0.7.0] — 2026-09-27

### Updated Components

| Component | Version |
|---|---|
| BFE | [v1.8.8](https://github.com/bfenetworks/bfe/releases/tag/v1.8.8) |
| AI Gateway API | [v0.0.10](https://github.com/rainway-ai-gateway/ai-gateway-api/releases/tag/v0.0.10) |
| Dashboard | [v0.0.10](https://github.com/rainway-ai-gateway/ai-gateway-web/releases/tag/v0.0.10) |
| AI Gateway EPP | [v0.0.2](https://github.com/rainway-ai-gateway/ai-gateway-epp/releases/tag/v0.0.2) |
| Log Reader | [v1.4.0](https://github.com/rainway-ai-gateway/log-reader/releases/tag/v1.4.0) |
| conf-agent | [v0.0.7](https://github.com/rainway-ai-gateway/conf-agent/releases/tag/v0.0.7) (unchanged) |

### Added

- **Built-in Data Report module (MySQL backend)**: AI traffic reporting without the observability stack. New `bfe_report` database with `bfe_ai_request_log` (89-column detail table, day-partitioned) and `bfe_ai_metrics_1m` (37 dims + 24 metrics). Read via `/open-api/v1/report/*` and the new Dashboard Data Report page.
- **Dual log output**: log-reader runs `mod_kafka` and `mod_log_mysql` simultaneously, so reports work out of the box while the optional observability profile keeps receiving data.
- **Separate report-database initialization**: the standalone entrypoint (Compose) and `mysql-init-job` (K8s) now initialize `open_bfe` and `bfe_report` independently and idempotently. The report partition boundary is rendered at start as *today + 3 days*.
- Entity `description` field; provider `protocol_paths` (per-protocol upstream base path) — both in DDL, API and Dashboard.
- EPP v0.0.2 local config-file mode (not enabled in this assembly) and `x-request-id` tracing.

### Changed

- Bump BFE to v1.8.8, AI Gateway API to v0.0.10, Dashboard to v0.0.10, EPP to v0.0.2, Log Reader to v1.4.0.
- Log Reader moved to the `rainway-ai-gateway` organization — build BFE with `LOG_READER_REPO=rainway-ai-gateway LOG_READER_VERSION=1.4.0`.
- Provider `models` is now required; EPP pool group size unified to 1–2 instances.
- Doris remains an alternative report backend via `[Report].Backend = "doris"`.

### Breaking Changes

- **New database `bfe_report` required**. log-reader's `mod_log_mysql` is fail-fast — if the report DB is unreachable, log-reader exits and the container's liveness check terminates the whole container. Existing deployments keeping their MySQL volume **must run the report DDL before upgrading**.
- **Control-plane schema**: `entities.description` and `providers.protocol_paths` added. v0.6.0 upgrades require `ALTER TABLE`.
- **Removed `/alb-pool` OpenAPI** and the Dashboard `AIInstancePool` page.
- **Removed config items** `RunTime.DefaultAIInstancePoolName` and `EPPValidationMode`.

### Fixed

- **Field regression carried from v0.6.0**: `ai_image_input_tokens` / `ai_video_count` were never added to `kafka_config.data` (`FieldMode = customized` makes the list authoritative), so they were never collected. Now present on both write paths.
- K8s BFE pod was missing the `mod_log_mysql.conf` mount — the MySQL module could not be enabled on Kubernetes.
- Log-level drift: K8s ConfigMap had `LogLevel = "DEBUG"` vs Compose `INFO`; unified to `INFO`.
- BusyBox-incompatible date arithmetic for the report partition boundary (now `date -d "@<epoch>"`).
- BFE: `proxy_delay_time` uint32 wraparound that corrupted downstream MySQL batch inserts; Responses API `cached_tokens` double billing; model whitelist / rate-limit evaluation against post-routing target model; several protocol-adapter and billing fixes.

---

## [v0.6.0] — 2026-09-14

### Updated Components

| Component | Version |
|---|---|
| BFE | [v1.8.7](https://github.com/bfenetworks/bfe/releases/tag/v1.8.7) |
| AI Gateway API | [v0.0.9](https://github.com/rainway-ai-gateway/ai-gateway-api/releases/tag/v0.0.9) |
| Dashboard | [v0.0.9](https://github.com/rainway-ai-gateway/ai-gateway-web/releases/tag/v0.0.9) |
| AI Gateway EPP | [v0.0.1](https://github.com/rainway-ai-gateway/ai-gateway-epp/releases/tag/v0.0.1) |
| Log Reader | [v1.3.0](https://github.com/bfenetworks/log-reader/releases/tag/v1.3.0) |
| conf-agent | [v0.0.7](https://github.com/rainway-ai-gateway/conf-agent/releases/tag/v0.0.7) |

### Added

- **Endpoint Picker (EPP)**: new standalone multi-cluster scheduling component built on the llm-d-router engine, shipped as its own `ai-gateway-epp` image and assembled into the standalone container as a 5th process. No Kubernetes dependency — instance lists and scheduling config come from the control-plane InnerAPI.
- BFE EPP ext-proc integration: primary/backup address with gRPC health check, auto-failover with hysteresis, circuit breaker, `/monitor/epp_metrics`.
- BFE Gemini protocol support; video generation and `responses` mode billing; length-tier pricing and 1h-TTL cache write cost.
- API EPP scheduling: pool CRUD, instance heartbeat, `epp_data` export pipeline; operation log module; Gemini provider; tiered model pricing; distributed lock for the quota reset scheduler.
- Dashboard EPP scheduling UI, operation logs, balance-mode selection (WRR / EPP) in the cluster wizard, 10 new model pricing keys.
- K8s EPP StatefulSet (2 replicas) + headless Service with TLS via ConfigMap; container timezone set to `Asia/Shanghai`.

### Changed

- Bump BFE to v1.8.7, AI Gateway API to v0.0.9, Dashboard to v0.0.9, Log Reader to v1.3.0, conf-agent to v0.0.7.
- New ports exposed: 9002 (EPP ext-proc gRPC/TLS), 9003 (EPP health), 9090 (EPP metrics).
- EPP TLS certificates added at `conf/epp/` and mounted into the container.

### Breaking Changes

- **Database schema**: new `epp_instances` and `epp_assignments` tables; `clusters` gains `epp_config`. v0.5.0 upgrades require manual table creation.

### Fixed

- BFE v1.8.7: billing edge cases (Anthropic cache-hit tokens, client-abort estimation, cross-protocol non-streaming usage), API key masking in access logs, TLS reload, protocol adapter correctness.
- API v0.0.9: DAO transaction binding, PATCH partial-update semantics, entity concurrency (ID allocation from a sequence table), model-price merge, resource dependency HTTP status codes (now 409).
- conf-agent v0.0.7: hot-reload directory flattening for `tls_conf` subdirectories, version-directory collision on same-second timestamps, stall self-healing via the `.conf-agent-version` marker.

---

## [v0.5.0] — 2026-08-30

### Updated Components

| Component | Version |
|---|---|
| BFE | [v1.8.6](https://github.com/bfenetworks/bfe/releases/tag/v1.8.6) |
| AI Gateway API | [v0.0.8](https://github.com/rainway-ai-gateway/ai-gateway-api/releases/tag/v0.0.8) |
| Dashboard | [v0.0.8](https://github.com/rainway-ai-gateway/ai-gateway-web/releases/tag/v0.0.8) |
| Log Reader | [v1.2.0](https://github.com/bfenetworks/log-reader/releases/tag/v1.2.0) |
| Observability | [v0.0.1](https://github.com/rainway-ai-gateway/ai-gateway-observability/releases/tag/v0.0.1) |
| conf-agent | [v0.0.6](https://github.com/rainway-ai-gateway/conf-agent/releases/tag/v0.0.6) |

### Added

- **Observability stack restored**: full pipeline re-integrated against `bfe-access-pb` v0.2.0 schema (unavailable in v0.4.0).
- Enriched Doris schema: ~30 new detail-table columns, 13 new aggregate-table dimensions/metrics (provider, protocol, mode, cost, cache, audio/image tokens, retry count, `level1`–`level5` tag slots).
- `scripts/sync-grafana.sh` and `scripts/sync-doris.sh`: pull configs from `ai-gateway-observability` by tag, render templates for both Docker Compose and K8s targets. `make sync-grafana`, `make sync-doris`, `make sync` targets. `OBS_VERSION` added to `VERSIONS.yaml`.
- K8s manifests split into auto-generated ConfigMap files (`doris-configmap.yaml`, `grafana-configmap.yaml`) and manually-maintained workload files.
- Doris FE healthcheck in Docker Compose with `service_healthy` ordering — fixes cold-start deadlock.
- Grafana datasource now declares explicit `uid: doris` for stable panel binding.

### Changed

- Bump BFE to v1.8.6, AI Gateway API to v0.0.8, Dashboard to v0.0.8.
- K8s `kustomization.yaml` image tags bumped to match (previously stale at v1.8.4 / v0.0.6 since v0.3.0).
- K8s deploy commands now two-step (ConfigMap + workload).

### Breaking Changes

- **Doris schema incompatible with v0.4.0**: field renames (`ai_apikey_id`, `ai_target_model`, `input_tokens`, `level1`–`level5`) plus many new columns. Upgrades require dropping and re-creating `bfe_observability`.
- **Grafana datasource** now requires `uid: doris`; old name-only references show "No data" until updated.

### Fixed

- Doris FE/BE cold-start deadlock in Docker Compose (FE `waitForReady` vs BE wait-for-9030) — fixed by FE healthcheck + `service_healthy` gating.

---

## [v0.4.0] — 2026-08-21

### Updated Components

| Component | Version |
|---|---|
| BFE | [v1.8.5](https://github.com/bfenetworks/bfe/releases/tag/v1.8.5) |
| AI Gateway API | [v0.0.7](https://github.com/rainway-ai-gateway/ai-gateway-api/releases/tag/v0.0.7) |
| Dashboard | [v0.0.7](https://github.com/rainway-ai-gateway/ai-gateway-web/releases/tag/v0.0.7) |
| Log Reader | [v1.1.0](https://github.com/bfenetworks/log-reader/releases/tag/v1.1.0) |
| conf-agent | v0.0.5 (unchanged) |

### ⚠️ Observability not available

Log Reader v1.1.0 upgraded to `bfe-access-pb` v0.2.0 with field renames; Kafka / Doris / Grafana were not re-integrated. Compose `--profile observability` and K8s `doris.yaml` / `grafana.yaml` do not work in this release. Core gateway functionality unaffected; observability restored in v0.5.0.

### Added

- **Model pricing**: new Model Pricing module (Dashboard + API) backed by `model_prices` table; `quota_plan.unit` supports `RMB`.
- **Multi-API-Key routing**: clusters support `keys` (name/key/weight) + `key_policy`, with weighted routing across a cluster's keys.
- **Provider/model prefix routing**: `match_prefix` / `strip_prefix` for aggregated providers (e.g. OpenRouter).
- **Route-rule fallbacks** + `req_body_json_prefix_in` condition primitive.
- **Rebrand**: org / image registry → `rainway-ai-gateway`; route-rule fields renamed to `snake_case`.

### Changed

- Bump BFE to v1.8.5, AI Gateway API to v0.0.7, Dashboard to v0.0.7, Log Reader to v1.1.0.

### Breaking Changes

- **Database schema**: new `model_prices` table; `quota_plans.quota` and `quota_balances.used/remaining` changed from `BIGINT → DECIMAL(18,8)`. New deployments auto-init via `api_db_ddl.sql`; **v0.3.0 upgrades require manual migration**.
- **Log Reader field renames** (`bfe-access-pb` v0.2.0): `ai_apikey → ai_apikey_id`, `ai_mapped_model → ai_target_model`, `ai_prompt_tokens → ai_input_tokens`.

### Fixed

- BFE: RMB cost calculation for streaming responses, token-auth default rule path.
- API: route-rule reference deletion checks, quota/Redis sync, model-pricing validation.
- Dashboard: port sync, secret masking, pricing validation.

---

## [v0.3.0] — 2026-08-07

### Updated Components

| Component | Version |
|---|---|
| BFE | [v1.8.4](https://github.com/bfenetworks/bfe/releases/tag/v1.8.4) |
| AI Gateway API | [v0.0.6](https://github.com/rainway-ai-gateway/ai-gateway-api/releases/tag/v0.0.6) |
| Dashboard | [v0.0.6](https://github.com/rainway-ai-gateway/ai-gateway-web/releases/tag/v0.0.6) |
| conf-agent | v0.0.5 ([rainway-ai-gatewa](https://github.com/rainway-ai-gateway/conf-agent)) |

### Added

- Per-key / per-entity / global routing rules: new `route_rules` table supports three routing tiers (`api_key`, `entity`, `global`), with `route_rules_id` FK added to `api_keys` and `entities` tables.
- `mod_ai_route` BFE module enabled in `conf/bfe.conf` and K8s ConfigMap, with conf-agent hot-reload (`ai_route.data`) wired in `Dockerfile.standalone`.

### Changed

- Bump AI Gateway API to v0.0.6, Dashboard to v0.0.6, conf-agent to v0.0.5.
- BFE tagged as official release v1.8.4 (previously tracked as develop build).
- `EnableAiGateway` default reset to `false` in `conf/bfe.conf` and K8s `bfe-configmap.yaml` — must explicitly enable for AI traffic gateway mode.
- **Database schema changes**: `api_keys`/`api_key_tokens` api_key narrowed (1024→128), unique index added; `certificates` columns removed; `route_rules_id` added to `api_keys`/`entities`; new `route_rules` table. New deployments auto-init via DDL; existing v0.2.0 upgrades need manual migration.
- Grafana dashboard legend placement moved from right to bottom for all panels.

---

## [v0.2.0] — 2026-07-24

### Updated Components

| Component | Version |
|---|---|
| BFE | v1.8.4 (develop build) |
| AI Gateway API | [v0.0.5](https://github.com/rainway-ai-gateway/ai-gateway-api/releases/tag/v0.0.5) |
| Dashboard | [v0.0.5](https://github.com/rainway-ai-gateway/ai-gateway-web/releases/tag/v0.0.5) |
| conf-agent | v0.0.4 ([rainway-ai-gatewa](https://github.com/rainway-ai-gateway/conf-agent)) |
| log-reader | [v1.0.0](https://github.com/bfenetworks/log-reader) |

### Changed

- Bump AI Gateway API to v0.0.5 — API endpoint simplification, InstancePool auto-creation, breaking URL path changes (see [upgrade notes](https://github.com/rainway-ai-gateway/ai-gateway-api/releases/tag/v0.0.5)).
- Bump Dashboard to v0.0.5 — reduced module scope, cluster/consumer management enhancements, navigation reorganization.

### Added

- Full-stack observability: log-reader → Kafka → Doris → Grafana (Compose + K8s).
  - **Log Reader** integrated into BFE/ai-gateway image, reads `pb_access3.log`, sends JSON to Kafka.
  - **Kafka** (KRaft single-node) with pre-created topics `bfe_ai_log` / `bfe_ai_log_dlq`.
  - **Doris** FE + BE + init Job: detail table + 33-dimension aggregate table + Routine Load + INSERT JOB.
  - **Grafana** pre-provisioned "BFE AI Gateway Dashboard".
  - Compose: `docker compose --profile observability up -d`, fully automated.
  - K8s: `kubectl apply -f deploy/doris.yaml -f deploy/grafana.yaml`.
- MySQL persistent storage guide for K8s (`deploy/mysql-pvc.yaml`).

### Fixed

- Fix `Exec format error` on amd64 servers when image is built on Apple Silicon.
- Fix missing `[Loggers.exception]` in config template causing API server crash.
- Fix BFE startup failure due to missing `QuotaPlans` in default `token_rule.data`.
- Fix entrypoint to dump process logs to `docker logs` on startup failure.
- Fix `docker compose` prerequisite instructions for Linux users.
- Fix Kafka single-node consumer group timeout via `offsets.topic.replication.factor=1`.
- Fix aggregate table schema mismatch with Grafana dashboard (33 dimension columns).

---

## [v0.1.1] — 2026-07-15

### Updated Components

| Component | Version |
|---|---|
| BFE | v1.8.4 (develop build) |
| AI Gateway API | v0.0.4 (develop build) |
| Dashboard | [v0.0.4](https://github.com/rainway-ai-gateway/ai-gateway-web/releases/tag/v0.0.4) |
| conf-agent | v0.0.4 ([rainway-ai-gatewa](https://github.com/rainway-ai-gateway/conf-agent)) |

### Changed

- Bump BFE to v1.8.4 (fix token calculation, allow_models check, session_sticky redis unmarshal).
- Bump AI Gateway API to v0.0.4 (mod_body_process config export, PATCH/PUT Entity, allow_models intersection optimization).
- Bump Dashboard to v0.0.4 (certificate management, grouped model selectors, i18n improvements).

---

## [v0.1.0] — 2026-07-10

First official release of AI Gateway — a product-level entry point that unifies version management across all sub-components. Replaces `ai-gateway-demo`, adding all-in-one container deployment alongside existing K8s manifests.

### Component Versions

| Component | Version |
|---|---|
| BFE | [v1.8.3](https://github.com/bfenetworks/bfe/releases/tag/v1.8.3) |
| AI Gateway API | [v0.0.3](https://github.com/rainway-ai-gateway/ai-gateway-api/releases/tag/v0.0.3) |
| Dashboard | v0.0.3 ([ai-gateway-web](https://github.com/rainway-ai-gateway/ai-gateway-web)) |
| conf-agent | v0.0.3 ([rainway-ai-gatewa](https://github.com/rainway-ai-gateway/conf-agent)) |
| Service Controller | v0.0.1 |

### Added

- All-in-One container deployment via `Dockerfile.standalone` + `docker-compose.yml`.
- One-command startup: `docker compose up -d` launches MySQL + Redis + AI Gateway.
- Automatic database initialization on first boot (`api_db_ddl.sql` with full seed data).
- Docker network DNS using the same naming convention as K8s Service DNS.
- Test simulator via `docker compose --profile test up -d`.
- Multi-arch images: `linux/amd64` and `linux/arm64`.
- `VERSIONS.yaml` as single source of truth for component versions.
- Kubernetes deployment manifests migrated from `ai-gateway-demo`.
- Bilingual README (EN/CN), BUILD_GUIDE, K8s documentation, CONTRIBUTING.
