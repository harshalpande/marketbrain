package in.marketbrain.marketdata.upstox;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.sql.Date;
import java.sql.Timestamp;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.time.Instant;
import java.time.LocalDate;
import java.util.ArrayList;
import java.util.HexFormat;
import java.util.List;

@Service
public class UpstoxMarketDataService {

    private static final String SOURCE_CODE = "UPSTOX";
    private static final String CORPORATE_ACTION_SOURCE_URL =
            "https://upstox.com/developer/api-documentation/get-corporate-actions/";

    private final UpstoxReadOnlyClient client;
    private final UpstoxDataQualityService qualityService;
    private final UpstoxCandleBatchNormalizer candleBatchNormalizer;
    private final JdbcTemplate jdbcTemplate;

    public UpstoxMarketDataService(
            UpstoxReadOnlyClient client,
            UpstoxDataQualityService qualityService,
            UpstoxCandleBatchNormalizer candleBatchNormalizer,
            JdbcTemplate jdbcTemplate
    ) {
        this.client = client;
        this.qualityService = qualityService;
        this.candleBatchNormalizer = candleBatchNormalizer;
        this.jdbcTemplate = jdbcTemplate;
    }

    @Transactional
    public UpstoxImportResult importNseEquityInstruments() {
        UpstoxFetchResult<List<UpstoxInstrument>> fetch = client.fetchNseInstruments();
        if (!fetch.succeeded()) {
            markSourceFailureUnlessDisabled(fetch);
            return UpstoxImportResult.providerFailure(fetch);
        }

        List<UpstoxInstrument> accepted = fetch.data().stream().filter(UpstoxInstrument::isNseEquity).toList();
        if (accepted.isEmpty()) {
            markSourceFailure();
            return new UpstoxImportResult(
                    "INVALID_DATA", fetch.data().size(), 0, fetch.data().size(), 0, List.of(), List.of(),
                    "The provider file contained no valid NSE cash-equity instruments.");
        }
        jdbcTemplate.update("""
                UPDATE provider_instrument mapping
                SET active = FALSE
                FROM market_data_source source
                WHERE mapping.source_id = source.id AND source.code = ?
                """, SOURCE_CODE);
        for (UpstoxInstrument item : accepted) {
            jdbcTemplate.update("""
                    INSERT INTO instrument (exchange, symbol, isin, display_name, active)
                    VALUES ('NSE', ?, ?, ?, TRUE)
                    ON CONFLICT (exchange, symbol) DO UPDATE SET
                        isin = EXCLUDED.isin,
                        display_name = EXCLUDED.display_name,
                        active = TRUE,
                        updated_at = CURRENT_TIMESTAMP
                    """, item.tradingSymbol(), item.isin(), item.name());
            jdbcTemplate.update("""
                    INSERT INTO provider_instrument
                        (source_id, instrument_id, provider_instrument_key, segment, instrument_type, active)
                    SELECT source.id, instrument.id, ?, ?, ?, TRUE
                    FROM market_data_source source
                    JOIN instrument ON instrument.exchange = 'NSE' AND instrument.symbol = ?
                    WHERE source.code = ?
                    ON CONFLICT (source_id, provider_instrument_key) DO UPDATE SET
                        instrument_id = EXCLUDED.instrument_id,
                        segment = EXCLUDED.segment,
                        instrument_type = EXCLUDED.instrument_type,
                        active = TRUE,
                        received_at = CURRENT_TIMESTAMP
                    """, item.instrumentKey(), item.segment(), item.instrumentType(),
                    item.tradingSymbol(), SOURCE_CODE);
        }
        markSourceSuccess();
        return new UpstoxImportResult("SUCCESS", fetch.data().size(), accepted.size(),
                fetch.data().size() - accepted.size(), 0, List.of(), List.of(),
                "Official Upstox NSE instrument file imported; only NSE cash equities were accepted.");
    }

