-- V3: integrity rules, database-level business logic, reporting views and access roles.
-- Documented in docs/database/README.md (sections 4-7).

-- ---------------------------------------------------------------------------------------------------------------
-- 1. Domain CHECK constraints: the database rejects values the application would never write.
-- ---------------------------------------------------------------------------------------------------------------
ALTER TABLE users
    ADD CONSTRAINT ck_users_role CHECK (role IN ('USER', 'ADMIN')),
    ADD CONSTRAINT ck_users_email CHECK (email = lower(email) AND email ~ '^[^@\s]+@[^@\s]+$'),
    ADD CONSTRAINT ck_users_display_name CHECK (length(btrim(display_name)) > 0);

ALTER TABLE refresh_tokens
    ADD CONSTRAINT ck_refresh_tokens_expiry CHECK (expires_at > created_at);

ALTER TABLE categories
    ADD CONSTRAINT ck_categories_kind CHECK (kind IN ('EXPENSE', 'INCOME', 'TRANSFER')),
    ADD CONSTRAINT ck_categories_color CHECK (color ~ '^#[0-9A-Fa-f]{6}$'),
    ADD CONSTRAINT ck_categories_name CHECK (length(btrim(name)) > 0);

ALTER TABLE import_profiles
    ADD CONSTRAINT ck_import_profiles_delimiter CHECK (delimiter IN (',', ';', '|', E'\t')),
    ADD CONSTRAINT ck_import_profiles_decimal CHECK (decimal_separator IN ('.', ',')),
    ADD CONSTRAINT ck_import_profiles_currency CHECK (default_currency IS NULL OR default_currency ~ '^[A-Z]{3}$');

ALTER TABLE import_batches
    ADD CONSTRAINT ck_import_batches_counts CHECK (rows_read >= 0 AND rows_imported >= 0 AND rows_duplicate >= 0
        AND rows_skipped >= 0 AND rows_needs_review >= 0);

ALTER TABLE transactions
    ADD CONSTRAINT ck_transactions_currency CHECK (currency ~ '^[A-Z]{3}$'),
    ADD CONSTRAINT ck_transactions_source CHECK (categorization_source IN ('NONE', 'RULE', 'AI', 'MANUAL')),
    ADD CONSTRAINT ck_transactions_confidence CHECK (confidence IS NULL OR confidence BETWEEN 0 AND 1),
    ADD CONSTRAINT ck_transactions_fingerprint CHECK (fingerprint ~ '^[0-9a-f]{64}$');

ALTER TABLE budgets
    ADD CONSTRAINT ck_budgets_currency CHECK (currency ~ '^[A-Z]{3}$');

ALTER TABLE messages
    ADD CONSTRAINT ck_messages_role CHECK (role IN ('USER', 'ASSISTANT'));

ALTER TABLE ai_usage
    ADD CONSTRAINT ck_ai_usage_purpose CHECK (purpose IN ('CATEGORIZATION', 'ASSISTANT')),
    ADD CONSTRAINT ck_ai_usage_tokens CHECK (input_tokens >= 0 AND output_tokens >= 0);

-- ---------------------------------------------------------------------------------------------------------------
-- 2. Business rule a foreign key cannot express: a row may only use a category of the same user or a shared
--    (default) category. Protects tenant isolation even if application code has a bug.
-- ---------------------------------------------------------------------------------------------------------------
CREATE FUNCTION fn_check_category_owner() RETURNS trigger
    LANGUAGE plpgsql AS
$$
DECLARE
    owner UUID;
BEGIN
    IF NEW.category_id IS NULL THEN
        RETURN NEW;
    END IF;
    SELECT user_id INTO owner FROM categories WHERE id = NEW.category_id;
    IF owner IS NOT NULL AND owner IS DISTINCT FROM NEW.user_id THEN
        RAISE EXCEPTION 'category % belongs to another user', NEW.category_id
            USING ERRCODE = 'foreign_key_violation';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_transactions_category_owner
    BEFORE INSERT OR UPDATE OF category_id, user_id ON transactions
    FOR EACH ROW EXECUTE FUNCTION fn_check_category_owner();

CREATE TRIGGER trg_budgets_category_owner
    BEFORE INSERT OR UPDATE OF category_id, user_id ON budgets
    FOR EACH ROW EXECUTE FUNCTION fn_check_category_owner();

CREATE TRIGGER trg_merchant_rules_category_owner
    BEFORE INSERT OR UPDATE OF category_id, user_id ON merchant_rules
    FOR EACH ROW EXECUTE FUNCTION fn_check_category_owner();

-- A new assistant message moves its conversation to the top of the list.
CREATE FUNCTION fn_touch_conversation() RETURNS trigger
    LANGUAGE plpgsql AS
$$
BEGIN
    UPDATE conversations SET updated_at = NEW.created_at
    WHERE id = NEW.conversation_id AND updated_at < NEW.created_at;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_messages_touch_conversation
    AFTER INSERT ON messages
    FOR EACH ROW EXECUTE FUNCTION fn_touch_conversation();

-- ---------------------------------------------------------------------------------------------------------------
-- 3. Functions and views for reporting. Personal data is masked so analysts and support never see e-mails.
-- ---------------------------------------------------------------------------------------------------------------
CREATE FUNCTION fn_mask_email(email TEXT) RETURNS TEXT
    LANGUAGE sql IMMUTABLE STRICT AS
