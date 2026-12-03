-- Full DDL of the PocketLens database, generated with pg_dump --schema-only after migrations V1-V3.
-- The source of truth is backend/src/main/resources/db/migration (Flyway); regenerate after new migrations.

-- PostgreSQL database dump

-- Name: fn_check_category_owner(); Type: FUNCTION; Schema: public; Owner: -

CREATE FUNCTION public.fn_check_category_owner() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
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

-- Name: fn_mask_email(text); Type: FUNCTION; Schema: public; Owner: -

CREATE FUNCTION public.fn_mask_email(email text) RETURNS text
    LANGUAGE sql IMMUTABLE STRICT
    AS $$
SELECT left(split_part(email, '@', 1), 1) || '***@' || split_part(email, '@', 2)
$$;

-- Name: fn_spent_in_month(uuid, uuid, character varying, date); Type: FUNCTION; Schema: public; Owner: -

CREATE FUNCTION public.fn_spent_in_month(p_user uuid, p_category uuid, p_currency character varying, p_month date) RETURNS numeric
    LANGUAGE sql STABLE
    AS $$
SELECT COALESCE(SUM(-t.amount), 0)
FROM transactions t
WHERE t.user_id = p_user
  AND t.category_id = p_category
  AND t.currency = p_currency
  AND t.amount < 0
  AND t.booking_date >= date_trunc('month', p_month)::date
  AND t.booking_date < (date_trunc('month', p_month) + INTERVAL '1 month')::date
$$;

-- Name: fn_touch_conversation(); Type: FUNCTION; Schema: public; Owner: -

CREATE FUNCTION public.fn_touch_conversation() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    UPDATE conversations SET updated_at = NEW.created_at
    WHERE id = NEW.conversation_id AND updated_at < NEW.created_at;
    RETURN NEW;
END;
$$;

-- Name: ai_usage; Type: TABLE; Schema: public; Owner: -

CREATE TABLE public.ai_usage (
    id uuid NOT NULL,
    user_id uuid,
    purpose character varying(20) NOT NULL,
    input_tokens integer NOT NULL,
    output_tokens integer NOT NULL,
    created_at timestamp with time zone NOT NULL,
    CONSTRAINT ck_ai_usage_purpose CHECK (((purpose)::text = ANY ((ARRAY['CATEGORIZATION'::character varying, 'ASSISTANT'::character varying])::text[]))),
    CONSTRAINT ck_ai_usage_tokens CHECK (((input_tokens >= 0) AND (output_tokens >= 0)))
);

-- Name: budget_warnings; Type: TABLE; Schema: public; Owner: -

CREATE TABLE public.budget_warnings (
    id uuid NOT NULL,
    budget_id uuid NOT NULL,
    warned_on date NOT NULL,
    projected_overrun_date date
);

-- Name: budgets; Type: TABLE; Schema: public; Owner: -

CREATE TABLE public.budgets (
    id uuid NOT NULL,
    user_id uuid NOT NULL,
    category_id uuid NOT NULL,
    monthly_limit numeric(14,2) NOT NULL,
    currency character varying(3) NOT NULL,
    created_at timestamp with time zone NOT NULL,
    CONSTRAINT budgets_monthly_limit_check CHECK ((monthly_limit > (0)::numeric)),
    CONSTRAINT ck_budgets_currency CHECK (((currency)::text ~ '^[A-Z]{3}$'::text))
);

-- Name: categories; Type: TABLE; Schema: public; Owner: -

CREATE TABLE public.categories (
    id uuid NOT NULL,
    user_id uuid,
    system_key character varying(40),
    name character varying(40) NOT NULL,
    color character varying(7) NOT NULL,
    kind character varying(16) NOT NULL,
    CONSTRAINT ck_categories_color CHECK (((color)::text ~ '^#[0-9A-Fa-f]{6}$'::text)),
    CONSTRAINT ck_categories_kind CHECK (((kind)::text = ANY ((ARRAY['EXPENSE'::character varying, 'INCOME'::character varying, 'TRANSFER'::character varying])::text[]))),
    CONSTRAINT ck_categories_name CHECK ((length(btrim((name)::text)) > 0))
);

-- Name: conversations; Type: TABLE; Schema: public; Owner: -

CREATE TABLE public.conversations (
    id uuid NOT NULL,
    user_id uuid NOT NULL,
    title character varying(80),
    created_at timestamp with time zone NOT NULL,
    updated_at timestamp with time zone NOT NULL
);

