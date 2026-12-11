package com.thehub.coworking.dao;

import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.SQLException;
import java.util.Properties;

public final class Database {
    private static final String DEFAULT_URL = "jdbc:postgresql://localhost:5432/labdb";
    private static final Path DOT_ENV_PATH = Path.of(".env");

    private Database() {
    }

    public static Connection open() throws SQLException {
        Properties fileSettings = loadDotEnv();
        String password = setting("HUB_DB_PASSWORD", null, fileSettings);
        if (password == null || password.isBlank()) {
            throw new IllegalStateException(
                    "Set HUB_DB_PASSWORD in the project-root .env file"
            );
        }

        return DriverManager.getConnection(
                setting("HUB_DB_URL", DEFAULT_URL, fileSettings),
                setting("HUB_DB_USER", "postgres", fileSettings),
                password
        );
    }

    private static String setting(String name, String defaultValue, Properties fileSettings) {
        String value = fileSettings.getProperty(name);
        return value == null || value.isBlank() ? defaultValue : value;
    }

    private static Properties loadDotEnv() {
        Properties settings = new Properties();
        if (!Files.exists(DOT_ENV_PATH)) {
            return settings;
        }

        try (InputStream input = Files.newInputStream(DOT_ENV_PATH)) {
            settings.load(input);
            return settings;
        } catch (IOException exception) {
            throw new IllegalStateException(
                    "Could not read the project-root .env file at "
                            + DOT_ENV_PATH.toAbsolutePath().normalize(),
                    exception
            );
        }
    }
}
