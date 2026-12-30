package com.pocketlens.categorization.service;

import static org.assertj.core.api.Assertions.assertThat;

import org.junit.jupiter.api.Test;

class PiiSanitizerTest {

    private final PiiSanitizer sanitizer = new PiiSanitizer();

    @Test
    void removesIbanCardEmailPhoneAndAccountNumbers() {
        String text = "Transfer LT12 1000 0111 0100 1000 card 4111 1111 1111 1111 mail john.doe@mail.com "
                + "phone +370 612 34567 ref 99887766 masked 5168****1234";
        String result = sanitizer.sanitize(text);
        assertThat(result)
                .doesNotContain("LT12", "4111", "john.doe", "612 34567", "99887766", "5168")
                .contains("[IBAN]", "[EMAIL]", "[NUMBER]", "[CARD]");
        assertThat(sanitizer.containsPii(result)).isFalse();
    }

    @Test
    void keepsOrdinaryMerchantNames() {
        assertThat(sanitizer.sanitize("CAFE BLOOM")).isEqualTo("CAFE BLOOM");
        assertThat(sanitizer.sanitize(null)).isEmpty();
    }

    @Test
    void detectsPii() {
        assertThat(sanitizer.containsPii("DE89370400440532013000")).isTrue();
        assertThat(sanitizer.containsPii("SPOTIFY")).isFalse();
        assertThat(sanitizer.containsPii(null)).isFalse();
    }

    @Test
    void dialogueKeepsPeriodsButNotIdentifiers() {
        assertThat(sanitizer.sanitizeDialogue("Spending 2026-11-01 – 2026-11-30, 01.10.2026 and 2025-2026?"))
                .isEqualTo("Spending 2026-11-01 – 2026-11-30, 01.10.2026 and 2025-2026?");
        assertThat(sanitizer.sanitizeDialogue("Paid to LT12 1000 0111 0100 1000 on 2026-11-05 from +370 612 34567?"))
                .isEqualTo("Paid to [IBAN] on 2026-11-05 from [NUMBER]?");
        assertThat(sanitizer.sanitizeDialogue("card 4111 1111 1111 1111")).doesNotContain("1111");
        assertThat(sanitizer.sanitizeDialogue(null)).isEmpty();
    }
}
