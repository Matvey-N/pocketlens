package com.pocketlens.categorization.service;

import java.util.regex.Matcher;
import java.util.regex.Pattern;
import org.springframework.stereotype.Component;

/**
 * Removes personal identifiers (IBANs, card and account numbers, e-mail addresses, phone numbers) from text
 * before it is sent to the LLM provider (NFR-S3).
 */
@Component
public class PiiSanitizer {

    /** Written without spaces, or in groups; later groups need a digit, so the next word is not swallowed. */
    private static final Pattern IBAN = Pattern.compile(
            "\\b[A-Z]{2}\\d{2}(?:[A-Z0-9]{11,30}"
                    + "|\\s?[A-Z0-9]{4}(?:\\s?(?=[A-Z]*\\d)[A-Z0-9]{4}){1,7}(?:\\s?(?=[A-Z]*\\d)[A-Z0-9]{1,4})?)\\b",
            Pattern.CASE_INSENSITIVE);
    private static final Pattern CARD = Pattern.compile("\\b(?:\\d[ -]?){12,19}\\b");
    private static final Pattern MASKED_CARD = Pattern.compile("\\b\\d{4,6}\\*+\\d{2,4}\\b|\\*{2,}\\d{2,4}\\b");
    private static final Pattern EMAIL = Pattern.compile("[\\w.+-]+@[\\w-]+\\.[\\w.]+");
    private static final Pattern PHONE = Pattern.compile("\\+?\\d[\\d ()-]{7,}\\d");
    private static final Pattern LONG_NUMBER = Pattern.compile("\\b\\d{6,}\\b");

    /** Dates and ranges of years look like phone numbers but carry the period of a question. */
    private static final Pattern PERIOD = Pattern.compile(
            "\\b\\d{4}-\\d{2}-\\d{2}\\b|\\b\\d{1,2}[./-]\\d{1,2}[./-]\\d{4}\\b"
                    + "|\\b(?:19|20)\\d{2}\\s?[-–/ ]\\s?(?:19|20)\\d{2}\\b(?![ -]?\\d)");

    /** Like {@link #sanitize}, but keeps dates and year ranges, which free text of a dialogue contains. */
    public String sanitizeDialogue(String text) {
        if (text == null) {
            return "";
        }
        StringBuilder out = new StringBuilder();
        Matcher period = PERIOD.matcher(text);
        int end = 0;
        while (period.find()) {
            out.append(sanitize(text.substring(end, period.start()))).append(period.group());
            end = period.end();
        }
        return out.append(sanitize(text.substring(end))).toString();
    }

    public String sanitize(String text) {
        if (text == null) {
            return "";
        }
        String value = IBAN.matcher(text).replaceAll("[IBAN]");
        value = EMAIL.matcher(value).replaceAll("[EMAIL]");
        value = MASKED_CARD.matcher(value).replaceAll("[CARD]");
        value = CARD.matcher(value).replaceAll("[NUMBER]");
        value = PHONE.matcher(value).replaceAll("[NUMBER]");
        value = LONG_NUMBER.matcher(value).replaceAll("[NUMBER]");
        return value;
    }

    /** {@code true} if the text still contains something that looks like an identifier. */
    public boolean containsPii(String text) {
        return text != null && (IBAN.matcher(text).find() || CARD.matcher(text).find()
                || EMAIL.matcher(text).find() || LONG_NUMBER.matcher(text).find());
    }
}