-- Name: import_batches; Type: TABLE; Schema: public; Owner: -

CREATE TABLE public.import_batches (
    id uuid NOT NULL,
    user_id uuid NOT NULL,
    file_name character varying(255) NOT NULL,
    format_name character varying(80) NOT NULL,
    rows_read integer DEFAULT 0 NOT NULL,
    rows_imported integer DEFAULT 0 NOT NULL,
    rows_duplicate integer DEFAULT 0 NOT NULL,
    rows_skipped integer DEFAULT 0 NOT NULL,
    rows_needs_review integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone NOT NULL,
    CONSTRAINT ck_import_batches_counts CHECK (((rows_read >= 0) AND (rows_imported >= 0) AND (rows_duplicate >= 0) AND (rows_skipped >= 0) AND (rows_needs_review >= 0)))
);

-- Name: import_profiles; Type: TABLE; Schema: public; Owner: -

CREATE TABLE public.import_profiles (
    id uuid NOT NULL,
    user_id uuid NOT NULL,
    name character varying(60) NOT NULL,
    delimiter character varying(1) NOT NULL,
    date_column character varying(80) NOT NULL,
    date_format character varying(40) NOT NULL,
    description_column character varying(80) NOT NULL,
    amount_column character varying(80),
    debit_column character varying(80),
    credit_column character varying(80),
    currency_column character varying(80),
    default_currency character varying(3),
    decimal_separator character varying(1) NOT NULL,
    created_at timestamp with time zone NOT NULL,
    CONSTRAINT ck_import_profiles_currency CHECK (((default_currency IS NULL) OR ((default_currency)::text ~ '^[A-Z]{3}$'::text))),
    CONSTRAINT ck_import_profiles_decimal CHECK (((decimal_separator)::text = ANY ((ARRAY['.'::character varying, ','::character varying])::text[]))),
    CONSTRAINT ck_import_profiles_delimiter CHECK (((delimiter)::text = ANY ((ARRAY[','::character varying, ';'::character varying, '|'::character varying, '	'::character varying])::text[])))
);

-- Name: merchant_rules; Type: TABLE; Schema: public; Owner: -

CREATE TABLE public.merchant_rules (
    id uuid NOT NULL,
    user_id uuid,
    pattern character varying(120) NOT NULL,
    category_id uuid NOT NULL,
    created_at timestamp with time zone NOT NULL
);

-- Name: messages; Type: TABLE; Schema: public; Owner: -

CREATE TABLE public.messages (
    id uuid NOT NULL,
    conversation_id uuid NOT NULL,
    role character varying(10) NOT NULL,
    content text NOT NULL,
    interpretation jsonb,
    tool_calls jsonb,
    source_transaction_ids jsonb,
    created_at timestamp with time zone NOT NULL,
    CONSTRAINT ck_messages_role CHECK (((role)::text = ANY ((ARRAY['USER'::character varying, 'ASSISTANT'::character varying])::text[])))
);

-- Name: refresh_tokens; Type: TABLE; Schema: public; Owner: -

CREATE TABLE public.refresh_tokens (
    id uuid NOT NULL,
    user_id uuid NOT NULL,
    token_hash character varying(64) NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    revoked_at timestamp with time zone,
    created_at timestamp with time zone NOT NULL,
    CONSTRAINT ck_refresh_tokens_expiry CHECK ((expires_at > created_at))
);

-- Name: transactions; Type: TABLE; Schema: public; Owner: -

CREATE TABLE public.transactions (
    id uuid NOT NULL,
    user_id uuid NOT NULL,
    import_batch_id uuid,
    booking_date date NOT NULL,
    amount numeric(14,2) NOT NULL,
    currency character varying(3) NOT NULL,
    description character varying(255) NOT NULL,
    merchant character varying(120) NOT NULL,
    category_id uuid,
    categorization_source character varying(10) NOT NULL,
    confidence numeric(3,2),
    needs_review boolean DEFAULT false NOT NULL,
    fingerprint character varying(64) NOT NULL,
    created_at timestamp with time zone NOT NULL,
    CONSTRAINT ck_transactions_confidence CHECK (((confidence IS NULL) OR ((confidence >= (0)::numeric) AND (confidence <= (1)::numeric)))),
    CONSTRAINT ck_transactions_currency CHECK (((currency)::text ~ '^[A-Z]{3}$'::text)),
    CONSTRAINT ck_transactions_fingerprint CHECK (((fingerprint)::text ~ '^[0-9a-f]{64}$'::text)),
    CONSTRAINT ck_transactions_source CHECK (((categorization_source)::text = ANY ((ARRAY['NONE'::character varying, 'RULE'::character varying, 'AI'::character varying, 'MANUAL'::character varying])::text[])))
);

