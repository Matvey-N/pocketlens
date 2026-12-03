-- Demo and edge-case data for one existing account (register it in the app first).
--   psql "postgresql://USER:PASSWORD@HOST/DB" -v email=demo@example.com -f docs/database/seed-demo-data.sql
-- Reference data (default categories, global merchant rules) is loaded by migration V2, not by this script.
-- The script is idempotent: fingerprints are deterministic, so a second run inserts nothing.
\set ON_ERROR_STOP on

BEGIN;

CREATE TEMP TABLE demo_user ON COMMIT DROP AS
SELECT id FROM users WHERE email = lower(:'email');

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM demo_user) THEN
        RAISE EXCEPTION 'no user with this e-mail: register it in the application first';
    END IF;
END $$;

CREATE TEMP TABLE demo_rows (
    booking_date DATE, amount NUMERIC(14, 2), currency VARCHAR(3), description VARCHAR(255),
    merchant VARCHAR(120), category_key VARCHAR(40), source VARCHAR(10), confidence NUMERIC(3, 2), review BOOLEAN
) ON COMMIT DROP;

-- Regular monthly life over three months (September - November 2026).
INSERT INTO demo_rows
SELECT m::date + d, -amount, 'EUR', merchant || ' VILNIUS', merchant, cat, 'RULE', NULL, FALSE
FROM generate_series(date '2026-09-01', date '2026-11-01', interval '1 month') AS m,
     (VALUES (2, 38.40, 'MAXIMA', 'groceries'), (9, 52.10, 'LIDL', 'groceries'), (16, 27.95, 'RIMI', 'groceries'),
             (23, 44.30, 'IKI', 'groceries'), (5, 12.80, 'BOLT', 'transport'), (19, 9.60, 'BOLT', 'transport'),
             (7, 14.50, 'CAFE BLOOM', 'eating_out'), (21, 31.00, 'SUSHI EXPRESS', 'eating_out'),
             (1, 450.00, 'RENT UAB NAMAI', 'housing'), (12, 61.27, 'IGNITIS', 'utilities')) AS v(d, amount, merchant, cat);

-- Subscriptions: monthly charges, one price change (detected as a subscription with a new price).
INSERT INTO demo_rows VALUES
    ('2026-09-03', -10.99, 'EUR', 'SPOTIFY P1234567', 'SPOTIFY', 'subscriptions', 'RULE', NULL, FALSE),
    ('2026-10-03', -10.99, 'EUR', 'SPOTIFY P1234567', 'SPOTIFY', 'subscriptions', 'RULE', NULL, FALSE),
    ('2026-11-03', -11.99, 'EUR', 'SPOTIFY P1234567', 'SPOTIFY', 'subscriptions', 'RULE', NULL, FALSE),
    ('2026-09-15', -13.99, 'EUR', 'NETFLIX.COM', 'NETFLIX', 'subscriptions', 'RULE', NULL, FALSE),
    ('2026-10-15', -13.99, 'EUR', 'NETFLIX.COM', 'NETFLIX', 'subscriptions', 'RULE', NULL, FALSE),
    ('2026-11-15', -13.99, 'EUR', 'NETFLIX.COM', 'NETFLIX', 'subscriptions', 'RULE', NULL, FALSE),
-- Income and transfers (not counted as spending).
    ('2026-09-05', 1850.00, 'EUR', 'SALARY UAB DARBDAVYS', 'SALARY UAB DARBDAVYS', 'income', 'RULE', NULL, FALSE),
    ('2026-10-05', 1850.00, 'EUR', 'SALARY UAB DARBDAVYS', 'SALARY UAB DARBDAVYS', 'income', 'RULE', NULL, FALSE),
    ('2026-11-05', 1850.00, 'EUR', 'SALARY UAB DARBDAVYS', 'SALARY UAB DARBDAVYS', 'income', 'RULE', NULL, FALSE),
    ('2026-11-06', -200.00, 'EUR', 'TRANSFER TO SAVINGS', 'TRANSFER TO SAVINGS', 'transfers', 'MANUAL', NULL, FALSE),