    @Transactional
    public UpstoxQuoteResult fetchAndStoreQuote(String instrumentKey) {
        UpstoxFetchResult<UpstoxQuote> fetch = client.fetchFullQuote(instrumentKey);
        if (!fetch.succeeded()) {
            markSourceFailureUnlessDisabled(fetch);
            return UpstoxQuoteResult.providerFailure(instrumentKey, fetch);
        }

        UpstoxQuote quote = fetch.data();
        MarketDataQuality quality = qualityService.assess(quote);
        if ("INVALID".equals(quality.status())) {
            markSourceFailure();
            return new UpstoxQuoteResult("INVALID_DATA", quote.instrumentKey(), quote.tradingSymbol(),
                    quote.lastPrice(), quote.providerPublishedAt(), quote.lastTradeAt(), quality.status(),
                    quality.ageSeconds(), false, false, quality.detail());
        }

        Long instrumentId = findInstrumentId(instrumentKey);
        boolean persisted = instrumentId != null;
        if (persisted) {
            Instant publishedAt = quote.providerPublishedAt() != null
                    ? quote.providerPublishedAt() : quote.lastTradeAt();
            jdbcTemplate.update("""
                    INSERT INTO market_quote_snapshot
                        (instrument_id, source_id, provider_instrument_key, provider_published_at,
                         last_trade_at, last_price, previous_close, volume, quality_status)
                    SELECT ?, id, ?, ?, ?, ?, ?, ?, ?
                    FROM market_data_source WHERE code = ?
                    ON CONFLICT (source_id, provider_instrument_key, provider_published_at) DO UPDATE SET
                        last_trade_at = EXCLUDED.last_trade_at,
                        received_at = CURRENT_TIMESTAMP,
                        last_price = EXCLUDED.last_price,
                        previous_close = EXCLUDED.previous_close,
                        volume = EXCLUDED.volume,
                        quality_status = EXCLUDED.quality_status
                    """, instrumentId, instrumentKey, Timestamp.from(publishedAt), timestampOrNull(quote.lastTradeAt()),
                    quote.lastPrice(), quote.previousClose(), quote.volume(), quality.status(), SOURCE_CODE);
        }
        markSourceSuccess();
        String detail = persisted ? quality.detail()
                : quality.detail() + " Import the NSE instrument master before persisting this key.";
        return new UpstoxQuoteResult("SUCCESS", quote.instrumentKey(), quote.tradingSymbol(), quote.lastPrice(),
                quote.providerPublishedAt(), quote.lastTradeAt(), quality.status(), quality.ageSeconds(),
                quality.isUsableForAction(), persisted, detail);
    }

    @Transactional
    public UpstoxImportResult importHistoricalCandles(UpstoxHistoricalRequest request) {
        return historicalCandles(request, null);
    }

    private UpstoxImportResult historicalCandles(UpstoxHistoricalRequest request, Long splitInstrumentId) {
        UpstoxFetchResult<List<UpstoxCandle>> fetch = client.fetchHistoricalCandles(request);
        if (!fetch.succeeded()) {
            markSourceFailureUnlessDisabled(fetch);
            return UpstoxImportResult.providerFailure(fetch);
        }
        return persistCandles(request, fetch.data(), "Historical", splitInstrumentId);
    }

    @Transactional
    public UpstoxImportResult importCurrentDailyCandles(UpstoxHistoricalRequest request) {
        return currentDailyCandles(request, null);
    }

    @Transactional
    public UpstoxImportResult importSplitDailyChunk(UpstoxHistoricalRequest request, long instrumentId, boolean current) {
        var split = EquitySplit.forNewKey(request.instrumentKey());
        if (split == null || !"days:1".equals(request.intervalCode())
                || request.fromDate().isBefore(split.effective)) {
            throw new IllegalArgumentException("Unexpected equity split request");
        }
        if (!split.hasActiveMapping(jdbcTemplate, instrumentId)) {
            return new UpstoxImportResult("SPLIT_IDENTITY_MISMATCH", 0, 0, 0, 0, List.of(), List.of(),
                    "The planned instrument has no matching active Upstox equity mapping.");
        }
        return current ? currentDailyCandles(request, instrumentId) : historicalCandles(request, instrumentId);
    }

