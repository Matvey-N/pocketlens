package com.pocketlens.it;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.dao.DataAccessException;
import org.springframework.jdbc.core.JdbcTemplate;

/** Database-level rules of migration V3: CHECK constraints, triggers, views, masking and access roles. */
class DatabaseIT extends IntegrationTest {

    @Autowired
    private JdbcTemplate jdbc;

    @Test
    void checkConstraintsRejectInvalidValues() throws Exception {
        Session session = register();
        assertThatThrownBy(() -> insertTransaction(session.userId(), "eur", null))
                .isInstanceOf(DataAccessException.class)
                .hasMessageContaining("ck_transactions_currency");
        assertThatThrownBy(() -> jdbc.update("update users set role = 'ROOT' where id = ?", session.userId()))
                .hasMessageContaining("ck_users_role");
        assertThatThrownBy(() -> jdbc.update("update users set email = 'Upper@Example.com' where id = ?",
                session.userId())).hasMessageContaining("ck_users_email");
    }

    @Test
    void triggerForbidsCategoryOfAnotherUser() throws Exception {
        Session owner = register();
        Session intruder = register();
        UUID privateCategory = UUID.randomUUID();
        jdbc.update("insert into categories (id, user_id, name, color, kind) values (?, ?, 'Hobby', '#123456', 'EXPENSE')",
                privateCategory, owner.userId());

        insertTransaction(owner.userId(), "EUR", privateCategory);
        assertThatThrownBy(() -> insertTransaction(intruder.userId(), "EUR", privateCategory))
                .hasMessageContaining("belongs to another user");

        UUID sharedGroceries = UUID.fromString("00000000-0000-4000-8000-000000000001");
        insertTransaction(intruder.userId(), "EUR", sharedGroceries);
    }

    @Test
    void viewsAggregatePerCurrencyAndMaskPersonalData() throws Exception {
        Session session = register();
        importCsv(session, SAMPLE_CSV);

        List<Map<String, Object>> rows = jdbc.queryForList(
                "select currency, sum(spent) as spent from v_monthly_category_spending "
                        + "where user_id = ? and month = date '2026-11-01' group by currency order by currency",
                session.userId());
        assertThat(rows).extracting(r -> r.get("currency")).containsExactly("EUR", "USD");
        assertThat(rows.get(1).get("spent").toString()).isEqualTo("25.00");

        String masked = jdbc.queryForObject("select email_masked from v_users_masked where id = ?", String.class,
                session.userId());
        assertThat(masked).startsWith("u***@").doesNotContain(session.email());
        assertThat(jdbc.queryForObject("select fn_mask_email('john@example.com')", String.class))
                .isEqualTo("j***@example.com");
    }

    @Test
    void rolesSeparateReadWriteAndAdministration() {
        assertThat(privilege("app_read", "transactions", "SELECT")).isTrue();
        assertThat(privilege("app_read", "transactions", "INSERT")).isFalse();
        assertThat(privilege("app_read", "users", "SELECT")).isFalse();
        assertThat(privilege("app_read", "v_users_masked", "SELECT")).isTrue();
        assertThat(privilege("app_write", "transactions", "INSERT")).isTrue();
        assertThat(privilege("app_write", "users", "UPDATE")).isTrue();
        assertThat(jdbc.queryForObject("select has_schema_privilege('app_write', current_schema(), 'CREATE')",
                Boolean.class)).isFalse();
        assertThat(jdbc.queryForObject("select has_schema_privilege('app_admin', current_schema(), 'CREATE')",
                Boolean.class)).isTrue();
        assertThat(jdbc.queryForObject(
                "select count(*) from pg_roles where rolname in ('app_read', 'app_write', 'app_admin') "
                        + "and not rolcanlogin and not rolsuper", Integer.class)).isEqualTo(3);
    }

    private boolean privilege(String role, String table, String privilege) {
        return Boolean.TRUE.equals(jdbc.queryForObject("select has_table_privilege(?, ?, ?)", Boolean.class,
                role, table, privilege));
    }

    private void insertTransaction(UUID userId, String currency, UUID categoryId) {
        jdbc.update("""
                insert into transactions (id, user_id, booking_date, amount, currency, description, merchant,
                    category_id, categorization_source, fingerprint, created_at)
                values (?, ?, date '2026-11-10', -5.00, ?, 'TEST', 'TEST', ?, 'MANUAL', ?, now())
                """, UUID.randomUUID(), userId, currency, categoryId,
                UUID.randomUUID().toString().replace("-", "").repeat(2));
    }
}
