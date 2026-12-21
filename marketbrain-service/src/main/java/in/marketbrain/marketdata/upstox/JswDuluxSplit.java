package in.marketbrain.marketdata.upstox;

import java.time.LocalDate;
import java.util.List;
import org.springframework.jdbc.core.JdbcTemplate;

/** NSE record date for the 10-for-1 subdivision and replacement ISIN. */
public final class JswDuluxSplit {
    public static final String SYMBOL = "JSWDULUX";
    public static final String OLD_KEY = "NSE_EQ|INE133A01011";
    public static final String NEW_KEY = "NSE_EQ|INE133A01029";
    public static final LocalDate EFFECTIVE = LocalDate.of(2026, 10, 22);

    private JswDuluxSplit() { }

    public static String dailyKey(String symbol, String snapshotKey, LocalDate target) {
        return SYMBOL.equals(symbol) && OLD_KEY.equals(snapshotKey) && !target.isBefore(EFFECTIVE)
                ? NEW_KEY : snapshotKey;
    }

    public static boolean hasActiveMapping(JdbcTemplate jdbcTemplate, long instrumentId) {
        List<Long> ids = jdbcTemplate.query("""
                SELECT mapping.instrument_id
                FROM provider_instrument mapping
                JOIN market_data_source source ON source.id = mapping.source_id
                JOIN instrument i ON i.id = mapping.instrument_id
                WHERE source.code = 'UPSTOX' AND mapping.active
                  AND mapping.provider_instrument_key IN (?, ?)
                  AND i.exchange = 'NSE' AND i.id = ? AND i.active
                  AND i.isin IN ('INE133A01011', 'INE133A01029')
                """, (rs, row) -> rs.getLong(1), OLD_KEY, NEW_KEY, instrumentId);
        return ids.size() == 1;
    }
}
