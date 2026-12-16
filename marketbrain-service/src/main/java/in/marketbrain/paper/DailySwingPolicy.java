package in.marketbrain.paper;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.LocalDate;
import java.time.temporal.ChronoUnit;

/** Independent one-position research sleeve per instrument, all monetary fields in INR. */
final class DailySwingPolicy {
    static final BigDecimal HUNDRED = BigDecimal.valueOf(100);
    record Costs(BigDecimal buyFixed, BigDecimal sellFixed, BigDecimal buyBps, BigDecimal sellBps,
                 BigDecimal operatingPerRoundTrip) {
        Costs {
            for (var v : new BigDecimal[]{buyFixed,sellFixed,buyBps,sellBps,operatingPerRoundTrip})
                if (v == null || v.signum()<0) throw new IllegalArgumentException("Invalid cost scenario");
        }
        BigDecimal fee(BigDecimal turnover, boolean buy) {
            return (buy ? buyFixed : sellFixed).add(turnover.multiply(buy ? buyBps : sellBps)
                    .movePointLeft(4)).setScale(2,RoundingMode.CEILING);
        }
    }
    record Position(int shares, LocalDate entered, BigDecimal debit) {}
    record Row(Position position, String decision, String reason, String openingEvent,
               BigDecimal openingPrice, BigDecimal closingPrice, BigDecimal netPct, BigDecimal realisedNet,
               BigDecimal realisedPct) {}
    record Bar(BigDecimal open, BigDecimal close, BigDecimal sma, BigDecimal priorClose, BigDecimal priorSma) {}
    private final BigDecimal budget, target;
    private final Costs costs;
    DailySwingPolicy(BigDecimal budget, BigDecimal target, Costs costs) {
        if(budget.compareTo(BigDecimal.valueOf(3000))<0 || budget.compareTo(BigDecimal.valueOf(20000))>0 ||
           target.compareTo(BigDecimal.valueOf(3))<0 || target.compareTo(BigDecimal.TEN)>0)
            throw new IllegalArgumentException("Swing parameters outside paper mandate");
        this.budget=budget; this.target=target; this.costs=costs;
    }
    private BigDecimal net(Position p, BigDecimal price) {
        var proceeds=price.multiply(BigDecimal.valueOf(p.shares));
        return proceeds.subtract(costs.fee(proceeds,false)).subtract(costs.operatingPerRoundTrip).subtract(p.debit);
    }
    private static BigDecimal pct(BigDecimal net, Position p) {
        return net.multiply(HUNDRED).divide(p.debit,8,RoundingMode.HALF_UP);
    }
    private Position enter(BigDecimal price, LocalDate day) {
        var room=budget.subtract(costs.buyFixed);
        if(room.signum()<=0)return null;
        var unit=price.multiply(BigDecimal.ONE.add(costs.buyBps.movePointLeft(4)));
        int qty=room.divide(unit,0,RoundingMode.DOWN).intValueExact();
        while(qty>0){
            var trade=price.multiply(BigDecimal.valueOf(qty));
            var debit=trade.add(costs.fee(trade,true));
            if(debit.compareTo(budget)<=0)return new Position(qty,day,debit);
            qty--;
        }
        return null;
    }
    Row assess(LocalDate day, Bar b, Row prior, boolean allowOpeningFill) {
        Position p=prior==null ? null : prior.position;
        String fill="NONE";
        BigDecimal realised=null, realisedPct=null;
        if (b.open!=null && b.open.signum()>0 && allowOpeningFill && prior!=null) {
            if(p==null && prior.decision.equals("BUY")){
                p=enter(b.open,day); fill=p==null?"UNAFFORDABLE":"PAPER_BUY";
            } else if(p!=null && prior.decision.equals("SELL")){
                realised=net(p,b.open); realisedPct=pct(realised,p); p=null; fill="PAPER_SELL";
            }
        }
        if (b.close==null || b.close.signum()<=0)
            return new Row(p,"EXCLUDED","MISSING_CLOSE",fill,b.open,b.close,null,realised,realisedPct);
        BigDecimal pnl=p==null?null:net(p,b.close);
        BigDecimal estimate=p==null?null:pct(pnl,p);
        long days=p==null?0:ChronoUnit.DAYS.between(p.entered,day);
        String action="HOLD",reason="NO_CROSS";
        if(p!=null && days>=30){action="SELL";reason="TIME_EXIT";}
        else if(p!=null && days>=3 && pnl.multiply(HUNDRED).compareTo(target.multiply(p.debit))>=0){action="SELL";reason="NET_TARGET";}
        else if(b.priorClose==null || b.sma==null || b.priorSma==null ||
                b.priorClose.signum()<=0 || b.sma.signum()<=0 || b.priorSma.signum()<=0){action="EXCLUDED";reason="MISSING_FEATURES";}
        else if(p==null && b.priorClose.compareTo(b.priorSma)<=0 && b.close.compareTo(b.sma)>0){action="BUY";reason="UP_CROSS";}
        else if(p!=null && b.priorClose.compareTo(b.priorSma)>=0 && b.close.compareTo(b.sma)<0){action="SELL";reason="ADVERSE_CROSS";}
        return new Row(p,action,reason,fill,b.open,b.close,estimate,realised,realisedPct);
    }
}