    private UpstoxImportResult currentDailyCandles(UpstoxHistoricalRequest request, Long splitInstrumentId) {
        if (!"days:1".equals(request.intervalCode())) {
            throw new IllegalArgumentException("Current-day enrichment requires the days:1 interval");
        }
        List<UpstoxCandle> providerCandles = new ArrayList<>();
        LocalDate historicalTo = request.toDate().minusDays(1);
        if (!historicalTo.isBefore(request.fromDate())) {
            UpstoxFetchResult<List<UpstoxCandle>> historical = client.fetchHistoricalCandles(
                    new UpstoxHistoricalRequest(request.instrumentKey(), request.unit(), request.interval(),
                            request.fromDate(), historicalTo));
            if (!historical.succeeded()) {
                markSourceFailureUnlessDisabled(historical);
                return UpstoxImportResult.providerFailure(historical);
            }
            providerCandles.addAll(historical.data());
        }
        UpstoxFetchResult<List<UpstoxCandle>> intraday = client.fetchIntradayCandles(
                new UpstoxIntradayRequest(request.instrumentKey(), request.unit(), request.interval()));
        if (!intraday.succeeded()) {
            markSourceFailureUnlessDisabled(intraday);
            return UpstoxImportResult.providerFailure(intraday);
        }
        providerCandles.addAll(intraday.data());
        return persistCandles(request, providerCandles, "Historical catch-up and current-day intraday", splitInstrumentId);
    }

    private UpstoxImportResult persistCandles(
            UpstoxHistoricalRequest request,
            List<UpstoxCandle> providerCandles,
            String evidenceDescription, Long splitInstrumentId
    ) {
        if (splitInstrumentId != null && !validSplitBatch(request, providerCandles)) {
            return new UpstoxImportResult("SPLIT_DAILY_RANGE_INVALID", providerCandles.size(), 0,
                    providerCandles.size(), 0, List.of(), List.of(),
                    "Expected valid post-split candles in the requested range including the target date.");
        }
        Long instrumentId = splitInstrumentId != null ? splitInstrumentId : findInstrumentId(request.instrumentKey());
        if (instrumentId == null) {
            return new UpstoxImportResult("INSTRUMENT_NOT_IMPORTED", providerCandles.size(), 0,
                    providerCandles.size(), 0, List.of(), List.of(),
                    "Import the NSE instrument master before candle ingestion.");
        }

        List<UpstoxCandle> validCandles = providerCandles.stream().filter(qualityService::validCandle).toList();
        UpstoxCandleBatchNormalizer.Result normalized = candleBatchNormalizer.normalize(request, validCandles);
        if (normalized.hasConflicts()) {
            markSourceFailure();
            return new UpstoxImportResult(
                    "INVALID_DATA", providerCandles.size(), 0, providerCandles.size(), 0, List.of(), List.of(),
                    "Upstox returned different daily OHLCV values for the same trading date(s): "
                            + normalized.conflictingTradingDates() + ". Nothing from this response was persisted.");
        }

        for (UpstoxCandleBatchNormalizer.NormalizedCandle normalizedCandle : normalized.candles()) {
            UpstoxCandle candle = normalizedCandle.candle();
            int persistedRows = jdbcTemplate.update("""
                    INSERT INTO market_candle
                        (instrument_id, source_id, interval_code, opened_at, provider_opened_at, source_published_at,
                         open_price, high_price, low_price, close_price, volume, is_complete)
                    SELECT ?, id, ?, ?, ?, NULL, ?, ?, ?, ?, ?, TRUE
                    FROM market_data_source WHERE code = ?
                    ON CONFLICT (instrument_id, source_id, interval_code, opened_at) DO UPDATE SET
                        provider_opened_at = EXCLUDED.provider_opened_at,
                        source_published_at = EXCLUDED.source_published_at,
                        received_at = CURRENT_TIMESTAMP,
                        open_price = EXCLUDED.open_price,
                        high_price = EXCLUDED.high_price,
                        low_price = EXCLUDED.low_price,
                        close_price = EXCLUDED.close_price,
                        volume = EXCLUDED.volume,
                        is_complete = TRUE
                    WHERE market_candle.open_price = EXCLUDED.open_price
                      AND market_candle.high_price = EXCLUDED.high_price
                      AND market_candle.low_price = EXCLUDED.low_price
                      AND market_candle.close_price = EXCLUDED.close_price
                      AND market_candle.volume IS NOT DISTINCT FROM EXCLUDED.volume
                    """, instrumentId, request.intervalCode(), Timestamp.from(candle.openedAt()),
                    Timestamp.from(normalizedCandle.providerOpenedAt()),
                    candle.open(), candle.high(), candle.low(), candle.close(), candle.volume(), SOURCE_CODE);
            if (persistedRows == 0) {
                throw new ConflictingCandleDataException(
                        "Upstox returned OHLCV values that conflict with the stored candle for "
                                + candle.openedAt() + ". Nothing from this response was persisted.");
            }
        }
        markSourceSuccess();
        int invalidRows = providerCandles.size() - validCandles.size();
        return new UpstoxImportResult("SUCCESS", providerCandles.size(), normalized.candles().size(), invalidRows,
                normalized.collapsedDuplicates(), normalized.normalizedTradingDates(),
                normalized.normalizationDetails(),
                evidenceDescription + " candles passed OHLC, timestamp, and volume validation; "
                        + normalized.collapsedDuplicates() + " near-identical same-date row(s) were normalized.");
    }

