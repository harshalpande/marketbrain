package in.marketbrain.marketdata.backfill;

import java.time.LocalDate;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

class HistoricalBackfillSplitRetryTest {
    private final LocalDate before = LocalDate.parse("2026-12-22");
    private final LocalDate target = LocalDate.parse("2026-12-24");
    private final String retired = "NSE_EQ|INE323A01026";

    @Test void persistedDailyBoschChunkUsesOnlyPostSplitDates() {
        var request = HistoricalBackfillWorker.candleRequest("DAILY", "BOSCHLTD", retired, before, target);
        assertEquals("NSE_EQ|INE323A01034", request.instrumentKey());
        assertEquals(before.plusDays(1), request.fromDate());
        assertEquals(target, request.toDate());
        assertEquals(target, HistoricalBackfillWorker.candleRequest("DAILY", "BOSCHLTD", retired, target, target).fromDate());
    }

    @Test void otherSymbolsJobTypesAndPreSplitHistoryKeepTheirOriginalKey() {
        assertEquals(retired, HistoricalBackfillWorker.candleRequest("DAILY", "OTHER", retired, before, target).instrumentKey());
        assertEquals(retired, HistoricalBackfillWorker.candleRequest("DAILY", "BOSCHLTD", retired, before, before).instrumentKey());
        assertEquals(retired, HistoricalBackfillWorker.candleRequest("BACKFILL", "BOSCHLTD", retired, before, target).instrumentKey());
    }
}
