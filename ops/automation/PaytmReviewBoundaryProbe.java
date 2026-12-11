package in.marketbrain.paper;

import java.time.Instant;
import static in.marketbrain.paper.PaperAccountEngineering.*;
import static in.marketbrain.paper.PaperApprovalReview.*;

/** Runs against the deployed paper classes in a network-isolated fixture. */
public final class PaytmReviewBoundaryProbe {
    public static void main(String[] args) {
        var start = Instant.parse("2026-12-11T05:00:00Z");
        var policy = PaperReviewTestPolicy.paytmPolicy();
        var terms = new Approval("fixture","order","RELIANCE",Side.BUY,1,10000,9980,10020,0,start,start.plusSeconds(100));
        var proposal = new Proposal("fixture",1,1,0,111,222,terms,policy.id());
        var account = new Snapshot(0,10000000,0,0,0,true);
        var now = start.plusSeconds(30);
        for (String scenario : new String[]{"valid","stale","zone","expiry"}) {
            var time = scenario.equals("expiry") ? terms.expiresAt() : now;
            var quote = new MarketQuote(1,"RELIANCE","PAYTM",scenario.equals("zone") ? 10021 : 10000,
                    scenario.equals("stale") ? time.minusMillis(15001) : time,time);
            var expected = switch (scenario) {
                case "valid" -> "ACCEPTED_EXECUTION_BLOCKED";
                case "stale" -> "QUOTE_TIME_INVALID";
                case "zone" -> "RISK_BLOCKED";
                default -> "EXPIRED";
            };
            if (!expected.equals(PaperApprovalReview.evaluate(proposal,quote,account,time,policy)))
                throw new IllegalStateException(scenario);
        }
        System.out.println("FOUR_REVIEW_BOUNDARIES_PASSED");
    }
}
