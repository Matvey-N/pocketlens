# Changelog

All notable changes of the PocketLens API and application. Format: [Keep a Changelog](https://keepachangelog.com),
versions follow [Semantic Versioning](https://semver.org) (see `docs/concepts/versioning.md`).

## [1.3.0] — 2026-12-30

### Added
- Login is blocked for 15 minutes after five failed attempts in a row (429 with `Retry-After`).
- Performance measurements `perf/` as a manually started CI job (NFR-P1, NFR-P3, NFR-P4).

### Fixed
- Account and card numbers, e-mail addresses and phone numbers are masked in assistant questions and history before
  they are sent to the model.
- Privacy notice (version 2026-12) states exactly what is removed; names of people are not recognised.
- A connection broken by the AI provider returns `AI_UNAVAILABLE` (503) after one retry instead of an internal error.
- Spring Boot 4.1.3 and Tomcat 11.0.29 (CVE-2026-59414, CVE-2026-118028).
- Import history shows a loading placeholder and an error with Retry instead of "No imports yet".

## [1.2.1] — 2026-12-17

### Fixed
- Assistant: Retry button for failed questions; `AI_MAX_TOKENS` is used by the assistant (was fixed at 1024).
- Tests: Russian question and Russian injection in `AssistantIT`.
- Assistant documentation: real figures in example dialogs, section numbers, what is tested with a mocked model.

## [1.2.0] — 2026-12-03

### Added
- Database: migration V3 with CHECK constraints, category ownership trigger, `fn_spent_in_month`, views
  `v_monthly_category_spending`, `v_budget_status`, masked `v_users_masked`, roles `app_read` / `app_write` /
  `app_admin`. Docker Compose runs the application as a non-superuser login.
- Database documentation `docs/database/` (data dictionary, ER diagram, DDL, seed data) and `DatabaseIT`.

## [1.1.0] — 2026-12-02

### Added
- Swedbank statement import (`swedbank` for the Lithuanian comma export, `swedbank-semicolon` for EE/LV or files
  re-saved in Excel). Balance and turnover rows are skipped; D/K sets the sign. Example: `docs/examples/sample-swedbank.csv`.

### Fixed
- Choosing a CSV file on phones: files reported as `text/comma-separated-values` or `.txt` are accepted.

## [1.0.0] — 2026-11-22

### Added
- Authentication: registration with privacy-notice consent, login, JWT access tokens, rotating HttpOnly refresh
  tokens with reuse detection, logout.
- CSV import with built-in formats (generic, Revolut, Wise, EU debit/credit), saved column mappings, file preview,
  de-duplication and import history.
- Categorisation: merchant normalisation, global and learned user rules, AI classification with confidence threshold
  0.8 and "needs review", PII removal before AI calls, background retry when AI is unavailable.
- Transactions: filtering, text search, sorting, pagination, category correction with "always use for this merchant".
- Custom categories; monthly budgets with linear projection and early warnings.
- Dashboard per currency with category breakdown, six-month trend and budgets (Redis cache).
- Subscription detection with price-increase flag.
- AI assistant with tool calling, interpretation, source transactions, conversation history, prompt guard and rate limit.
- Data export and account deletion; administration of default categories, global rules and usage statistics.
- OpenAPI 3 contract, guides, concept pages, architecture documentation, contract test.
- CI/CD: tests with coverage gate, OpenAPI lint, Docker images to GHCR, image scan, deployment hook.
