package in.marketbrain.feature;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.stream.IntStream;
import org.junit.jupiter.api.Test;
import static org.assertj.core.api.Assertions.assertThat;

class JswDuluxSplitFeatureTest {
    @Test
    void postSplitWindowCannotUsePreSplitPricesOrVolumes() {
        var day = LocalDate.of(2026, 10, 22);
        var candles = IntStream.rangeClosed(-252, 0).mapToObj(i -> new FeatureCandle(day.plusDays(i),
                "UPSTOX", BigDecimal.TEN, BigDecimal.TEN, BigDecimal.TEN, BigDecimal.TEN, BigDecimal.ONE, false)).toList();
        var service = new FeaturePreviewService(null, new TechnicalFeatureCalculator());
        var result = service.previewFromCanonical("JSWDULUX", day, candles);
        assertThat(result.status()).isEqualTo("INSUFFICIENT_HISTORY");
        assertThat(result.eligibleObservationCount()).isEqualTo(1);
        assertThat(result.features()).isNull();
        assertThat(service.previewFromCanonical("JSWDULUX", day.minusDays(1), candles.subList(0,252))
                .eligibleObservationCount()).isEqualTo(252);
    }
}
