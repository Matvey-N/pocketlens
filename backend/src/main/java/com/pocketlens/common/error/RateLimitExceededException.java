package com.pocketlens.common.error;

import java.util.Map;

/**
 * The caller exceeded a request quota. {@code retryAfterSeconds} is also sent in the Retry-After header.
 */
public class RateLimitExceededException extends ApiException {

    private final long retryAfterSeconds;

    public RateLimitExceededException(long retryAfterSeconds) {
        this("Request limit reached. Try again in " + retryAfterSeconds + " s", retryAfterSeconds);
    }

    public RateLimitExceededException(String message, long retryAfterSeconds) {
        super(ErrorCode.RATE_LIMITED, message, Map.of("retryAfterSeconds", retryAfterSeconds));
        this.retryAfterSeconds = retryAfterSeconds;
    }

    public long retryAfterSeconds() {
        return retryAfterSeconds;
    }
}
