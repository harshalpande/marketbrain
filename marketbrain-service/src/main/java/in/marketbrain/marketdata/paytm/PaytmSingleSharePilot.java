package in.marketbrain.marketdata.paytm;

import in.marketbrain.telegram.SingleSharePrompts;
import jakarta.servlet.http.HttpServletRequest;
import java.math.BigDecimal;

import java.util.Map;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.http.ResponseEntity;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.web.bind.annotation.*;

/** Disposable one-share rehearsal account. The supervising process checkpoints every receipt. */
@RestController
@ConditionalOnProperty(name="marketbrain.paytm-supervised.enabled",havingValue="true")
public final class PaytmSingleSharePilot {
    private final PaytmSupervisedController guard;
    private final PaytmUniverseMatch universe;
    private final PaytmReviewIdentity identity;
    private final ObjectProvider<SingleSharePrompts> prompts;
    private String run, phase, token, reason;
    private PaytmReviewIdentity.Identity listing;
    private long generation, reference, buy, sell, deadline, observed, tradeTime;
    private static final long FEE = 2;
    public record Request(String run, String symbol, String isin,int securityId) {}

    @org.springframework.beans.factory.annotation.Autowired
    public PaytmSingleSharePilot(PaytmSupervisedController guard, JdbcTemplate jdbc, ObjectProvider<SingleSharePrompts> prompts) {
        this(guard,new PaytmUniverseMatch(jdbc),new PaytmReviewIdentity(),prompts);
    }

    PaytmSingleSharePilot(PaytmSupervisedController guard, PaytmUniverseMatch universe,
                          PaytmReviewIdentity identity,ObjectProvider<SingleSharePrompts> prompts) {
        this.identity=identity;
        this.guard=guard;
        this.universe=universe;
        this.prompts=prompts;
    }

    @PostMapping("/api/v1/paytm/supervised/pilot-{action:begin|poll|sell}")
    public synchronized ResponseEntity<?> step(@PathVariable String action,@RequestBody Request req,HttpServletRequest http) {
        if (!guard.authorized(http)) return ResponseEntity.status(401).build();
        if (req.run()==null || !req.run().matches("[a-f0-9]{32}")) return ResponseEntity.badRequest().build();
        if (!guard.pilotSelected(req)) return ResponseEntity.status(409).build();
        try {
            var now=guard.reviewInstant();
            var buttons=prompts.getObject();

            if (action.equals("begin") && (generation!=guard.sessionGeneration() || run==null)) {
                run=req.run();
                generation=guard.sessionGeneration();
                buy=sell=reference=observed=tradeTime=deadline=0;
                reason=null; listing=null;
                phase="REFERENCE";
                listing=identity.resolve(req.symbol(),universe.inspect(req.symbol()));
                if (!listing.isin().equals(req.isin()) || listing.securityId()!=req.securityId()) throw new IllegalStateException("PILOT_IDENTITY_MISMATCH");
                reference=quote(listing);
                prompt(buttons,"BUY");
            } else {
                if (!req.run().equals(run) || generation!=guard.sessionGeneration()) return ResponseEntity.status(409).build();
                if (action.equals("sell") && "BOUGHT".equals(phase)) {
                    reference=buy;
                    prompt(buttons,"SELL");
                } else if (action.equals("poll") && ("BUY_PENDING".equals(phase)||"SELL_PENDING".equals(phase))) {
                    String decision=buttons.status(token,now);
                    if (now.toEpochMilli()>=deadline) phase="EXPIRED";
                    else if (decision.equals("ACCEPTED")) {
                        if (now.toEpochMilli()-observed<5000) return receipt();
                        boolean buying=phase.equals("BUY_PENDING");
                        phase="REVALIDATING";
                        var current=identity.resolve(listing.symbol(),universe.inspect(listing.symbol()));
                        long fill=quote(current);
                        long checked=guard.reviewInstant().toEpochMilli();
                        if (checked>=deadline) phase="EXPIRED";
                        else if (!withinBand(reference,fill)) phase="PRICE_OUTSIDE_ZONE";
                        else if (buying) {buy=fill;phase="BOUGHT";}
                        else {sell=fill;phase="RECONCILED";}
                    } else if (!decision.equals("WAITING")) phase=decision;
                }
            }
        } catch (RuntimeException failure) {
            phase="REVIEW_REQUIRED";
            String detail=failure.getMessage();
            reason=detail!=null && detail.matches("[A-Z][A-Z0-9_]{1,90}")?detail:"PILOT_CHECK_FAILED";
        }
        return receipt();
    }

    static boolean withinBand(long reference,long price) {
        return reference>0 && reference<=500000 && price>0 && price<=500000
                && Math.abs(price-reference)*10000 <= reference*50;
    }
    private long quote(PaytmReviewIdentity.Identity current) {
        if (!listing.equals(current)) throw new IllegalStateException("PILOT_IDENTITY_CHANGED");
        var q=guard.readBoundQuote(listing.securityId());
        if (!Boolean.TRUE.equals(q.get("fresh")) || !"FRESH_QUOTE_OBSERVED".equals(q.get("status"))
                || !Boolean.FALSE.equals(q.get("ordersEnabled")) || !Integer.valueOf(listing.securityId()).equals(q.get("securityId")))
            throw new IllegalStateException("PILOT_FRESH_QUOTE_REQUIRED");
        if (generation!=guard.sessionGeneration()) throw new IllegalStateException("PILOT_SESSION_CHANGED");
        observed=((Number)q.get("observedEpochMilliseconds")).longValue();
        long trade=((Number)q.get("tradeEpochMilliseconds")).longValue();
        tradeTime=trade;
        long now=guard.reviewInstant().toEpochMilli();
        if (trade>observed || observed>now || now-trade>15000) throw new IllegalStateException("PILOT_STALE_QUOTE");
        long price=new BigDecimal(q.get("lastPrice").toString()).movePointRight(2).longValueExact();
        if (price<1 || price>500000) throw new IllegalStateException("PILOT_NOTIONAL_LIMIT");
        return price;
    }
    private void prompt(SingleSharePrompts buttons,String side) {
        var now=guard.reviewInstant();
        if (now.toEpochMilli()-tradeTime>15000) throw new IllegalStateException("PILOT_REFERENCE_STALE");
        var message=buttons.open(side,listing.symbol(),reference,now);
        token=(String)message.get("token");
        deadline=(long)message.get("deadlineMs");
        phase=side+"_PENDING";
    }

    private ResponseEntity<?> receipt() {
        long fees=(buy>0?FEE:0)+(sell>0?FEE:0);
        var result=new java.util.LinkedHashMap<String,Object>();
        result.put("run",run);
        result.put("phase",phase);
        result.put("reason",reason);
        if (listing!=null) result.put("identity",listing.evidence());
        result.put("referencePaise",reference);
        result.put("tradeEpochMilliseconds",tradeTime);
        result.put("observedEpochMilliseconds",observed);
        result.put("deadlineMs",deadline);
        result.put("buyPaise",buy);
        result.put("sellPaise",sell);
        result.put("holding",buy>0 && sell==0?1:0);
        result.put("feesPaise",fees);
        result.put("cashChangePaise",sell-buy-fees);
        result.put("ordersEnabled",false);
        return ResponseEntity.ok(result);
    }
    @jakarta.annotation.PreDestroy void shutdown(){identity.close();}
}
