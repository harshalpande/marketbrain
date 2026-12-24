package in.marketbrain.marketdata.upstox;

import java.time.LocalDate;
import java.util.List;
import org.springframework.jdbc.core.JdbcTemplate;

/** Exchange-confirmed transitions. Keep raw candles and feature windows on their own price basis. */
public enum EquitySplit {
    JSWDULUX("INE133A01011", "INE133A01029", LocalDate.of(2026, 10, 22)),
    BOSCHLTD("INE323A01026", "INE323A01034", LocalDate.of(2026, 12, 23));

    final String oldIsin;
    final String newIsin;
    public final String oldKey;
    public final String newKey;
    public final LocalDate effective;

    EquitySplit(String oldIsin, String newIsin, LocalDate effective) {
        this.oldIsin = oldIsin;
        this.newIsin = newIsin;
        this.oldKey = "NSE_EQ|" + oldIsin;
        this.newKey = "NSE_EQ|" + newIsin;
        this.effective = effective;
    }

    public static EquitySplit forSymbol(String symbol, LocalDate asOf) {
        for (var split : values()) {
            if (split.name().equals(symbol) && !asOf.isBefore(split.effective)) return split;
        }
        return null;
    }

    public static EquitySplit forNewKey(String key) {
        for (var split : values()) {
            if (split.newKey.equals(key)) return split;
        }
        return null;
    }

    public static String dailyKey(String symbol, String snapshotKey, LocalDate target) {
        var split = forSymbol(symbol, target);
        return split != null && split.oldKey.equals(snapshotKey) ? split.newKey : snapshotKey;
    }

    public boolean hasActiveMapping(JdbcTemplate jdbcTemplate, long instrumentId) {
        List<Long> ids = jdbcTemplate.query("""
                SELECT mapping.instrument_id
                FROM provider_instrument mapping
                JOIN market_data_source source ON source.id = mapping.source_id
                JOIN instrument i ON i.id = mapping.instrument_id
                WHERE source.code = 'UPSTOX' AND mapping.active
                  AND mapping.provider_instrument_key IN (?, ?)
                  AND i.exchange = 'NSE' AND i.id = ? AND i.active
                  AND i.isin IN (?, ?)
                """, (rs, row) -> rs.getLong(1), oldKey, newKey, instrumentId, oldIsin, newIsin);
        return ids.size() == 1;
    }
}
