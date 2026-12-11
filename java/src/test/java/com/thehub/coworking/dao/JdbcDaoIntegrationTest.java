package com.thehub.coworking.dao;

import com.thehub.coworking.model.Company;
import com.thehub.coworking.model.Member;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.SQLException;
import java.sql.Statement;
import java.util.Locale;
import java.util.Properties;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

class JdbcDaoIntegrationTest {
    private Connection connection;
    private CompanyDao companyDao;
    private MemberDao memberDao;

    @BeforeEach
    void setUp() throws SQLException, IOException {
        Properties settings = loadProjectDotEnv();
        String databaseUrl = requiredSetting(settings, "HUB_TEST_DB_URL");
        if (!databaseName(databaseUrl).toLowerCase(Locale.ROOT).endsWith("_test")) {
            throw new IllegalArgumentException(
                    "HUB_TEST_DB_URL must target a dedicated database ending in _test"
            );
        }

        connection = DriverManager.getConnection(
                databaseUrl,
                requiredSetting(settings, "HUB_TEST_DB_USER"),
                requiredSetting(settings, "HUB_TEST_DB_PASSWORD")
        );
        connection.setAutoCommit(false);

        String schema = "dao_test_" + UUID.randomUUID().toString().replace("-", "");
        try (Statement statement = connection.createStatement()) {
            statement.execute("CREATE SCHEMA " + schema);
            statement.execute("SET search_path TO " + schema);
            statement.execute("""
                    CREATE TABLE company (
                        company_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
                        company_name text NOT NULL UNIQUE,
                        created_at timestamptz NOT NULL DEFAULT now(),
                        CHECK (btrim(company_name) <> '')
                    )
                    """);
            statement.execute("""
                    CREATE TABLE member (
                        member_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
                        company_id bigint REFERENCES company(company_id) ON DELETE SET NULL,
                        full_name text NOT NULL,
                        email text NOT NULL,
                        created_at timestamptz NOT NULL DEFAULT now(),
                        CHECK (btrim(full_name) <> ''),
                        CHECK (btrim(email) <> '')
                    )
                    """);
            statement.execute(
                    "CREATE UNIQUE INDEX uq_member_email_lower ON member (lower(email))"
            );
        }

        companyDao = new CompanyDao(connection);
        memberDao = new MemberDao(connection);
    }

    private static Properties loadProjectDotEnv() throws IOException {
        Path directory = Path.of("").toAbsolutePath();
        while (directory != null) {
            Path dotEnv = directory.resolve(".env");
            if (Files.isRegularFile(dotEnv)) {
                Properties settings = new Properties();
                try (InputStream input = Files.newInputStream(dotEnv)) {
                    settings.load(input);
                }
                return settings;
            }
            directory = directory.getParent();
        }

        throw new IllegalStateException("Project-root .env file not found");
    }

    private static String requiredSetting(Properties settings, String key) {
        String value = settings.getProperty(key);
        if (value == null || value.isBlank()) {
            throw new IllegalStateException("Set " + key + " in the project-root .env file");
        }
        return value;
    }

    private static String databaseName(String jdbcUrl) {
        int databaseStart = jdbcUrl.lastIndexOf('/') + 1;
        int queryStart = jdbcUrl.indexOf('?', databaseStart);
        return queryStart < 0
                ? jdbcUrl.substring(databaseStart)
                : jdbcUrl.substring(databaseStart, queryStart);
    }

    @AfterEach
    void rollBackAndCloseConnection() throws SQLException {
        if (connection == null) {
            return;
        }
        try {
            connection.rollback();
        } finally {
            connection.close();
        }
    }

    @Test
    void companyDaoSupportsCreateReadUpdateAndDelete() throws SQLException {
        String companyName = "O'Connor & Sons";
        Company created = companyDao.create(companyName);

        assertTrue(created.getCompanyId() > 0);
        assertEquals(companyName, created.getCompanyName());
        assertNotNull(created.getCreatedAt());
        assertEquals(created.getCompanyId(), companyDao.findById(created.getCompanyId())
                .orElseThrow().getCompanyId());
        assertEquals(1, companyDao.findAll().size());

        assertTrue(companyDao.update(created.getCompanyId(), "Updated Company"));
        assertEquals(
                "Updated Company",
                companyDao.findById(created.getCompanyId()).orElseThrow().getCompanyName()
        );
        assertFalse(companyDao.update(-1, "Missing Company"));

        assertTrue(companyDao.deleteById(created.getCompanyId()));
        assertFalse(companyDao.deleteById(created.getCompanyId()));
        assertTrue(companyDao.findById(created.getCompanyId()).isEmpty());
    }

    @Test
    void memberDaoSupportsCreateReadUpdateAndDeleteIncludingNullableCompany()
            throws SQLException {
        Company company = companyDao.create("The Hub");
        Member created = memberDao.create(
                "Member O'Connor",
                "member@example.test",
                company.getCompanyId()
        );

        assertTrue(created.getMemberId() > 0);
        assertEquals(company.getCompanyId(), created.getCompanyId());
        assertEquals(created.getMemberId(), memberDao.findById(created.getMemberId())
                .orElseThrow().getMemberId());
        assertEquals(1, memberDao.findAll().size());

        assertTrue(memberDao.update(
                created.getMemberId(),
                "Updated Member",
                "updated@example.test",
                null
        ));
        Member updated = memberDao.findById(created.getMemberId()).orElseThrow();
        assertEquals("Updated Member", updated.getFullName());
        assertEquals("updated@example.test", updated.getEmail());
        assertNull(updated.getCompanyId());
        assertFalse(memberDao.update(-1, "Missing Member", "missing@example.test", null));

        assertTrue(memberDao.deleteById(created.getMemberId()));
        assertFalse(memberDao.deleteById(created.getMemberId()));
        assertTrue(memberDao.findById(created.getMemberId()).isEmpty());
    }
}
