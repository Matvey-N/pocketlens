# PocketLens database

Transactional database (OLTP) of PocketLens: users import bank statements, transactions are categorised,
budgets and the AI assistant read them. **PostgreSQL 16**, accessed through Spring Data JPA / Hibernate
(`ddl-auto: validate`, so the application never changes the schema itself).

| Material | Where |
|---|---|
| Migrations (source of truth, versioned in Git) | [`backend/src/main/resources/db/migration`](../../backend/src/main/resources/db/migration) |
| Full DDL script, one file | [`schema.sql`](schema.sql) (generated from the migrated database) |
| Reference (fixed) data | migration `V2__default_categories_and_rules.sql` |
| Demo and edge-case data | [`seed-demo-data.sql`](seed-demo-data.sql) |
| Automated checks of the rules below | [`DatabaseIT`](../../backend/src/test/java/com/pocketlens/it/DatabaseIT.java), other `*IT` tests (real PostgreSQL in Testcontainers) |

Contents: [1. How to run](#1-how-to-run) · [2. Logical schema](#2-logical-schema) ·
[3. Data dictionary](#3-data-dictionary) · [4. Integrity and transactions](#4-integrity-and-transactions) ·
[5. Business logic in the database](#5-business-logic-in-the-database) · [6. Views and masking](#6-views-and-personal-data-masking) ·
[7. Roles and access](#7-roles-and-access-rights) · [8. Indexes](#8-indexes) · [9. Versioning](#9-schema-versioning) ·
[10. Design decisions](#10-design-decisions)

## 1. How to run

```bash
cp .env.example .env          # set DB_OWNER_PASSWORD, DB_PASSWORD, JWT_SECRET
docker compose up --build     # PostgreSQL + Redis + backend + frontend
```

1. The `db` container creates the database and its owner `pocketlens_owner`; the init script
   [`infra/postgres/01-app-user.sh`](../../infra/postgres/01-app-user.sh) creates the application login
   `pocketlens_app` (no superuser, no CREATEDB, no CREATEROLE).
2. On start the backend runs Flyway **as the owner** (`SPRING_FLYWAY_USER`) and creates the whole schema:
   V1 tables, V2 reference data, V3 constraints, triggers, views and roles. Nothing is created by hand.
3. The application itself connects **as `pocketlens_app`**, a member of `app_write`.

Demo data for an account registered in the app (`psql` connected to the same database):

```bash
docker compose exec -T db psql -U pocketlens_owner -d pocketlens -v email=you@example.com < docs/database/seed-demo-data.sql
```

Production (Render + Neon, see [deployment](../deployment.md)): the same migrations run against Neon
PostgreSQL 16 in Frankfurt. The Neon owner role is not a PostgreSQL superuser.

## 2. Logical schema

Blocks: **identity** (blue), **catalogue** (green), **money** (orange), **assistant & AI** (purple).
Every user-owned table references `users` with `ON DELETE CASCADE`, so deleting an account removes all personal
data in one statement (GDPR Art. 17).

```mermaid
erDiagram
    users ||--o{ refresh_tokens : "signs in with"
    users ||--o{ categories : "owns (NULL = default)"
    users ||--o{ merchant_rules : "owns (NULL = global)"
    categories ||--o{ merchant_rules : "assigned by"
    users ||--o{ import_profiles : "saves"
    users ||--o{ import_batches : "uploads"
    import_batches |o--o{ transactions : "created"
    users ||--o{ transactions : "owns"
    categories |o--o{ transactions : "classifies"
    users ||--o{ budgets : "plans"
    categories ||--o{ budgets : "limited by"
    budgets ||--o{ budget_warnings : "raises"
    users ||--o{ conversations : "asks"
    conversations ||--o{ messages : "contains"
    users |o--o{ ai_usage : "consumes"

    users {
        uuid id PK
        varchar email UK
        varchar password_hash
        varchar display_name
        varchar role
        varchar privacy_notice_version
        timestamptz consent_given_at
        timestamptz created_at
    }
    refresh_tokens {
        uuid id PK
        uuid user_id FK
        varchar token_hash UK
        timestamptz expires_at
        timestamptz revoked_at
    }
    categories {
        uuid id PK
        uuid user_id FK
        varchar system_key UK
        varchar name
        varchar color
        varchar kind
    }
    merchant_rules {
        uuid id PK
        uuid user_id FK
        varchar pattern
        uuid category_id FK
    }
    import_profiles {
        uuid id PK
        uuid user_id FK
        varchar name
        varchar delimiter
        varchar date_column
        varchar amount_column
    }
    import_batches {
        uuid id PK
        uuid user_id FK
        varchar file_name
        int rows_read
        int rows_imported
        int rows_duplicate
    }
    transactions {
        uuid id PK
        uuid user_id FK
        uuid import_batch_id FK
        uuid category_id FK
        date booking_date
        numeric amount
        varchar currency
        varchar merchant
        varchar fingerprint
    }
    budgets {
        uuid id PK
        uuid user_id FK
        uuid category_id FK
        numeric monthly_limit
        varchar currency
    }
    budget_warnings {
        uuid id PK
        uuid budget_id FK
        date warned_on
    }
    conversations {
        uuid id PK
        uuid user_id FK
        varchar title
        timestamptz updated_at
    }
    messages {
        uuid id PK
        uuid conversation_id FK
        varchar role
        text content
        jsonb interpretation
    }
    ai_usage {
        uuid id PK
        uuid user_id FK
        varchar purpose
        int input_tokens
        int output_tokens
    }
```

| Block | Tables |
|---|---|
| Identity | `users`, `refresh_tokens` |
| Catalogue | `categories`, `merchant_rules`, `import_profiles` |
| Money | `import_batches`, `transactions`, `budgets`, `budget_warnings` |
| Assistant & AI | `conversations`, `messages`, `ai_usage` |

Relationship types: one-to-many (most), optional one-to-many (`import_batches → transactions`,
`categories → transactions`: a transaction may be uncategorised), and many-to-many resolved through a table
(`users ↔ categories` through `budgets`, each with its own limit and currency). `categories` and `merchant_rules`
are shared or private: `user_id IS NULL` means a default row visible to everyone.

## 3. Data dictionary

Conventions: primary keys are `UUID` generated by the application (no sequences, safe to create offline and to
merge); money is `NUMERIC(14,2)` (exact, never floating point); currency is an ISO 4217 code; instants are
`TIMESTAMPTZ` (UTC), calendar days are `DATE`. Enumerations are `VARCHAR` with a `CHECK` list (readable in SQL,
mapped with `@Enumerated(STRING)`).

### users — accounts

| Column | Type | Null | Key / constraint | Description, data quality |
|---|---|---|---|---|
| id | UUID | no | PK | |
| email | VARCHAR(254) | no | UNIQUE, `ck_users_email` | Login. Stored lower-case, must contain `@`. Personal data, masked in views. |
| password_hash | VARCHAR(100) | no | | BCrypt (cost 12). Plain passwords are never stored. |
| display_name | VARCHAR(80) | no | `ck_users_display_name` | Not blank. Personal data. |
| role | VARCHAR(16) | no | `ck_users_role` | `USER` or `ADMIN`. |
| privacy_notice_version | VARCHAR(16) | no | | Version of the privacy notice accepted at sign-up. |
| consent_given_at | TIMESTAMPTZ | no | | When consent was given (GDPR Art. 7). |
| created_at | TIMESTAMPTZ | no | | |

### refresh_tokens — sessions

| Column | Type | Null | Key / constraint | Description |
|---|---|---|---|---|
| id | UUID | no | PK | |
| user_id | UUID | no | FK → users, cascade | |
| token_hash | VARCHAR(64) | no | UNIQUE | SHA-256 of the token; the token itself is only in the HttpOnly cookie. |
| expires_at | TIMESTAMPTZ | no | `ck_refresh_tokens_expiry` (> created_at) | |
| revoked_at | TIMESTAMPTZ | yes | | Set on logout or rotation; reuse of a revoked token revokes all sessions of the user. |
| created_at | TIMESTAMPTZ | no | | |

### categories — spending categories

| Column | Type | Null | Key / constraint | Description |
|---|---|---|---|---|
| id | UUID | no | PK | Default categories have fixed ids (V2). |
| user_id | UUID | yes | FK → users, cascade | NULL = default category shared by all users. |
| system_key | VARCHAR(40) | yes | UNIQUE | Stable key of a default category (`groceries`…); NULL for user categories. |
| name | VARCHAR(40) | no | `ck_categories_name` | Not blank. |
| color | VARCHAR(7) | no | `ck_categories_color` | `#RRGGBB`. |
| kind | VARCHAR(16) | no | `ck_categories_kind` | `EXPENSE`, `INCOME`, `TRANSFER`; only expenses count as spending. |

### merchant_rules — "merchant → category" rules

| Column | Type | Null | Key / constraint | Description |
|---|---|---|---|---|
| id | UUID | no | PK | |
| user_id | UUID | yes | FK → users, cascade | NULL = global rule maintained by the administrator. |
| pattern | VARCHAR(120) | no | unique per user / globally (partial unique indexes) | Normalised merchant text. |
| category_id | UUID | no | FK → categories, cascade; trigger `trg_merchant_rules_category_owner` | |
| created_at | TIMESTAMPTZ | no | | |

### import_profiles — saved column mappings for unknown banks

| Column | Type | Null | Key / constraint | Description |
|---|---|---|---|---|
| id | UUID | no | PK | |
| user_id | UUID | no | FK → users, cascade; UNIQUE (user_id, name) | |
| name | VARCHAR(60) | no | | Shown in the "Bank format" list. |
| delimiter | VARCHAR(1) | no | `ck_import_profiles_delimiter` | `,` `;` `\|` or tab. |
| date_column, date_format, description_column | VARCHAR | no | | Header names and Java date pattern. |
| amount_column / debit_column, credit_column | VARCHAR(80) | yes | | Either one signed amount column or separate debit and credit columns (validated by the API). |
| currency_column, default_currency | VARCHAR | yes | `ck_import_profiles_currency` | Column with the currency, or a fixed ISO code. |
| decimal_separator | VARCHAR(1) | no | `ck_import_profiles_decimal` | `.` or `,`. |
| created_at | TIMESTAMPTZ | no | | |

### import_batches — one uploaded file

| Column | Type | Null | Key / constraint | Description |
|---|---|---|---|---|
| id | UUID | no | PK | |
| user_id | UUID | no | FK → users, cascade | |
| file_name, format_name | VARCHAR | no | | |
| rows_read, rows_imported, rows_duplicate, rows_skipped, rows_needs_review | INT | no | `ck_import_batches_counts` (≥ 0) | Import summary shown to the user. |
| created_at | TIMESTAMPTZ | no | | |

### transactions — bank operations (central table)

| Column | Type | Null | Key / constraint | Description, data quality |
|---|---|---|---|---|
| id | UUID | no | PK | |
| user_id | UUID | no | FK → users, cascade | Every query filters by it (tenant isolation). |
| import_batch_id | UUID | yes | FK → import_batches, SET NULL | Origin file. |
| booking_date | DATE | no | | Booking day from the statement. |
| amount | NUMERIC(14,2) | no | | Negative = money spent, positive = received. |
| currency | VARCHAR(3) | no | `ck_transactions_currency` | Upper-case ISO code. Amounts are never summed across currencies. |
| description | VARCHAR(255) | no | | Text from the bank, truncated to 255. |
| merchant | VARCHAR(120) | no | | Normalised merchant (digits and noise removed) used by rules. |
| category_id | UUID | yes | FK → categories, SET NULL; trigger `trg_transactions_category_owner` | NULL = not categorised yet. |
| categorization_source | VARCHAR(10) | no | `ck_transactions_source` | `NONE`, `RULE`, `AI`, `MANUAL`. |
| confidence | NUMERIC(3,2) | yes | `ck_transactions_confidence` (0…1) | AI confidence; below 0.80 → needs review. |
| needs_review | BOOLEAN | no | default FALSE | Shown in the review queue. |
| fingerprint | VARCHAR(64) | no | UNIQUE (user_id, fingerprint), `ck_transactions_fingerprint` | SHA-256 hex of date, amount, currency and description: re-importing a file creates no duplicates. |
| created_at | TIMESTAMPTZ | no | | |

### budgets — monthly limits

| Column | Type | Null | Key / constraint | Description |
|---|---|---|---|---|
| id | UUID | no | PK | |
| user_id | UUID | no | FK → users, cascade; UNIQUE (user_id, category_id, currency) | One budget per category and currency. |
| category_id | UUID | no | FK → categories, cascade; trigger `trg_budgets_category_owner` | |
| monthly_limit | NUMERIC(14,2) | no | CHECK > 0 | |
| currency | VARCHAR(3) | no | `ck_budgets_currency` | |
| created_at | TIMESTAMPTZ | no | | |

### budget_warnings — "you will exceed the budget" notifications

| Column | Type | Null | Key / constraint | Description |
|---|---|---|---|---|
| id | UUID | no | PK | |
| budget_id | UUID | no | FK → budgets, cascade; UNIQUE (budget_id, warned_on) | At most one warning per budget and day. |
| warned_on | DATE | no | | |
| projected_overrun_date | DATE | yes | | Forecast day the limit is reached. |

### conversations, messages — AI assistant chat

| Column | Type | Null | Key / constraint | Description |
|---|---|---|---|---|
| conversations.id | UUID | no | PK | |
| conversations.user_id | UUID | no | FK → users, cascade | |
| conversations.title | VARCHAR(80) | yes | | First question, shortened. |
| conversations.created_at / updated_at | TIMESTAMPTZ | no | | `updated_at` is moved by trigger `trg_messages_touch_conversation`. |
| messages.id | UUID | no | PK | |
| messages.conversation_id | UUID | no | FK → conversations, cascade | |
| messages.role | VARCHAR(10) | no | `ck_messages_role` | `USER` or `ASSISTANT`. |
| messages.content | TEXT | no | | Message text. |
| messages.interpretation | JSONB | yes | | How the question was understood: `{tool, period, category, currency}`. |
| messages.tool_calls | JSONB | yes | | Tools the model called with their arguments (audit). |
| messages.source_transaction_ids | JSONB | yes | | Array of transaction ids the answer is based on. |
| messages.created_at | TIMESTAMPTZ | no | | |

JSONB is used only for these three audit attributes: their shape depends on the tool the model chose, they are
written once, read as a whole and never filtered on. All data that is queried lives in typed columns.

### ai_usage — AI cost accounting

| Column | Type | Null | Key / constraint | Description |
|---|---|---|---|---|
| id | UUID | no | PK | |
| user_id | UUID | yes | FK → users, SET NULL | Kept anonymised after account deletion for cost statistics. |
| purpose | VARCHAR(20) | no | `ck_ai_usage_purpose` | `CATEGORIZATION` or `ASSISTANT`. |
| input_tokens, output_tokens | INT | no | `ck_ai_usage_tokens` (≥ 0) | |
| created_at | TIMESTAMPTZ | no | | |

## 4. Integrity and transactions

- **Keys**: every table has a UUID primary key; all references are foreign keys with an explicit delete rule
  (`CASCADE` for owned data, `SET NULL` where history must survive: a deleted category leaves transactions
  uncategorised, a deleted batch keeps its transactions).
- **Uniqueness** that is a business rule: one e-mail per account, one budget per category and currency, one
  merchant rule per pattern, one warning per budget and day, no duplicate transaction (`user_id, fingerprint`).
- **CHECK constraints** (V3) for every enumeration, ISO currency codes, colours, confidence range, positive limits,
  non-negative counters and token expiry.
- **Cross-row rule** a foreign key cannot express: a transaction, budget or rule may only use the user's own or a
  default category — enforced by trigger, see §5.
- **Transactions**: each service method is one database transaction (`@Transactional`, isolation READ COMMITTED).
  A whole CSV import is atomic: if any row is invalid, nothing is saved; duplicates are detected inside the
  same transaction and protected by the unique constraint against concurrent uploads. Correcting a category,
  creating the rule and re-categorising the same merchant happen in one transaction. Account deletion is one
  `DELETE` cascading through all tables.

## 5. Business logic in the database

| Object | Type | What it does |
|---|---|---|
| `fn_check_category_owner()` + `trg_transactions_category_owner`, `trg_budgets_category_owner`, `trg_merchant_rules_category_owner` | trigger function, `BEFORE INSERT/UPDATE` | Rejects a category that belongs to another user (tenant isolation even if application code has a bug). |
| `fn_touch_conversation()` + `trg_messages_touch_conversation` | trigger function, `AFTER INSERT` | A new message moves its conversation to the top of the list. |
| `fn_spent_in_month(user, category, currency, month)` | SQL function | Money spent in a category in one month and currency; used by `v_budget_status`. |
| `fn_mask_email(email)` | SQL function, IMMUTABLE | `john@example.com` → `j***@example.com`. |

## 6. Views and personal data masking

| View | Purpose |
|---|---|
| `v_monthly_category_spending` | Spent, received and count per user, month, currency and category (uncategorised included). |
| `v_budget_status` | Every budget with the amount spent this month and the share used. |
| `v_users_masked` | Users without personal data (masked e-mail and name) with activity counters, for support and statistics. |

Personal data in the database: `users.email`, `users.display_name`, and free text of transactions. Protection:
masked views for reporting roles; `app_read` has no access to `users` and `refresh_tokens`; transaction texts
are additionally stripped of IBANs, card numbers, e-mails and phone numbers before being sent to the AI provider
(`PiiSanitizer`); account deletion removes all of them.

## 7. Roles and access rights

| Role | Login | Rights | Used by |
|---|---|---|---|
| `app_read` | no (group) | `SELECT` on business tables and views; **no** `users`, `refresh_tokens` | Reporting, support, analysts |
| `app_write` | no (group) | `SELECT, INSERT, UPDATE, DELETE` on all tables, `SELECT` on views; no DDL | The running application |
| `app_admin` | no (group) | All privileges on the schema and its objects | Administration, migrations |
| `pocketlens_owner` | yes | Owns the database, runs Flyway | Migrations only |
| `pocketlens_app` | yes | Member of `app_write`; NOSUPERUSER, NOCREATEDB, NOCREATEROLE | Spring Boot application |

New objects: `ALTER DEFAULT PRIVILEGES` grants tables created by later migrations to `app_write` and `app_admin`
automatically; read access for `app_read` is granted explicitly in the migration that creates a table, so new
personal data is never exposed by default. Verified by `DatabaseIT.rolesSeparateReadWriteAndAdministration`.

## 8. Indexes

| Index | Query it serves |
|---|---|
| `idx_transactions_user_date (user_id, booking_date DESC)` | Transaction list, newest first, with date filter and paging. |
| `idx_transactions_user_category_date (user_id, category_id, booking_date)` | Dashboard and budgets: sums per category and period; assistant tools. |
| `idx_transactions_user_merchant (user_id, merchant)` | Re-categorising all transactions of a merchant after a correction; subscription detection. |
| `idx_transactions_review (user_id) WHERE needs_review` | Review queue — partial index, small because few rows need review. |
| `idx_transactions_waiting (created_at) WHERE category_id IS NULL AND categorization_source = 'NONE'` | Background job retrying AI categorisation — partial. |
| `uq_transactions_fingerprint (user_id, fingerprint)` | De-duplication on import. |
| `idx_import_batches_user_created`, `idx_conversations_user_updated`, `idx_messages_conversation_created` | "Recent imports", conversation list, chat history — all ordered lists per owner. |
| `idx_refresh_tokens_user`, `idx_categories_user`, `idx_ai_usage_created` | Foreign-key lookups and AI cost statistics by period. |
| partial unique `uq_merchant_rules_user_pattern`, `uq_merchant_rules_global_pattern` | One rule per pattern, separately for user and global rules (NULL-safe). |

Every index leads with `user_id` where data is per user, because every query is scoped to one user.
The transaction → category association is lazy and lists are paged; budgets and merchant rules load their
category eagerly on purpose (one small row that is always displayed with them).

## 9. Schema versioning

- Every change is a new Flyway migration `V<n>__description.sql` in Git; applied migrations are never edited.
  Flyway records each applied version with a checksum in `flyway_schema_history` and refuses to start if a
  file was changed after being applied.
- Hibernate runs with `ddl-auto: validate`: the application fails at start-up if entities and schema differ.
- History: V1 schema (2026-11) · V2 reference data · V3 constraints, triggers, views, roles (2026-12).
- CI applies all migrations to a fresh PostgreSQL 16 on every push (Testcontainers) and runs the integration tests.
- `schema.sql` is regenerated with `pg_dump --schema-only` after a new migration.

## 10. Design decisions

- **PostgreSQL (relational, OLTP)**: financial data needs ACID transactions, exact `NUMERIC` money, foreign keys
  and constraints; the access pattern is many small reads and writes per user. A NoSQL store would give up
  these guarantees without a benefit at this scale. Analytics (dashboard, budgets) are simple aggregates on
  indexed columns, so a separate OLAP database is not justified; the dashboard result is cached in Redis.
- **Normalisation (3NF)**: every non-key attribute depends only on its table's key — categories are referenced,
  not copied into transactions; import statistics live in `import_batches`, not in each transaction; budgets
  reference category and user instead of repeating names. Deliberate exceptions: `transactions.merchant` is
  derived from `description` and stored because rules and re-categorisation query it (indexed), and the
  three JSONB audit columns of `messages` (see §3).
- **UUID keys** instead of sequences: ids are not guessable in URLs and can be generated before insert.
