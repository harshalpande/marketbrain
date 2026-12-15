package in.marketbrain.marketdata.paytm;

import static org.mockito.Mockito.*;
import static org.assertj.core.api.Assertions.*;
import in.marketbrain.telegram.SingleSharePrompts;
import jakarta.servlet.http.HttpServletRequest;
import java.time.Instant;
import java.util.Map;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.ObjectProvider;

class PaytmSingleSharePilotTest {
    final PaytmSupervisedController guard=mock(PaytmSupervisedController.class);
    final SingleSharePrompts buttons=mock(SingleSharePrompts.class);
    final HttpServletRequest http=mock(HttpServletRequest.class);
    final Instant start=Instant.parse("2026-12-15T05:00:00Z");
    final PaytmSingleSharePilot.Request request=new PaytmSingleSharePilot.Request("a".repeat(32),"IDEA","ISIN",1);
    Instant now=start;
    int price=10;
    PaytmSingleSharePilot pilot;

    @BeforeEach void setup() {
        var universe=mock(PaytmUniverseMatch.class);
        var identity=mock(PaytmReviewIdentity.class);
        var listing=new PaytmReviewIdentity.Identity("IDEA",1,2,"ISIN","s","date","p","c");
        when(identity.resolve(eq("IDEA"),any())).thenReturn(listing);
        when(guard.pilotSelected(request)).thenReturn(true);
        when(guard.authorized(http)).thenReturn(true);
        when(guard.reviewInstant()).thenAnswer(invocation->now);
        when(guard.readBoundQuote(1)).thenAnswer(invocation->Map.of("fresh",true,"status","FRESH_QUOTE_OBSERVED",
                "ordersEnabled",false,"securityId",1,"observedEpochMilliseconds",now.toEpochMilli(),
                "tradeEpochMilliseconds",now.toEpochMilli(),"lastPrice",price));
        when(buttons.open(anyString(),eq("IDEA"),anyLong(),any())).thenAnswer(i->Map.of("token",i.getArgument(0,String.class),
                "deadlineMs",now.plusSeconds(100).toEpochMilli()));
        @SuppressWarnings("unchecked") ObjectProvider<SingleSharePrompts> provider=mock(ObjectProvider.class);
        when(provider.getObject()).thenReturn(buttons);
        pilot=new PaytmSingleSharePilot(guard,universe,identity,provider);
    }
    Map<?,?> step(String action){return (Map<?,?>)pilot.step(action,request,http).getBody();}
    @Test void separateClicksAndReplayReconcileExactlyTwoSimulatedFills(){
        assertThat(step("begin").get("phase")).isEqualTo("BUY_PENDING");
        step("begin");
        when(buttons.status(eq("BUY"),any())).thenReturn("ACCEPTED");
        now=now.plusSeconds(6);
        var bought=step("poll");
        assertThat(bought.get("holding")).isEqualTo(1);
        assertThat(step("poll")).isEqualTo(bought);
        assertThat(step("sell").get("phase")).isEqualTo("SELL_PENDING");
        when(buttons.status(eq("SELL"),any())).thenReturn("ACCEPTED");
        now=now.plusSeconds(6);
        var result=step("poll");
        assertThat(result.get("phase")).isEqualTo("RECONCILED");
        assertThat(result.get("cashChangePaise")).isEqualTo(-4L);
        assertThat(result.get("holding")).isEqualTo(0);
        assertThat(step("sell")).isEqualTo(result);
        verify(guard,times(3)).readBoundQuote(1);
        verify(buttons,times(2)).open(anyString(),anyString(),anyLong(),any());
    }
    @Test void ordinaryReadSessionCannotOpenPilot(){
        when(guard.pilotSelected(request)).thenReturn(false);
        assertThat(pilot.step("begin",request,http).getStatusCode().value()).isEqualTo(409);
        verifyNoInteractions(buttons);
    }
    @Test void expiryTakesPrecedenceOverAcceptance(){
        step("begin");now=now.plusSeconds(100);
        when(buttons.status(eq("BUY"),any())).thenReturn("ACCEPTED");
        assertThat(step("poll").get("phase")).isEqualTo("EXPIRED");
        verify(guard).readBoundQuote(1);
    }
    @Test void rejectedSellPreservesSimulatedHolding(){
        step("begin");now=now.plusSeconds(6);
        when(buttons.status(eq("BUY"),any())).thenReturn("ACCEPTED");
        step("poll");step("sell");
        when(buttons.status(eq("SELL"),any())).thenReturn("REJECTED");
        var rejected=step("poll");
        assertThat(rejected.get("phase")).isEqualTo("REJECTED");
        assertThat(rejected.get("holding")).isEqualTo(1);
    }
    @Test void adverseMoveBlocksBuyAndExactBandBoundaryIsInclusive(){
        step("begin");now=now.plusSeconds(6);price=11;
        when(buttons.status(eq("BUY"),any())).thenReturn("ACCEPTED");
        assertThat(step("poll").get("phase")).isEqualTo("PRICE_OUTSIDE_ZONE");
        assertThat(PaytmSingleSharePilot.withinBand(1000,1005)).isTrue();
        assertThat(PaytmSingleSharePilot.withinBand(1000,1006)).isFalse();
    }
}
