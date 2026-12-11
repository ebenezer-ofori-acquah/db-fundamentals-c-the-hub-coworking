package com.thehub.coworking.dao;

import com.thehub.coworking.model.Company;

import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.ArrayList;
import java.util.List;
import java.util.Optional;

public final class CompanyDao {
    private static final String COLUMNS = "company_id, company_name, created_at";

    public Company create(String companyName) throws SQLException {
        String sql = "INSERT INTO company (company_name) VALUES (?) "
                + "RETURNING " + COLUMNS;

        try (Connection connection = Database.open();
             PreparedStatement statement = connection.prepareStatement(sql)) {
            statement.setString(1, companyName);
            try (ResultSet resultSet = statement.executeQuery()) {
                if (!resultSet.next()) {
                    throw new SQLException("Creating a company returned no row");
                }
                return map(resultSet);
            }
        }
    }

    public Optional<Company> findById(long companyId) throws SQLException {
        String sql = "SELECT " + COLUMNS + " FROM company WHERE company_id = ?";

        try (Connection connection = Database.open();
             PreparedStatement statement = connection.prepareStatement(sql)) {
            statement.setLong(1, companyId);
            try (ResultSet resultSet = statement.executeQuery()) {
                return resultSet.next() ? Optional.of(map(resultSet)) : Optional.empty();
            }
        }
    }

    public List<Company> findAll() throws SQLException {
        String sql = "SELECT " + COLUMNS + " FROM company ORDER BY company_id";
        List<Company> companies = new ArrayList<>();

        try (Connection connection = Database.open();
             PreparedStatement statement = connection.prepareStatement(sql);
             ResultSet resultSet = statement.executeQuery()) {
            while (resultSet.next()) {
                companies.add(map(resultSet));
            }
        }

        return companies;
    }

    public boolean update(long companyId, String companyName) throws SQLException {
        String sql = "UPDATE company SET company_name = ? WHERE company_id = ?";

        try (Connection connection = Database.open();
             PreparedStatement statement = connection.prepareStatement(sql)) {
            statement.setString(1, companyName);
            statement.setLong(2, companyId);
            return statement.executeUpdate() == 1;
        }
    }

    public boolean deleteById(long companyId) throws SQLException {
        String sql = "DELETE FROM company WHERE company_id = ?";

        try (Connection connection = Database.open();
             PreparedStatement statement = connection.prepareStatement(sql)) {
            statement.setLong(1, companyId);
            return statement.executeUpdate() == 1;
        }
    }

    private static Company map(ResultSet resultSet) throws SQLException {
        return new Company(
                resultSet.getLong("company_id"),
                resultSet.getString("company_name"),
                resultSet.getTimestamp("created_at").toInstant()
        );
    }
}
