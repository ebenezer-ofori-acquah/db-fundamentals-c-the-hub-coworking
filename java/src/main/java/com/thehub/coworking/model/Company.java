package com.thehub.coworking.model;

import java.time.Instant;

public final class Company {
    private final long companyId;
    private final String companyName;
    private final Instant createdAt;

    public Company(long companyId, String companyName, Instant createdAt) {
        this.companyId = companyId;
        this.companyName = companyName;
        this.createdAt = createdAt;
    }

    public long getCompanyId() {
        return companyId;
    }

    public String getCompanyName() {
        return companyName;
    }

    public Instant getCreatedAt() {
        return createdAt;
    }
}