    @Transactional
    public CorporateActionSyncResult syncCorporateActions(String symbol) {
        InstrumentIdentity instrument = findInstrumentBySymbol(symbol);
        if (instrument == null) {
            throw new IllegalArgumentException("Active NSE instrument was not found for symbol " + symbol);
        }
        if (instrument.isin() == null || instrument.isin().isBlank()) {
            throw new IllegalStateException("Instrument " + instrument.symbol() + " has no ISIN");
        }

        UpstoxFetchResult<List<UpstoxCorporateAction>> fetch = client.fetchCorporateActions(instrument.isin());
        if (!fetch.succeeded()) {
            markSourceFailureUnlessDisabled(fetch);
            return CorporateActionSyncResult.providerFailure(instrument.symbol(), instrument.isin(), fetch);
        }

        int accepted = 0;
        for (UpstoxCorporateAction event : fetch.data()) {
            if (event.effectiveOn() == null || event.actionType() == null) {
                continue;
            }
            accepted += jdbcTemplate.update("""
                    INSERT INTO corporate_action_event
                        (instrument_id, source_id, event_fingerprint, provider_name, action_type, effective_on,
                         announced_on, record_on, amount, ratio, details, source_url)
                    SELECT ?, source.id, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?
                    FROM market_data_source source
                    WHERE source.code = ?
                    ON CONFLICT (source_id, instrument_id, event_fingerprint) DO UPDATE SET
                        provider_name = EXCLUDED.provider_name,
                        action_type = EXCLUDED.action_type,
                        effective_on = EXCLUDED.effective_on,
                        announced_on = EXCLUDED.announced_on,
                        record_on = EXCLUDED.record_on,
                        amount = EXCLUDED.amount,
                        ratio = EXCLUDED.ratio,
                        details = EXCLUDED.details,
                        source_url = EXCLUDED.source_url,
                        received_at = CURRENT_TIMESTAMP
                    """, instrument.id(), fingerprint(instrument.isin(), event), event.name(), event.actionType(),
                    Date.valueOf(event.effectiveOn()), dateOrNull(event.announcedOn()), dateOrNull(event.recordOn()),
                    event.amount(), event.ratio(), event.details(), CORPORATE_ACTION_SOURCE_URL, SOURCE_CODE);
        }
        markSourceSuccess();
        List<CorporateActionEvidence> events = corporateActions(instrument.symbol());
        return new CorporateActionSyncResult(
                "SUCCESS", instrument.symbol(), instrument.isin(), fetch.data().size(), accepted,
                fetch.data().size() - accepted, events,
                "Read-only Upstox corporate actions were stored as evidence; no market candle was modified.");
    }

