package com.pocketlens.auth.service;

import com.pocketlens.common.error.RateLimitExceededException;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

/**
 * Blocks logins for an e-mail address for 15 minutes after 5 failed attempts in a row (US-6.1). Unknown addresses
 * are counted in the same way, so the response does not reveal whether an account exists. In-memory, i.e. per
 * instance; existing sessions keep working during a block.
 */
@Component
public class LoginAttemptGuard {

    static final int MAX_FAILURES = 5;
    static final Duration BLOCK = Duration.ofMinutes(15);

    private static final Logger log = LoggerFactory.getLogger(LoginAttemptGuard.class);

    private final Clock clock;
    private final Map<String, Attempts> attempts = new ConcurrentHashMap<>();

    public LoginAttemptGuard(Clock clock) {
        this.clock = clock;
    }

    /** Throws {@link RateLimitExceededException} with the seconds to wait while the address is blocked. */
    public void check(String email) {
        Instant now = clock.instant();
        Attempts current = attempts.get(email);
        if (current != null && current.failures() >= MAX_FAILURES && current.expiresAt().isAfter(now)) {
            long wait = Duration.between(now, current.expiresAt()).toSeconds() + 1;
            throw new RateLimitExceededException("Too many failed login attempts. Try again in "
                    + (wait + 59) / 60 + " min", wait);
        }
    }

    public void failed(String email) {
        Instant now = clock.instant();
        Attempts updated = attempts.compute(email, (key, old) -> new Attempts(
                old == null || !old.expiresAt().isAfter(now) ? 1 : old.failures() + 1, now.plus(BLOCK)));
        if (updated.failures() == MAX_FAILURES) {
            log.warn("login_blocked minutes={}", BLOCK.toMinutes());
        }
    }

    public void succeeded(String email) {
        attempts.remove(email);
    }

    /** Forgets expired counters so that random addresses cannot fill the memory. */
    @Scheduled(fixedDelayString = "PT5M")
    public void removeExpired() {
        Instant now = clock.instant();
        attempts.values().removeIf(a -> !a.expiresAt().isAfter(now));
    }

    int size() {
        return attempts.size();
    }

    private record Attempts(int failures, Instant expiresAt) {
    }
}