-- Edge cases.
    ('2026-11-08', -25.00, 'USD', 'AMAZON MARKETPLACE', 'AMAZON MARKETPLACE', 'shopping', 'AI', 0.93, FALSE),  -- 2nd currency
    ('2026-11-09', -1299.00, 'EUR', 'APPLE STORE', 'APPLE STORE', 'shopping', 'MANUAL', NULL, FALSE),        -- outlier
    ('2026-11-10', 1299.00, 'EUR', 'APPLE STORE REFUND', 'APPLE STORE REFUND', 'shopping', 'MANUAL', NULL, FALSE), -- refund
    ('2026-11-11', -18.40, 'EUR', 'PAYPAL *XJ7 4029357733', 'PAYPAL XJ7', NULL, 'AI', 0.55, TRUE),          -- needs review
    ('2026-11-12', -7.00, 'EUR', 'UNKNOWN POS 0042', 'UNKNOWN POS', NULL, 'NONE', NULL, TRUE),              -- uncategorised
    ('2026-11-29', -0.01, 'EUR', 'CARD VERIFICATION', 'CARD VERIFICATION', 'other', 'RULE', NULL, FALSE),   -- minimal amount
    ('2026-11-30', -99.00, 'GBP', 'LONDON HOTEL', 'LONDON HOTEL', 'travel', 'AI', 0.88, FALSE);            -- 3rd currency

INSERT INTO import_batches (id, user_id, file_name, format_name, rows_read, rows_imported, rows_duplicate,
                            rows_skipped, rows_needs_review, created_at)
SELECT gen_random_uuid(), u.id, 'demo-seed.csv', 'seed script', (SELECT COUNT(*) FROM demo_rows),
       (SELECT COUNT(*) FROM demo_rows), 0, 0, (SELECT COUNT(*) FROM demo_rows WHERE review), now()
FROM demo_user u;

INSERT INTO transactions (id, user_id, import_batch_id, booking_date, amount, currency, description, merchant,
                          category_id, categorization_source, confidence, needs_review, fingerprint, created_at)
SELECT gen_random_uuid(), u.id,
       (SELECT id FROM import_batches WHERE user_id = u.id AND file_name = 'demo-seed.csv'
        ORDER BY created_at DESC LIMIT 1),
       r.booking_date, r.amount, r.currency, r.description, r.merchant, c.id, r.source, r.confidence, r.review,
       encode(sha256(convert_to(u.id || '|' || r.booking_date || '|' || r.amount || '|' || r.currency || '|'
                                    || r.description, 'UTF8')), 'hex'),
       now()
FROM demo_rows r
         CROSS JOIN demo_user u
         LEFT JOIN categories c ON c.system_key = r.category_key
ON CONFLICT (user_id, fingerprint) DO NOTHING;

-- Budgets: one comfortable, one exceeded in November (groceries 160 EUR vs 162.75 spent), one in USD.
INSERT INTO budgets (id, user_id, category_id, monthly_limit, currency, created_at)
SELECT gen_random_uuid(), u.id, c.id, b.lim, b.cur, now()
FROM demo_user u
         CROSS JOIN (VALUES ('groceries', 160.00, 'EUR'), ('eating_out', 120.00, 'EUR'),
                            ('shopping', 50.00, 'USD')) AS b(key, lim, cur)
         JOIN categories c ON c.system_key = b.key
ON CONFLICT (user_id, category_id, currency) DO NOTHING;

COMMIT;

SELECT category_name, currency, spent, transaction_count
FROM v_monthly_category_spending
WHERE user_id = (SELECT id FROM users WHERE email = lower(:'email')) AND month = date '2026-11-01'
ORDER BY currency, spent DESC NULLS LAST;
