package com.thehub.coworking.model;

import java.time.Instant;

public final class Member {
    private final long memberId;
    private final Long companyId;
    private final String fullName;
    private final String email;
    private final Instant createdAt;

    public Member(long memberId, Long companyId, String fullName, String email, Instant createdAt) {
        this.memberId = memberId;
        this.companyId = companyId;
        this.fullName = fullName;
        this.email = email;
        this.createdAt = createdAt;
    }

    public long getMemberId() {
        return memberId;
    }

    public Long getCompanyId() {
        return companyId;
    }

    public String getFullName() {
        return fullName;
    }

    public String getEmail() {
        return email;
    }

    public Instant getCreatedAt() {
        return createdAt;
    }
}
