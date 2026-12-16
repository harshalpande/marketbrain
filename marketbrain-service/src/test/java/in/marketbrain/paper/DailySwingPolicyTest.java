package in.marketbrain.paper;

import org.junit.jupiter.api.Test;
import java.math.BigDecimal;
import java.time.LocalDate;
import static org.junit.jupiter.api.Assertions.*;

class DailySwingPolicyTest {
    private static BigDecimal n(String x){return new BigDecimal(x);}
    private final DailySwingPolicy policy=new DailySwingPolicy(n("3000"),n("3"),
            new DailySwingPolicy.Costs(n("25"),n("45"),n("25"),n("25"),n("10")));
    private final LocalDate d=LocalDate.of(2026,12,16);
    private DailySwingPolicy.Bar bar(String open,String close,String avg,String prev,String prevAvg){
        return new DailySwingPolicy.Bar(n(open),n(close),n(avg),n(prev),n(prevAvg));
    }
    @Test void roundTripUsesLaterOpenAndNetTarget(){
        var first=policy.assess(d,bar("99","101","100","99","100"),null,false);
        assertEquals("BUY",first.decision());assertNull(first.position());
        var buy=policy.assess(d.plusDays(1),bar("100","110","99","101","100"),first,true);
        assertEquals(29,buy.position().shares());assertEquals(n("2932.25"),buy.position().debit());
        assertEquals("HOLD",buy.decision());
        var after=policy.assess(d.plusDays(4),bar("108","105","100","110","99"),buy,true);
        assertEquals("HOLD",after.decision()); // Gross +5%, below +3% after costs
        var exit=policy.assess(d.plusDays(5),bar("105","110","100","105","100"),after,true);
        assertEquals("NET_TARGET",exit.reason());
        var sold=policy.assess(d.plusDays(6),bar("95","95","100","110","100"),exit,true);
        assertEquals("PAPER_SELL",sold.openingEvent());assertNull(sold.position());
        assertEquals(n("-239.14"),sold.realisedNet());
    }
    @Test void expiryDownCrossMissingAndDuplicateTrend(){
        var buy=policy.assess(d,bar("100","101","100","100","100"),null,false);
        var entry=policy.assess(d.plusDays(1),bar("100","99","100","101","100"),buy,true);
        assertEquals("ADVERSE_CROSS",entry.reason());
        var hold=policy.assess(d.plusDays(31),bar("100","100","100","99","100"),entry,false);
        assertEquals("TIME_EXIT",hold.reason());
        assertEquals("NONE",hold.openingEvent());
        assertEquals("HOLD",policy.assess(d,bar("100","110","100","102","100"),null,false).decision());
        assertEquals("EXCLUDED",policy.assess(d,new DailySwingPolicy.Bar(null,null,null,null,null),null,false).decision());
        assertEquals("UNAFFORDABLE",policy.assess(d.plusDays(1),bar("3001","3001","3000","101","100"),buy,true).openingEvent());
    }
}