-- Name: users; Type: TABLE; Schema: public; Owner: -

CREATE TABLE public.users (
    id uuid NOT NULL,
    email character varying(254) NOT NULL,
    password_hash character varying(100) NOT NULL,
    display_name character varying(80) NOT NULL,
    role character varying(16) NOT NULL,
    privacy_notice_version character varying(16) NOT NULL,
    consent_given_at timestamp with time zone NOT NULL,
    created_at timestamp with time zone NOT NULL,
    CONSTRAINT ck_users_display_name CHECK ((length(btrim((display_name)::text)) > 0)),
    CONSTRAINT ck_users_email CHECK ((((email)::text = lower((email)::text)) AND ((email)::text ~ '^[^@\s]+@[^@\s]+$'::text))),
    CONSTRAINT ck_users_role CHECK (((role)::text = ANY ((ARRAY['USER'::character varying, 'ADMIN'::character varying])::text[])))
);

-- Name: v_budget_status; Type: VIEW; Schema: public; Owner: -

CREATE VIEW public.v_budget_status AS
 SELECT b.id AS budget_id,
    b.user_id,
    b.category_id,
    c.name AS category_name,
    b.currency,
    b.monthly_limit,
    public.fn_spent_in_month(b.user_id, b.category_id, b.currency, CURRENT_DATE) AS spent_this_month,
    round((((100)::numeric * public.fn_spent_in_month(b.user_id, b.category_id, b.currency, CURRENT_DATE)) / b.monthly_limit), 1) AS percent_used
   FROM (public.budgets b
     JOIN public.categories c ON ((c.id = b.category_id)));

-- Name: v_monthly_category_spending; Type: VIEW; Schema: public; Owner: -

CREATE VIEW public.v_monthly_category_spending AS
 SELECT t.user_id,
    (date_trunc('month'::text, (t.booking_date)::timestamp with time zone))::date AS month,
    t.currency,
    t.category_id,
    COALESCE(c.name, 'Uncategorised'::character varying) AS category_name,
    sum((- t.amount)) FILTER (WHERE (t.amount < (0)::numeric)) AS spent,
    sum(t.amount) FILTER (WHERE (t.amount > (0)::numeric)) AS received,
    count(*) AS transaction_count
   FROM (public.transactions t
     LEFT JOIN public.categories c ON ((c.id = t.category_id)))
  GROUP BY t.user_id, (date_trunc('month'::text, (t.booking_date)::timestamp with time zone)), t.currency, t.category_id, c.name;

-- Name: v_users_masked; Type: VIEW; Schema: public; Owner: -

CREATE VIEW public.v_users_masked AS
 SELECT id,
    public.fn_mask_email((email)::text) AS email_masked,
    ("left"((display_name)::text, 1) || '***'::text) AS display_name_masked,
    role,
    created_at,
    ( SELECT count(*) AS count
           FROM public.transactions t
          WHERE (t.user_id = u.id)) AS transaction_count,
    ( SELECT max(i.created_at) AS max
           FROM public.import_batches i
          WHERE (i.user_id = u.id)) AS last_import_at
   FROM public.users u;

-- Name: ai_usage ai_usage_pkey; Type: CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.ai_usage
    ADD CONSTRAINT ai_usage_pkey PRIMARY KEY (id);

-- Name: budget_warnings budget_warnings_pkey; Type: CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.budget_warnings
    ADD CONSTRAINT budget_warnings_pkey PRIMARY KEY (id);

-- Name: budgets budgets_pkey; Type: CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.budgets
    ADD CONSTRAINT budgets_pkey PRIMARY KEY (id);

-- Name: categories categories_pkey; Type: CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.categories
    ADD CONSTRAINT categories_pkey PRIMARY KEY (id);

-- Name: categories categories_system_key_key; Type: CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.categories
    ADD CONSTRAINT categories_system_key_key UNIQUE (system_key);

-- Name: conversations conversations_pkey; Type: CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.conversations
    ADD CONSTRAINT conversations_pkey PRIMARY KEY (id);

