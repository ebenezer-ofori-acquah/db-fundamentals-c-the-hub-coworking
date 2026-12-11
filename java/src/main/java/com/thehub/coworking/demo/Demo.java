package com.thehub.coworking.demo;

import com.thehub.coworking.dao.CompanyDao;
import com.thehub.coworking.dao.Database;
import com.thehub.coworking.dao.MemberDao;
import com.thehub.coworking.model.Company;
import com.thehub.coworking.model.Member;

import java.sql.Connection;
import java.sql.SQLException;
import java.util.UUID;

public final class Demo {
    private Demo() {
    }

    public static void main(String[] args) throws SQLException {
        try (Connection connection = Database.open()) {
            connection.setAutoCommit(false);
            CompanyDao companyDao = new CompanyDao(connection);
            MemberDao memberDao = new MemberDao(connection);
            String suffix = UUID.randomUUID().toString();

            try {
                runCrudDemo(companyDao, memberDao, suffix);
                connection.rollback();
                System.out.println("[JDBC demo] CRUD passed; transaction rolled back, no rows saved.");
            } catch (SQLException | RuntimeException exception) {
                try {
                    connection.rollback();
                } catch (SQLException rollbackException) {
                    exception.addSuppressed(rollbackException);
                }
                throw exception;
            }
        }
    }

    private static void runCrudDemo(
            CompanyDao companyDao,
            MemberDao memberDao,
            String suffix
    ) throws SQLException {
        Company company = companyDao.create("JDBC demo " + suffix);
        long companyId = company.getCompanyId();

        company = companyDao.findById(companyId)
                .orElseThrow(() -> new SQLException("Created company was not found"));
        System.out.println("[JDBC demo] Company read: " + company.getCompanyName());

        String updatedCompanyName = "JDBC demo updated " + suffix;
        requireUpdated(
                companyDao.update(companyId, updatedCompanyName),
                "Company update affected no row"
        );
        company = companyDao.findById(companyId)
                .orElseThrow(() -> new SQLException("Updated company was not found"));
        System.out.println("[JDBC demo] Company updated: " + company.getCompanyName());

        String email = "jdbc-demo-" + suffix + "@example.test";
        Member member = memberDao.create("JDBC Demo Member", email, companyId);
        member = memberDao.findById(member.getMemberId())
                .orElseThrow(() -> new SQLException("Created member was not found"));
        System.out.println("[JDBC demo] Member read: " + member.getFullName()
                + " (" + member.getEmail() + ")");

        String updatedEmail = "jdbc-demo-updated-" + suffix + "@example.test";
        requireUpdated(
                memberDao.update(
                        member.getMemberId(),
                        "JDBC Demo Member Updated",
                        updatedEmail,
                        companyId
                ),
                "Member update affected no row"
        );
        member = memberDao.findById(member.getMemberId())
                .orElseThrow(() -> new SQLException("Updated member was not found"));
        System.out.println("[JDBC demo] Member updated: " + member.getFullName()
                + " (" + member.getEmail() + ")");

        requireUpdated(
                memberDao.deleteById(member.getMemberId()),
                "Member delete affected no row"
        );
        requireUpdated(companyDao.deleteById(companyId), "Company delete affected no row");
        System.out.println("[JDBC demo] Company and member deleted inside the demo transaction.");
    }

    private static void requireUpdated(boolean updated, String message) throws SQLException {
        if (!updated) {
            throw new SQLException(message);
        }
    }
}
