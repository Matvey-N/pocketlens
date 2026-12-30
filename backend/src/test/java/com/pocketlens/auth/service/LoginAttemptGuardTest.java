package com.pocketlens.auth.service;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatCode;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

import com.pocketlens.common.error.RateLimitExceededException;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

class LoginAttemptGuardTest {

    private static final Instant START = Instant.parse("2026-12-30T10:00:00Z");
    private static final String EMAIL = "anna@example.com";

    private final Clock clock = mock(Clock.class);
    private final LoginAttemptGuard guard = new LoginAttemptGuard(clock);

    @BeforeEach
    void setUp() {
        when(clock.instant()).thenReturn(START);
    }

    @Test
    void blocksAfterFiveFailuresForFifteenMinutes() {
        fail(4);
        assertThatCode(() -> guard.check(EMAIL)).doesNotThrowAnyException();
        fail(1);
        assertThatThrownBy(() -> guard.check(EMAIL)).isInstanceOf(RateLimitExceededException.class)
                .hasMessageContaining("failed login attempts");
        assertThatCode(() -> guard.check("other@example.com")).doesNotThrowAnyException();

        when(clock.instant()).thenReturn(START.plus(Duration.ofMinutes(15)));
        assertThatCode(() -> guard.check(EMAIL)).doesNotThrowAnyException();
    }

    @Test
    void successResetsTheCounter() {
        fail(4);
        guard.succeeded(EMAIL);
        fail(4);
        assertThatCode(() -> guard.check(EMAIL)).doesNotThrowAnyException();
    }

    @Test
    void expiredCountersStartAgainAndAreRemoved() {
        fail(4);
        when(clock.instant()).thenReturn(START.plus(Duration.ofMinutes(16)));
        fail(1);
        assertThatCode(() -> guard.check(EMAIL)).doesNotThrowAnyException();
        guard.removeExpired();
        assertThat(guard.size()).isEqualTo(1);
        when(clock.instant()).thenReturn(START.plus(Duration.ofMinutes(40)));
        guard.removeExpired();
        assertThat(guard.size()).isZero();
    }

    private void fail(int times) {
        for (int i = 0; i < times; i++) {
            guard.failed(EMAIL);
        }
    }
}