-- Name: import_batches import_batches_pkey; Type: CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.import_batches
    ADD CONSTRAINT import_batches_pkey PRIMARY KEY (id);

-- Name: import_profiles import_profiles_pkey; Type: CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.import_profiles
    ADD CONSTRAINT import_profiles_pkey PRIMARY KEY (id);

-- Name: merchant_rules merchant_rules_pkey; Type: CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.merchant_rules
    ADD CONSTRAINT merchant_rules_pkey PRIMARY KEY (id);

-- Name: messages messages_pkey; Type: CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.messages
    ADD CONSTRAINT messages_pkey PRIMARY KEY (id);

-- Name: refresh_tokens refresh_tokens_pkey; Type: CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.refresh_tokens
    ADD CONSTRAINT refresh_tokens_pkey PRIMARY KEY (id);

-- Name: refresh_tokens refresh_tokens_token_hash_key; Type: CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.refresh_tokens
    ADD CONSTRAINT refresh_tokens_token_hash_key UNIQUE (token_hash);

-- Name: transactions transactions_pkey; Type: CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.transactions
    ADD CONSTRAINT transactions_pkey PRIMARY KEY (id);

-- Name: budget_warnings uq_budget_warnings_day; Type: CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.budget_warnings
    ADD CONSTRAINT uq_budget_warnings_day UNIQUE (budget_id, warned_on);

-- Name: budgets uq_budgets_category_currency; Type: CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.budgets
    ADD CONSTRAINT uq_budgets_category_currency UNIQUE (user_id, category_id, currency);

-- Name: import_profiles uq_import_profiles_name; Type: CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.import_profiles
    ADD CONSTRAINT uq_import_profiles_name UNIQUE (user_id, name);

-- Name: transactions uq_transactions_fingerprint; Type: CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.transactions
    ADD CONSTRAINT uq_transactions_fingerprint UNIQUE (user_id, fingerprint);

-- Name: users users_email_key; Type: CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.users
    ADD CONSTRAINT users_email_key UNIQUE (email);

-- Name: users users_pkey; Type: CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.users
    ADD CONSTRAINT users_pkey PRIMARY KEY (id);

-- Name: idx_ai_usage_created; Type: INDEX; Schema: public; Owner: -

CREATE INDEX idx_ai_usage_created ON public.ai_usage USING btree (created_at);

-- Name: idx_categories_user; Type: INDEX; Schema: public; Owner: -

CREATE INDEX idx_categories_user ON public.categories USING btree (user_id);

-- Name: idx_conversations_user_updated; Type: INDEX; Schema: public; Owner: -

CREATE INDEX idx_conversations_user_updated ON public.conversations USING btree (user_id, updated_at DESC);

-- Name: idx_import_batches_user_created; Type: INDEX; Schema: public; Owner: -

CREATE INDEX idx_import_batches_user_created ON public.import_batches USING btree (user_id, created_at DESC);

-- Name: idx_messages_conversation_created; Type: INDEX; Schema: public; Owner: -

CREATE INDEX idx_messages_conversation_created ON public.messages USING btree (conversation_id, created_at);

-- Name: idx_refresh_tokens_user; Type: INDEX; Schema: public; Owner: -

CREATE INDEX idx_refresh_tokens_user ON public.refresh_tokens USING btree (user_id);

-- Name: idx_transactions_review; Type: INDEX; Schema: public; Owner: -

CREATE INDEX idx_transactions_review ON public.transactions USING btree (user_id) WHERE needs_review;

-- Name: idx_transactions_user_category_date; Type: INDEX; Schema: public; Owner: -

CREATE INDEX idx_transactions_user_category_date ON public.transactions USING btree (user_id, category_id, booking_date);

-- Name: idx_transactions_user_date; Type: INDEX; Schema: public; Owner: -

CREATE INDEX idx_transactions_user_date ON public.transactions USING btree (user_id, booking_date DESC);

-- Name: idx_transactions_user_merchant; Type: INDEX; Schema: public; Owner: -

CREATE INDEX idx_transactions_user_merchant ON public.transactions USING btree (user_id, merchant);

-- Name: idx_transactions_waiting; Type: INDEX; Schema: public; Owner: -

CREATE INDEX idx_transactions_waiting ON public.transactions USING btree (created_at) WHERE ((category_id IS NULL) AND ((categorization_source)::text = 'NONE'::text));

-- Name: uq_merchant_rules_global_pattern; Type: INDEX; Schema: public; Owner: -

