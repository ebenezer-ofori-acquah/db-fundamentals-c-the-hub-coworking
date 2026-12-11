package com.thehub.coworking.dao;

import com.thehub.coworking.model.Member;

import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Types;
import java.util.ArrayList;
import java.util.List;
import java.util.Optional;

public final class MemberDao {
    private static final String COLUMNS =
            "member_id, company_id, full_name, email, created_at";

    public Member create(String fullName, String email, Long companyId) throws SQLException {
        String sql = "INSERT INTO member (full_name, email, company_id) VALUES (?, ?, ?) "
                + "RETURNING " + COLUMNS;

        try (Connection connection = Database.open();
             PreparedStatement statement = connection.prepareStatement(sql)) {
            statement.setString(1, fullName);
            statement.setString(2, email);
            setCompanyId(statement, 3, companyId);
            try (ResultSet resultSet = statement.executeQuery()) {
                if (!resultSet.next()) {
                    throw new SQLException("Creating a member returned no row");
                }
                return map(resultSet);
            }
        }
    }

    public Optional<Member> findById(long memberId) throws SQLException {
        String sql = "SELECT " + COLUMNS + " FROM member WHERE member_id = ?";

        try (Connection connection = Database.open();
             PreparedStatement statement = connection.prepareStatement(sql)) {
            statement.setLong(1, memberId);
            try (ResultSet resultSet = statement.executeQuery()) {
                return resultSet.next() ? Optional.of(map(resultSet)) : Optional.empty();
            }
        }
    }

    public List<Member> findAll() throws SQLException {
        String sql = "SELECT " + COLUMNS + " FROM member ORDER BY member_id";
        List<Member> members = new ArrayList<>();

        try (Connection connection = Database.open();
             PreparedStatement statement = connection.prepareStatement(sql);
             ResultSet resultSet = statement.executeQuery()) {
            while (resultSet.next()) {
                members.add(map(resultSet));
            }
        }

        return members;
    }

    public boolean update(
            long memberId,
            String fullName,
            String email,
            Long companyId
    ) throws SQLException {
        String sql = "UPDATE member SET full_name = ?, email = ?, company_id = ? "
                + "WHERE member_id = ?";

        try (Connection connection = Database.open();
             PreparedStatement statement = connection.prepareStatement(sql)) {
            statement.setString(1, fullName);
            statement.setString(2, email);
            setCompanyId(statement, 3, companyId);
            statement.setLong(4, memberId);
            return statement.executeUpdate() == 1;
        }
    }

    public boolean deleteById(long memberId) throws SQLException {
        String sql = "DELETE FROM member WHERE member_id = ?";

        try (Connection connection = Database.open();
             PreparedStatement statement = connection.prepareStatement(sql)) {
            statement.setLong(1, memberId);
            return statement.executeUpdate() == 1;
        }
    }

    private static void setCompanyId(
            PreparedStatement statement,
            int parameterIndex,
            Long companyId
    ) throws SQLException {
        if (companyId == null) {
            statement.setNull(parameterIndex, Types.BIGINT);
        } else {
            statement.setLong(parameterIndex, companyId);
        }
    }

    private static Member map(ResultSet resultSet) throws SQLException {
        long companyIdValue = resultSet.getLong("company_id");
        Long companyId = resultSet.wasNull() ? null : companyIdValue;

        return new Member(
                resultSet.getLong("member_id"),
                companyId,
                resultSet.getString("full_name"),
                resultSet.getString("email"),
                resultSet.getTimestamp("created_at").toInstant()
        );
    }
}
