package com.thehub.coworking.demo;

import com.thehub.coworking.dao.CompanyDao;
import com.thehub.coworking.dao.MemberDao;
import com.thehub.coworking.model.Company;
import com.thehub.coworking.model.Member;

import java.sql.SQLException;
import java.util.UUID;

public final class Demo {
    private Demo() {
    }

    public static void main(String[] args) throws SQLException {
        CompanyDao companyDao = new CompanyDao();
        MemberDao memberDao = new MemberDao();
        String suffix = UUID.randomUUID().toString();

        Company company = companyDao.create("JDBC demo " + suffix);
        long companyId = company.getCompanyId();
        Member member = null;
        Throwable failure = null;

        try {
            company = companyDao.findById(companyId)
                    .orElseThrow(() -> new SQLException("Created company was not found"));
            System.out.println("Company read: " + company.getCompanyName());

            String updatedCompanyName = "JDBC demo updated " + suffix;
            requireUpdated(
                    companyDao.update(companyId, updatedCompanyName),
                    "Company update affected no row"
            );
            company = companyDao.findById(companyId)
                    .orElseThrow(() -> new SQLException("Updated company was not found"));
            System.out.println("Company updated: " + company.getCompanyName());

            String email = "jdbc-demo-" + suffix + "@example.test";
            member = memberDao.create("JDBC Demo Member", email, companyId);
            member = memberDao.findById(member.getMemberId())
                    .orElseThrow(() -> new SQLException("Created member was not found"));
            System.out.println("Member read: " + member.getFullName() + " (" + member.getEmail() + ")");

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
            System.out.println("Member updated: " + member.getFullName() + " (" + member.getEmail() + ")");
        } catch (SQLException | RuntimeException exception) {
            failure = exception;
        }

        SQLException cleanupFailure = cleanup(memberDao, companyDao, member, companyId);
        if (cleanupFailure != null) {
            if (failure != null) {
                failure.addSuppressed(cleanupFailure);
            } else {
                failure = cleanupFailure;
            }
        }

        if (failure instanceof SQLException sqlException) {
            throw sqlException;
        }
        if (failure instanceof RuntimeException runtimeException) {
            throw runtimeException;
        }
        System.out.println("Demo rows deleted.");
    }

    private static SQLException cleanup(
            MemberDao memberDao,
            CompanyDao companyDao,
            Member member,
            long companyId
    ) {
        SQLException failure = null;

        if (member != null) {
            try {
                if (!memberDao.deleteById(member.getMemberId())) {
                    throw new SQLException("Demo member was not found during cleanup");
                }
            } catch (SQLException exception) {
                failure = exception;
            }
        }

        try {
            if (!companyDao.deleteById(companyId)) {
                throw new SQLException("Demo company was not found during cleanup");
            }
        } catch (SQLException exception) {
            if (failure == null) {
                failure = exception;
            } else {
                failure.addSuppressed(exception);
            }
        }

        return failure;
    }

    private static void requireUpdated(boolean updated, String message) throws SQLException {
        if (!updated) {
            throw new SQLException(message);
        }
    }
}