CREATE UNIQUE INDEX uq_merchant_rules_global_pattern ON public.merchant_rules USING btree (pattern) WHERE (user_id IS NULL);

-- Name: uq_merchant_rules_user_pattern; Type: INDEX; Schema: public; Owner: -

CREATE UNIQUE INDEX uq_merchant_rules_user_pattern ON public.merchant_rules USING btree (user_id, pattern) WHERE (user_id IS NOT NULL);

-- Name: budgets trg_budgets_category_owner; Type: TRIGGER; Schema: public; Owner: -

CREATE TRIGGER trg_budgets_category_owner BEFORE INSERT OR UPDATE OF category_id, user_id ON public.budgets FOR EACH ROW EXECUTE FUNCTION public.fn_check_category_owner();

-- Name: merchant_rules trg_merchant_rules_category_owner; Type: TRIGGER; Schema: public; Owner: -

CREATE TRIGGER trg_merchant_rules_category_owner BEFORE INSERT OR UPDATE OF category_id, user_id ON public.merchant_rules FOR EACH ROW EXECUTE FUNCTION public.fn_check_category_owner();

-- Name: messages trg_messages_touch_conversation; Type: TRIGGER; Schema: public; Owner: -

CREATE TRIGGER trg_messages_touch_conversation AFTER INSERT ON public.messages FOR EACH ROW EXECUTE FUNCTION public.fn_touch_conversation();

-- Name: transactions trg_transactions_category_owner; Type: TRIGGER; Schema: public; Owner: -

CREATE TRIGGER trg_transactions_category_owner BEFORE INSERT OR UPDATE OF category_id, user_id ON public.transactions FOR EACH ROW EXECUTE FUNCTION public.fn_check_category_owner();

-- Name: ai_usage ai_usage_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.ai_usage
    ADD CONSTRAINT ai_usage_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.users(id) ON DELETE SET NULL;

-- Name: budget_warnings budget_warnings_budget_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.budget_warnings
    ADD CONSTRAINT budget_warnings_budget_id_fkey FOREIGN KEY (budget_id) REFERENCES public.budgets(id) ON DELETE CASCADE;

-- Name: budgets budgets_category_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.budgets
    ADD CONSTRAINT budgets_category_id_fkey FOREIGN KEY (category_id) REFERENCES public.categories(id) ON DELETE CASCADE;

-- Name: budgets budgets_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.budgets
    ADD CONSTRAINT budgets_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.users(id) ON DELETE CASCADE;

-- Name: categories categories_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.categories
    ADD CONSTRAINT categories_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.users(id) ON DELETE CASCADE;

-- Name: conversations conversations_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.conversations
    ADD CONSTRAINT conversations_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.users(id) ON DELETE CASCADE;

-- Name: import_batches import_batches_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.import_batches
    ADD CONSTRAINT import_batches_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.users(id) ON DELETE CASCADE;

-- Name: import_profiles import_profiles_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.import_profiles
    ADD CONSTRAINT import_profiles_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.users(id) ON DELETE CASCADE;

-- Name: merchant_rules merchant_rules_category_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.merchant_rules
    ADD CONSTRAINT merchant_rules_category_id_fkey FOREIGN KEY (category_id) REFERENCES public.categories(id) ON DELETE CASCADE;

-- Name: merchant_rules merchant_rules_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.merchant_rules
    ADD CONSTRAINT merchant_rules_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.users(id) ON DELETE CASCADE;

-- Name: messages messages_conversation_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.messages
    ADD CONSTRAINT messages_conversation_id_fkey FOREIGN KEY (conversation_id) REFERENCES public.conversations(id) ON DELETE CASCADE;

-- Name: refresh_tokens refresh_tokens_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.refresh_tokens
    ADD CONSTRAINT refresh_tokens_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.users(id) ON DELETE CASCADE;

-- Name: transactions transactions_category_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.transactions
    ADD CONSTRAINT transactions_category_id_fkey FOREIGN KEY (category_id) REFERENCES public.categories(id) ON DELETE SET NULL;

-- Name: transactions transactions_import_batch_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.transactions
    ADD CONSTRAINT transactions_import_batch_id_fkey FOREIGN KEY (import_batch_id) REFERENCES public.import_batches(id) ON DELETE SET NULL;

-- Name: transactions transactions_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -

ALTER TABLE ONLY public.transactions
    ADD CONSTRAINT transactions_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.users(id) ON DELETE CASCADE;

-- PostgreSQL database dump complete

