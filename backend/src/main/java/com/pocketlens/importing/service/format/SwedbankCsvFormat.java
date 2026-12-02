package com.pocketlens.importing.service.format;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.List;
import java.util.Locale;
import java.util.Optional;
import java.util.Set;
import org.apache.commons.csv.CSVRecord;
import org.springframework.stereotype.Component;

/**
 * Swedbank statement export (Lithuania, Estonia, Latvia; internet bank and mobile app). Example (LT):
 *
 * <pre>
 * "Sąskaitos Nr.","","Data","Gavėjas","Paaiškinimai","Suma","Valiuta","D/K","Įrašo ID",...
 * "LT..","10","2026-11-01","","Likutis pradžiai","120.00","EUR","K","",...
 * "LT..","20","2026-11-03","MAXIMA LT","Pirkinys 1234","12.40","EUR","D","2026110300001",...
 * "LT..","86","2026-11-30","","Likutis pabaigai","98.20","EUR","K","",...
 * </pre>
 *
 * Amounts are unsigned; the D/K column says whether money left (D, debit) or arrived (K/C, credit). The
 * second column is the record type: only type 20 rows are transactions, 10/82/86/900 are balances and totals.
 * Headers are matched in Lithuanian, English, Estonian and Latvian, ignoring diacritics, so a file saved in a
 * Baltic code page is recognised too.
 */
@Component
public class SwedbankCsvFormat implements StatementFormat {

    private static final int MAX_DESCRIPTION = 255;
    private static final String TRANSACTION_TYPE = "20";

    private static final List<String> DATE = keys("Data", "Date", "Kuupäev", "Datums");
    private static final List<String> PARTY = keys("Gavėjas", "Beneficiary", "Saaja/Maksja", "Saņēmējs/Maksātājs",
            "Receiver/Payer");
    private static final List<String> DETAILS = keys("Paaiškinimai", "Details", "Selgitus", "Informācija saņēmējam");
    private static final List<String> AMOUNT = keys("Suma", "Amount", "Summa");
    private static final List<String> CURRENCY = keys("Valiuta", "Currency", "Valuuta", "Valūta");
    private static final List<String> DIRECTION = keys("D/K", "Deebet/Kreedit", "Debets/Kredīts", "Debit/Credit");
    private static final List<String> TYPE = keys("Reatüüp", "Ieraksta tips", "Record type");

    private final String id;
    private final String displayName;
    private final char delimiter;

    public SwedbankCsvFormat() {
        this("swedbank", "Swedbank (LT statement CSV)", ',');
    }

    protected SwedbankCsvFormat(String id, String displayName, char delimiter) {
        this.id = id;
        this.displayName = displayName;
        this.delimiter = delimiter;
    }

    @Override
    public String id() {
        return id;
    }

    @Override
    public String displayName() {
        return displayName;
    }

    @Override
    public char delimiter() {
        return delimiter;
    }

    @Override
    public List<String> requiredColumns() {
        return List.of("Data/Date", "Paaiškinimai/Details", "Suma/Amount", "Valiuta/Currency", "D/K");
    }

    @Override
    public boolean matches(Set<String> lowerCaseHeaders) {
        List<String> headers = lowerCaseHeaders.stream().map(SwedbankCsvFormat::key).toList();
        return List.of(DATE, DETAILS, AMOUNT, CURRENCY, DIRECTION).stream()
                .allMatch(aliases -> headers.stream().anyMatch(aliases::contains));
    }

    @Override
    public Optional<ParsedTransaction> parse(CSVRecord row) throws RowParseException {
        List<String> headers = row.getParser().getHeaderNames();
        String type = recordType(row, headers);
        if (!type.isEmpty() && !TRANSACTION_TYPE.equals(type)) {
            return Optional.empty();
        }
        String amountText = get(row, headers, AMOUNT);
        BigDecimal amount = ValueParsers.parseAmount(amountText, decimalSeparator(amountText)).abs();
        if (amount.signum() == 0) {
            return Optional.empty();
        }
        String direction = get(row, headers, DIRECTION).strip().toUpperCase(Locale.ROOT);
        if (direction.startsWith("D")) {
            amount = amount.negate();
        } else if (!direction.startsWith("K") && !direction.startsWith("C")) {
            throw new RowParseException("D/K value '" + direction + "' is neither D nor K");
        }
        String description = (get(row, headers, PARTY).strip() + " " + get(row, headers, DETAILS).strip()).strip();
        if (description.isEmpty()) {
            throw new RowParseException("description is empty");
        }
        if (description.length() > MAX_DESCRIPTION) {
            description = description.substring(0, MAX_DESCRIPTION);
        }
        return Optional.of(new ParsedTransaction(parseDate(get(row, headers, DATE)), amount,
                ValueParsers.parseCurrency(get(row, headers, CURRENCY).strip().toUpperCase(Locale.ROOT)),
                description));
    }

    /** Record type: a named column (EE/LV) or the unnamed second column (LT). */
    private static String recordType(CSVRecord row, List<String> headers) {
        String named = get(row, headers, TYPE);
        if (!named.isEmpty()) {
            return named.strip();
        }
        if (headers.size() > 1 && headers.get(1).isBlank() && row.size() > 1) {
            return row.get(1).strip();
        }
        return "";
    }

    private static LocalDate parseDate(String raw) throws RowParseException {
        String value = raw.strip();
        return ValueParsers.parseDate(value, value.contains(".") ? "dd.MM.yyyy" : "yyyy-MM-dd");
    }

    private static char decimalSeparator(String amount) {
        return amount.contains(",") && !amount.contains(".") ? ',' : '.';
    }

    private static String get(CSVRecord row, List<String> headers, List<String> aliases) {
        for (int i = 0; i < headers.size() && i < row.size(); i++) {
            if (aliases.contains(key(headers.get(i)))) {
                return row.get(i);
            }
        }
        return "";
    }

    private static List<String> keys(String... names) {
        return java.util.Arrays.stream(names).map(SwedbankCsvFormat::key).toList();
    }

    /** Lower-case ASCII letters, digits and '/' only: "Paaiškinimai", "PaaiÅ¡kinimai" and "Paaikinimai" match. */
    static String key(String header) {
        StringBuilder out = new StringBuilder();
        for (char c : header.toLowerCase(Locale.ROOT).toCharArray()) {
            if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '/') {
                out.append(c);
            }
        }
        return out.toString();
    }
}