    public List<CorporateActionEvidence> corporateActions(String symbol) {
        InstrumentIdentity instrument = findInstrumentBySymbol(symbol);
        if (instrument == null) {
            throw new IllegalArgumentException("Active NSE instrument was not found for symbol " + symbol);
        }
        return jdbcTemplate.query("""
                SELECT instrument.symbol, instrument.isin, event.provider_name, event.action_type, event.effective_on,
                       event.announced_on, event.record_on, event.amount, event.ratio,
                       event.details, event.source_url
                FROM corporate_action_event event
                JOIN instrument ON instrument.id = event.instrument_id
                WHERE event.instrument_id = ?
                ORDER BY event.effective_on, event.action_type
                """, (rs, row) -> new CorporateActionEvidence(
                rs.getString("symbol"), rs.getString("isin"), rs.getString("provider_name"),
                rs.getString("action_type"),
                rs.getDate("effective_on").toLocalDate(), localDateOrNull(rs.getDate("announced_on")),
                localDateOrNull(rs.getDate("record_on")), rs.getBigDecimal("amount"), rs.getString("ratio"),
                rs.getString("details"), rs.getString("source_url")), instrument.id());
    }

    private boolean validSplitBatch(UpstoxHistoricalRequest request, List<UpstoxCandle> candles) {
        boolean targetPresent = false;
        for (UpstoxCandle candle : candles) {
            if (!qualityService.validCandle(candle)) {
                return false;
            }
            LocalDate date = candle.openedAt().atZone(java.time.ZoneId.of("Asia/Kolkata")).toLocalDate();
            if (date.isBefore(request.fromDate()) || date.isAfter(request.toDate())) {
                return false;
            }
            targetPresent |= date.equals(request.toDate());
        }
        return targetPresent;
    }

    private Long findInstrumentId(String instrumentKey) {
        List<Long> ids = jdbcTemplate.query("""
                SELECT mapping.instrument_id
                FROM provider_instrument mapping
                JOIN market_data_source source ON source.id = mapping.source_id
                WHERE source.code = ? AND mapping.provider_instrument_key = ? AND mapping.active = TRUE
                """, (resultSet, rowNumber) -> resultSet.getLong(1), SOURCE_CODE, instrumentKey);
        return ids.isEmpty() ? null : ids.getFirst();
    }

    private InstrumentIdentity findInstrumentBySymbol(String symbol) {
        List<InstrumentIdentity> instruments = jdbcTemplate.query("""
                SELECT id, symbol, isin
                FROM instrument
                WHERE exchange = 'NSE' AND UPPER(symbol) = UPPER(?) AND active = TRUE
                """, (rs, row) -> new InstrumentIdentity(
                rs.getLong("id"), rs.getString("symbol"), rs.getString("isin")), symbol);
        return instruments.isEmpty() ? null : instruments.getFirst();
    }

    private String fingerprint(String isin, UpstoxCorporateAction event) {
        String canonical = String.join("|", isin, event.name(), event.actionType(), event.effectiveOn().toString());
        try {
            return HexFormat.of().formatHex(
                    MessageDigest.getInstance("SHA-256").digest(canonical.getBytes(StandardCharsets.UTF_8)));
        } catch (NoSuchAlgorithmException exception) {
            throw new IllegalStateException("SHA-256 is unavailable", exception);
        }
    }

    private Date dateOrNull(LocalDate value) {
        return value == null ? null : Date.valueOf(value);
    }

    private LocalDate localDateOrNull(Date value) {
        return value == null ? null : value.toLocalDate();
    }

    private void markSourceSuccess() {
        jdbcTemplate.update("""
                UPDATE market_data_source
                SET enabled = TRUE, status = 'AVAILABLE', last_success_at = CURRENT_TIMESTAMP
                WHERE code = ?
                """, SOURCE_CODE);
    }

    private void markSourceFailure() {
        jdbcTemplate.update("""
                UPDATE market_data_source
                SET status = 'FAILED', last_failure_at = CURRENT_TIMESTAMP
                WHERE code = ?
                """, SOURCE_CODE);
    }

    private void markSourceFailureUnlessDisabled(UpstoxFetchResult<?> fetch) {
        if (!"NOT_CONFIGURED".equals(fetch.status())) {
            markSourceFailure();
        }
    }

    private Timestamp timestampOrNull(Instant value) {
        return value == null ? null : Timestamp.from(value);
    }

    private record InstrumentIdentity(long id, String symbol, String isin) {
    }
}