$$
SELECT left(split_part(email, '@', 1), 1) || '***@' || split_part(email, '@', 2)
$$;

-- Money spent per user, month, currency and category. Amounts are never summed across currencies.
CREATE FUNCTION fn_spent_in_month(p_user UUID, p_category UUID, p_currency VARCHAR, p_month DATE)
    RETURNS NUMERIC
    LANGUAGE sql STABLE AS
$$
SELECT COALESCE(SUM(-t.amount), 0)
FROM transactions t
WHERE t.user_id = p_user
  AND t.category_id = p_category
  AND t.currency = p_currency
  AND t.amount < 0
  AND t.booking_date >= date_trunc('month', p_month)::date
  AND t.booking_date < (date_trunc('month', p_month) + INTERVAL '1 month')::date
$$;

CREATE VIEW v_monthly_category_spending AS
SELECT t.user_id,
       date_trunc('month', t.booking_date)::date AS month,
       t.currency,
       t.category_id,
       COALESCE(c.name, 'Uncategorised')         AS category_name,
       SUM(-t.amount) FILTER (WHERE t.amount < 0) AS spent,
       SUM(t.amount) FILTER (WHERE t.amount > 0)  AS received,
       COUNT(*)                                   AS transaction_count
FROM transactions t
         LEFT JOIN categories c ON c.id = t.category_id
GROUP BY t.user_id, date_trunc('month', t.booking_date), t.currency, t.category_id, c.name;

-- Current month budget usage: limit, spent so far and share used.
CREATE VIEW v_budget_status AS
SELECT b.id                                                                      AS budget_id,
       b.user_id,
       b.category_id,
       c.name                                                                    AS category_name,
       b.currency,
       b.monthly_limit,
       fn_spent_in_month(b.user_id, b.category_id, b.currency, CURRENT_DATE)     AS spent_this_month,
       round(100 * fn_spent_in_month(b.user_id, b.category_id, b.currency, CURRENT_DATE) / b.monthly_limit,
             1)                                                                  AS percent_used
FROM budgets b
         JOIN categories c ON c.id = b.category_id;

-- Users without personal data, for administration and support.
CREATE VIEW v_users_masked AS
SELECT u.id,
       fn_mask_email(u.email)                                        AS email_masked,
       left(u.display_name, 1) || '***'                              AS display_name_masked,
       u.role,
       u.created_at,
       (SELECT COUNT(*) FROM transactions t WHERE t.user_id = u.id)  AS transaction_count,
       (SELECT MAX(created_at) FROM import_batches i WHERE i.user_id = u.id) AS last_import_at
FROM users u;

-- ---------------------------------------------------------------------------------------------------------------
-- 4. Access roles (group roles, NOLOGIN). Login roles get one of them:
--      app_read  - read-only reporting and support: business tables and masked views, no credentials;
--      app_write - the running application: read and write data, no DDL;
--      app_admin - schema administration and migrations (the database owner).
--    Where the deployment user may not create roles (some managed services), the step is skipped with a notice.
-- ---------------------------------------------------------------------------------------------------------------
DO
$$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'app_read') THEN
        CREATE ROLE app_read NOLOGIN;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'app_write') THEN
        CREATE ROLE app_write NOLOGIN;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'app_admin') THEN
        CREATE ROLE app_admin NOLOGIN;
    END IF;

    EXECUTE format('GRANT USAGE ON SCHEMA %I TO app_read, app_write', current_schema());
    EXECUTE format('GRANT ALL ON SCHEMA %I TO app_admin', current_schema());

    -- app_read: data needed for reports, never password hashes or refresh tokens.
    GRANT SELECT ON categories, merchant_rules, import_profiles, import_batches, transactions, budgets,
        budget_warnings, conversations, messages, ai_usage TO app_read;
    GRANT SELECT ON v_monthly_category_spending, v_budget_status, v_users_masked TO app_read;

    -- app_write: everything the application does at runtime.
    GRANT SELECT, INSERT, UPDATE, DELETE ON users, refresh_tokens, categories, merchant_rules, import_profiles,
        import_batches, transactions, budgets, budget_warnings, conversations, messages, ai_usage TO app_write;
    GRANT SELECT ON v_monthly_category_spending, v_budget_status, v_users_masked TO app_write;
    GRANT SELECT ON flyway_schema_history TO app_write;

    -- app_admin: full control of all objects.
    EXECUTE format('GRANT ALL ON ALL TABLES IN SCHEMA %I TO app_admin', current_schema());
    EXECUTE format('GRANT ALL ON ALL FUNCTIONS IN SCHEMA %I TO app_admin', current_schema());

    -- Tables created by later migrations: writable by the application, administered by app_admin.
    -- app_read is granted per table in the migration that creates it (no personal data by default).
    EXECUTE format('ALTER DEFAULT PRIVILEGES IN SCHEMA %I GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO app_write',
                   current_schema());
    EXECUTE format('ALTER DEFAULT PRIVILEGES IN SCHEMA %I GRANT ALL ON TABLES TO app_admin', current_schema());

    -- The application login (DB_USERNAME) becomes a member of app_write when it is not the migration owner.
    IF '${app_user}' <> current_user AND EXISTS (SELECT 1 FROM pg_roles WHERE rolname = '${app_user}') THEN
        EXECUTE format('GRANT app_write TO %I', '${app_user}');
    END IF;
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE 'roles not configured: % (the database user may not create roles)', SQLERRM;
END;
$$;
