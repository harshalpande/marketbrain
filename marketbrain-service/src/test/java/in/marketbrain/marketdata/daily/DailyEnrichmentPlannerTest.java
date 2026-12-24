package in.marketbrain.marketdata.daily;

import org.junit.jupiter.api.Test;

import java.time.LocalDate;
import java.util.List;
import java.util.UUID;

import static org.assertj.core.api.Assertions.assertThat;

class DailyEnrichmentPlannerTest {

    private final DailyEnrichmentPlanner planner = new DailyEnrichmentPlanner();
    private final UUID snapshotId = UUID.fromString("11111111-2222-3333-4444-555555555555");
    private final LocalDate target = LocalDate.of(2026, 9, 7);

    @Test
    void classifiesCurrentFetchAndMissingBaselineWithoutWriting() {
        DailyEnrichmentPlanner.Plan plan = planner.plan(snapshotId, target, 366, List.of(
                new DailyEnrichmentPlanner.Candidate(2L, "NSE_EQ|BBB", "BBB", target.minusDays(2)),
                new DailyEnrichmentPlanner.Candidate(1L, "NSE_EQ|AAA", "AAA", target),
                new DailyEnrichmentPlanner.Candidate(3L, "NSE_EQ|CCC", "CCC", null)));

        DailyEnrichmentPreview preview = plan.preview();
        assertThat(preview.instrumentCount()).isEqualTo(3);
        assertThat(preview.upToDateInstruments()).isEqualTo(1);
        assertThat(preview.fetchInstruments()).isEqualTo(1);
        assertThat(preview.blockedInstruments()).isEqualTo(1);
        assertThat(preview.earliestFromDate()).isEqualTo(target.minusDays(1));
        assertThat(preview.totalRequestedCalendarDays()).isEqualTo(2);
        assertThat(preview.databaseWritesPerformed()).isFalse();
        assertThat(preview.manifestHash()).matches("[0-9a-f]{64}");
        assertThat(preview.instruments()).extracting(DailyEnrichmentPreview.Instrument::status)
                .containsExactly("UP_TO_DATE", "FETCH_REQUIRED", "NO_BASELINE");
        assertThat(plan.fetchItems()).extracting(DailyEnrichmentPlanner.PlannedInstrument::symbol)
                .containsExactly("BBB");
    }

    @Test
    void manifestIsDeterministicRegardlessOfInputOrdering() {
        var first = new DailyEnrichmentPlanner.Candidate(1L, "NSE_EQ|AAA", "AAA", target.minusDays(1));
        var second = new DailyEnrichmentPlanner.Candidate(2L, "NSE_EQ|BBB", "BBB", target.minusDays(2));

        String forward = planner.plan(snapshotId, target, 366, List.of(first, second))
                .preview().manifestHash();
        String reverse = planner.plan(snapshotId, target, 366, List.of(second, first))
                .preview().manifestHash();

        assertThat(forward).isEqualTo(reverse);
    }

    @Test
    void blocksCatchupBeyondConfiguredLimit() {
        DailyEnrichmentPreview preview = planner.plan(snapshotId, target, 30, List.of(
                new DailyEnrichmentPlanner.Candidate(
                        1L, "NSE_EQ|AAA", "AAA", target.minusDays(31))))
                .preview();

        assertThat(preview.fetchInstruments()).isZero();
        assertThat(preview.blockedInstruments()).isEqualTo(1);
        assertThat(preview.instruments().getFirst().status()).isEqualTo("CATCHUP_LIMIT_EXCEEDED");
    }

    @Test
    void usesSuccessorAtSplitAndResumesIncrementally() {
        var split = LocalDate.of(2026, 10, 22);
        var old = new DailyEnrichmentPlanner.Candidate(42, "NSE_EQ|INE133A01011", "JSWDULUX", split.minusDays(7));
        var before = planner.plan(snapshotId, split.minusDays(1), 366, List.of(old)).fetchItems().getFirst();
        assertThat(before.providerInstrumentKey()).isEqualTo(old.providerInstrumentKey());
        var after = planner.plan(snapshotId, split, 366, List.of(old)).fetchItems().getFirst();
        assertThat(after.providerInstrumentKey()).isEqualTo("NSE_EQ|INE133A01029");
        assertThat(after.requestedFrom()).isEqualTo(split);
        assertThat(after.instrumentId()).isEqualTo(42);
        var current = new DailyEnrichmentPlanner.Candidate(42, old.providerInstrumentKey(), old.symbol(), split.plusDays(10));
        assertThat(planner.plan(snapshotId, split.plusDays(11), 366, List.of(current)).fetchItems().getFirst()
                .requestedFrom()).isEqualTo(split.plusDays(11));
    }
    @Test
    void boschSuccessorStartsOnExDate() {
        var day = LocalDate.of(2026, 12, 23);
        var c = new DailyEnrichmentPlanner.Candidate(17, "NSE_EQ|INE323A01026", "BOSCHLTD", day.minusDays(2));
        assertThat(planner.plan(snapshotId, day.minusDays(1), 366, List.of(c)).fetchItems().getFirst()
                .providerInstrumentKey()).isEqualTo(c.providerInstrumentKey());
        var next = planner.plan(snapshotId, day, 366, List.of(c)).fetchItems().getFirst();
        assertThat(next.providerInstrumentKey()).isEqualTo("NSE_EQ|INE323A01034");
        assertThat(next.requestedFrom()).isEqualTo(day);
        assertThat(next.instrumentId()).isEqualTo(17);
    }
}
