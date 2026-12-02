package com.pocketlens.importing.service.format;

import org.springframework.stereotype.Component;

/** Swedbank export with semicolons (Estonia, Latvia, or LT files re-saved in Excel). */
@Component
public class SwedbankSemicolonCsvFormat extends SwedbankCsvFormat {

    public SwedbankSemicolonCsvFormat() {
        super("swedbank-semicolon", "Swedbank (EE/LV statement CSV, semicolons)", ';');
    }
}
