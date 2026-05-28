# knowledge-index — Task Plan

> Per global CLAUDE.md: write the plan here BEFORE implementing. Check items off as you go. Add a Review section when done.

> **Note:** This is the inner `knowledge-index/` git repo (Elixir/Phoenix service deployed to Fly.io). The parent `Downloads/knowledge-index (2)/` workspace has its own `tasks/` for cross-cutting Product Console work.

## Active Plan

- [x] Fix Sources dashboard default workspace and visible API errors.
- [x] Harden source card and modal rendering against unsafe source content.
- [x] Scope source detail lookups by workspace when the UI requests details.
- [x] Verify with compile checks and browser QA.
- [x] Install local Elixir/Mix test runner on Windows.
- [x] Add test config so `mix test` can boot the app.
- [x] Install local Postgres with pgvector for KI test migrations.
- [x] Run `mix test` and record the current test status.
- [x] Fix local KI test caveats: add real tests, remove compiler warnings, and rerun `mix test`.

---

## Review Log
_Add a Review section here after each completed plan with: what was built, what worked, what didn't, and links to commits/PRs._

### 2026-05-02 — KI Sources UI audit improvements

- Shipped `0bbb076`, `1ec6ec7`, and `9448458` to `master`.
- Fixed the invalid default workspace value, visible API error states, source card activation, unsafe Markdown links, and workspace-scoped source detail lookups.
- Verified Fly remote build, deploy, live `/api/health`, live dashboard, 207 source cards, source modal open, and no browser console or network errors.
- Local `mix` was unavailable on this Windows shell, so Fly remote build was used as the Elixir compile gate.

### 2026-05-28 — Local Mix and KI test setup

- Installed Erlang/OTP 29 and Elixir/Mix 1.19.5 for this Windows machine.
- Added `config/test.exs` so the KI app can load its test environment.
- Installed a local portable Postgres 17 runtime under `C:\Users\Talal\.codex\tools\postgresql-17.10-1\pgsql` with pgvector available.
- Verified Postgres on `localhost:5432` and ran `mix test` with `TEST_DATABASE_URL=postgres://postgres:postgres@localhost/knowledge_index_test`.
- Current result: Mix boots the KI app, migrations are up, and the repo reports `There are no tests to run`.
- Follow-up: add ExUnit coverage for ingest, query, source detail scoping, and dashboard API behavior now that the test runner works locally.

### 2026-05-28 — KI test caveat cleanup

- Added ExUnit harness and focused coverage for schema validation, wiki index rebuilds, workspace scoping, and query search.
- Fixed compiler warnings by removing a dead import and making `KnowledgeIndex.Wiki` return structured DB errors instead of only raising.
- Made Oban honor test configuration so test runs do not create background database ownership errors.
- Allowed Product Console artifact sources in KI ingest validation and MCP metadata.
- Verified with `MIX_ENV=test mix compile --warnings-as-errors --force` and `mix test`: 8 tests, 0 failures.
